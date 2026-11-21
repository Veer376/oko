import Foundation

/// Explicit state assertions translated at the native edge. Unknown is never success.
struct ComputerUseVerification {
    let predicates: [NativeDriverValue]
    let timeout: Int
    let stableSamples: Int

    init(_ args: [ScriptValue], wait: Bool) throws {
        guard (1...2).contains(args.count), wait || args.count == 1 else { throw ComputerUseRefusal("verify takes a condition; waitFor also accepts {timeoutMS, stableSamples}.") }
        let conditions = args[0].array ?? [args[0]]
        guard (1...8).contains(conditions.count) else { throw ComputerUseRefusal("Use one to eight conditions.") }
        predicates = try conditions.map(Self.predicate)
        var timeout = wait ? 5000 : 0, stable = wait ? 2 : 1
        if args.count == 2 {
            guard let opts = args[1].fields, opts.keys.allSatisfy({ ["timeoutMS", "stableSamples"].contains($0) }) else {
                throw ComputerUseRefusal("waitFor options are timeoutMS and stableSamples.")
            }
            if let value = opts["timeoutMS"] {
                guard let n = value.number, n.rounded() == n, (0...10000).contains(n) else { throw ComputerUseRefusal("timeoutMS must be 0–10000.") }; timeout = Int(n)
            }
            if let value = opts["stableSamples"] {
                guard let n = value.number, n.rounded() == n, (1...5).contains(n) else { throw ComputerUseRefusal("stableSamples must be 1–5.") }; stable = Int(n)
            } else if timeout == 0 { stable = 1 }
        }
        guard timeout != 0 || stable == 1 else { throw ComputerUseRefusal("A single sample cannot prove multi-sample stability.") }
        self.timeout = timeout; stableSamples = stable
    }
    private static func predicate(_ value: ScriptValue) throws -> NativeDriverValue {
        guard let fields = value.fields, fields.count == 1 else { throw ComputerUseRefusal("Each condition needs either window or element.") }
        if let window = fields["window"]?.fields {
            guard !window.isEmpty, window.keys.allSatisfy({ ["exists", "bounds"].contains($0) }) else { throw ComputerUseRefusal("Invalid window condition.") }
            var result: [String: NativeDriverValue] = [:]
            if let exists = window["exists"] {
                guard let b = exists.bool else { throw ComputerUseRefusal("exists must be boolean.") }; result["exists"] = .bool(b)
            }
            if let value = window["bounds"] {
                guard let bounds = value.fields, Set(["x", "y", "width", "height"]).isSubset(of: Set(bounds.keys)),
                      Set(bounds.keys).isSubset(of: Set(["x", "y", "width", "height", "tolerancePX"])) else { throw ComputerUseRefusal("Invalid expected bounds.") }
                var native: [String: NativeDriverValue] = [:]
                for (key, value) in bounds {
                    guard let n = value.number, n.isFinite,
                          !["width", "height"].contains(key) || n > 0,
                          key != "tolerancePX" || (0...100).contains(n) else { throw ComputerUseRefusal("Invalid expected bounds number.") }
                    native[key == "tolerancePX" ? "tolerance_px" : key] = .number(n)
                }
                result["bounds"] = .object(native)
            }
            return .object(["window": .object(result)])
        }
        guard let element = fields["element"]?.fields,
              element.keys.allSatisfy({ ["selector", "exists", "valueEquals", "enabled", "selected"].contains($0) }),
              element.count > 1, let selector = element["selector"]?.fields, !selector.isEmpty,
              selector.keys.allSatisfy({ ["role", "nameContains"].contains($0) }) else { throw ComputerUseRefusal("Invalid element condition.") }
        var nativeSelector: [String: NativeDriverValue] = [:]
        for (key, value) in selector {
            guard let s = value.string, !s.isEmpty, s.utf8.count <= 256 else { throw ComputerUseRefusal("Invalid verification selector.") }
            nativeSelector[key == "nameContains" ? "label_contains" : key] = .string(s)
        }
        var result: [String: NativeDriverValue] = ["selector": .object(nativeSelector)]
        for (key, value) in element where key != "selector" {
            if key == "valueEquals" {
                guard let s = value.string else { throw ComputerUseRefusal("valueEquals must be a string.") }; result["value_equals"] = .string(s)
            } else {
                guard let b = value.bool, key != "exists" || b else { throw ComputerUseRefusal("Element absence cannot be proven; exists must be true.") }
                result[key] = .bool(b)
            }
        }
        return .object(["element": .object(result)])
    }
    func arguments(target: SceneTarget) -> [String: NativeDriverValue] {
        ["pid": .integer(Int(target.processID)), "window_id": .integer(Int(target.windowID)), "expect": .array(predicates),
         "timeout_ms": .integer(timeout), "stable_samples": .integer(stableSamples), "include_screenshot": .bool(false)]
    }
    func result(_ result: NativeDriverValue) throws -> ScriptValue {
        let data = result.toolData
        guard result["isError"] != .bool(true), let status = data["status"].string,
              ["satisfied", "unsatisfied", "unknown"].contains(status), let stable = data["stable"].bool,
              let samples = data["samples"].int, samples >= 1, let elapsed = data["elapsed_ms"].int, elapsed >= 0,
              data["predicates"].array.count == predicates.count else { throw ComputerUseRefusal("Driver returned invalid verification evidence.") }
        let outcomes: [ScriptValue] = try data["predicates"].array.enumerated().map { index, item in
            guard item["index"] == .integer(index), let state = item["status"].string, ["satisfied", "unsatisfied", "unknown"].contains(state) else {
                throw ComputerUseRefusal("Driver returned invalid predicate evidence.")
            }
            return .object(["index": .number(Double(index)), "status": .string(state),
                            "unknownReason": item["unknown_reason"].script])
        }
        guard status != "satisfied" || (stable && samples >= stableSamples && outcomes.allSatisfy({ $0["status"] == .string("satisfied") })) else {
            throw ComputerUseRefusal("Driver did not prove stable satisfaction.")
        }
        return .object(["status": .string(status), "stable": .bool(stable), "samples": .number(Double(samples)),
                        "elapsedMS": .number(Double(elapsed)), "predicates": .array(outcomes)])
    }
}
