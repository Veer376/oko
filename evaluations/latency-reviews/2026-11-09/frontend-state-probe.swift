import Foundation

/// Offline probe of the actual production island reducer/projection.
/// No AppKit surface, microphone, provider or application process is opened.
@main
struct FrontendStateProbe {
    static func main() throws {
        struct Observation: Codable {
            let inputPhase: String
            let microphoneActive: Bool
            let liveKind: String?
            let liveTitle: String?
            let presentation: String
            let headerCue: String?
        }
        var state = IslandViewState(displayKind: .physicalNotch)
        var rows = [Observation]()
        let cases: [(AgentActivityPhase, Bool)] = [
            (.preparing, false),
            (.preparing, true),
            (.listening, true),
            (.transcribing, false),
            (.idle, false),
            (.connecting, false),
            (.preparingSpeech, false)
        ]
        for (index, item) in cases.enumerated() {
            let snapshot = IslandActivitySnapshot(id: "recording-fixture", revision: UInt64(index + 1),
                phase: item.0, title: item.0 == .preparing ? "Preparing voice" : item.0.rawValue,
                microphoneActive: item.1, canStop: item.0.isActive)
            state = reduce(state: state, input: .agent(.snapshotChanged(snapshot))).state
            rows.append(.init(inputPhase: item.0.rawValue, microphoneActive: item.1,
                liveKind: state.liveActivity.map { String(describing: $0.kind) },
                liveTitle: state.liveActivity?.title, presentation: String(describing: state.presentation),
                headerCue: state.headerCue?.title))
        }
        precondition(rows[0].liveKind == nil, "Current source has no compact preparing indicator")
        precondition(rows[1].liveKind == "listening", "Capture must show listening before recognizer phase advances")
        precondition(rows[2].liveKind == "listening")
        precondition(rows[3].liveKind == nil && rows[4].liveKind == nil)
        precondition(rows[5].liveKind == "working" && rows[6].liveKind == "working")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: try encoder.encode(rows), as: UTF8.self))
    }
}
