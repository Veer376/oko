import Darwin
import Foundation
import JavaScriptCore

@main
enum OkoScriptHost {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)
        let evaluator = ScriptEvaluator()
        // A single reader backpressures on the JS thread. EOF exits even if JS
        // has monopolized that thread; the parent also owns a kill deadline.
        DispatchQueue.global(qos: .userInitiated).async {
            var buffer = Data(), bytes = [UInt8](repeating: 0, count: 65_536)
            while true {
                let count = Darwin.read(STDIN_FILENO, &bytes, bytes.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { _exit(0) }
                buffer.append(contentsOf: bytes.prefix(count))
                while let newline = buffer.firstIndex(of: 10) {
                    let data = Data(buffer[..<newline]); buffer.removeSubrange(...newline)
                    guard data.count <= 16 * 1024 * 1024,
                          let command = try? JSONDecoder().decode(ScriptHostCommand.self, from: data) else { _exit(2) }
                    DispatchQueue.main.sync { evaluator.receive(command) }
                }
                guard buffer.count <= 16 * 1024 * 1024 else { _exit(2) }
            }
        }
        RunLoop.main.run()
    }
}

/// Confined to the main thread. All timers/callbacks are scoped to the cell;
/// the parent retires the entire process on cancellation, reset or failure.
@MainActor
private final class ScriptEvaluator {
    private let context = JSContext()!
    private var bridge: JSValue!
    private var cell: UUID?
    private var sequence = 0
    private var outputBytes = 0

    init() {
        context.isInspectable = false
        let invoke: @convention(block) (String, String, String) -> Int = { [weak self] method, payload, handle in
            self?.invoke(method, payload, handle: handle) ?? -1
        }
        let output: @convention(block) (String, String) -> Void = { [weak self] kind, payload in self?.output(kind, payload) }
        let finish: @convention(block) (String, String, String) -> Void = { [weak self] value, reason, message in
            guard let self, let cell = self.cell,
                  let value = try? JSONDecoder().decode(ScriptValue.self, from: Data(value.utf8)) else { _exit(2) }
            let error = ScriptFailure.Reason(rawValue: reason).map { ScriptFailure($0, message: message) }
            self.cell = nil
            self.send(.finished(cell: cell, value: value, error: error))
        }
        bridge = context.evaluateScript(ScriptBootstrap.source)?.call(withArguments: [invoke, output, finish])
        guard bridge != nil, context.exception == nil else { _exit(2) }
    }

    func receive(_ command: ScriptHostCommand) {
        switch command {
        case .evaluate(let id, let code):
            guard cell == nil, code.utf8.count <= 512 * 1024 else { _exit(2) }
            cell = id; sequence = 0; outputBytes = 0
            bridge.forProperty("run").call(withArguments: [code])
        case .reply(let id, let call, let value):
            guard cell == id else { _exit(2) }
            reply(call, value)
        }
        if context.exception != nil { _exit(2) }
    }

    private func invoke(_ name: String, _ payload: String, handle: String) -> Int {
        guard let cell, let method = ScriptOperation(rawValue: name), payload.utf8.count <= 64 * 1024,
              let arguments = try? JSONDecoder().decode([ScriptValue].self, from: Data(payload.utf8)), sequence < 256 else { return -1 }
        sequence += 1; let id = sequence
        if method == .sleep {
            guard arguments.count == 1, let ms = arguments[0].number, ms.isFinite, ms >= 0, ms <= 60_000 else { return -1 }
            let started = ContinuousClock.now
            send(.sleeping(cell: cell, call: id))
            DispatchQueue.main.asyncAfter(deadline: .now() + ms / 1000) { [weak self] in
                guard let self, self.cell == cell else { return }
                let duration = started.duration(to: .now).components
                self.send(.slept(cell: cell, call: id, durationMS: Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000)))
                self.reply(id, .null)
            }
        } else {
            send(.call(cell: cell, request: .init(id: id, method: method, arguments: arguments, handle: handle.isEmpty ? nil : handle)))
        }
        return id
    }

    private func reply(_ call: Int, _ value: ScriptValue) {
        guard let data = try? JSONEncoder().encode(value), let json = String(data: data, encoding: .utf8) else { _exit(2) }
        bridge.forProperty("reply").call(withArguments: [call, json])
    }

    private func output(_ kind: String, _ payload: String) {
        guard let cell, payload.utf8.count <= 12 * 1024 * 1024,
              let value = try? JSONDecoder().decode(ScriptValue.self, from: Data(payload.utf8)) else { _exit(2) }
        if kind == "text" {
            send(.output(cell: cell, output: .text(value.string ?? payload)))
        } else if kind == "image", value["type"] == .string("image"), let mime = value["mimeType"].string,
                  ["image/png", "image/jpeg"].contains(mime),
                  let data = value["data"].string, let width = value["width"].number, let height = value["height"].number,
                  width > 0, width <= 4096, height > 0, height <= 4096,
                  width.rounded() == width, height.rounded() == height {
            send(.output(cell: cell, output: .image(.init(data: data, width: Int(width), height: Int(height), mimeType: mime))))
        } else { _exit(2) }
    }

    private func send(_ event: ScriptHostEvent) {
        guard var data = try? JSONEncoder().encode(event) else { _exit(2) }
        outputBytes += data.count
        guard outputBytes <= 16 * 1024 * 1024 else { _exit(2) }
        data.append(10)
        do { try FileHandle.standardOutput.write(contentsOf: data) } catch { _exit(2) }
    }
}
