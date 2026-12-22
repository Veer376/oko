import Foundation

/// Client milestones use the model-call clock. Provider durations have their own clock.
/// Local send → first frame (possibly metadata) → response.created → text → timing frame → terminal.
///
/// Text is counted and stamped as its frames leave the socket; `ModelCallDiagnostic` stamps the same text
/// when the runtime takes it. Together they say who kept a late answer:
///
///   socket first 2.1 s, last 13.2 s, 450 frames     the answer streamed
///   socket first 15.5 s, last 15.5 s                the provider kept it and sent it all at once
///   socket first 2.1 s, runtime first 15.5 s        it waited inside Oko
struct ModelSocketTiming: Codable, Sendable, Equatable {
    struct Provider: Codable, Sendable, Equatable {
        var preInferenceMS: Double?
        var totalMS: Double?

        init?(_ metrics: JSONValue) {
            preInferenceMS = Self.duration(metrics["pre_inference_ms"])
            totalMS = Self.duration(metrics["server_timing_total_ms"])
            guard preInferenceMS != nil || totalMS != nil else { return nil }
        }

        private static func duration(_ value: JSONValue) -> Double? {
            let number: Double
            switch value {
            case .number(let duration): number = duration
            case .integer(let duration): number = Double(duration)
            default: return nil
            }
            return number.isFinite && number >= 0 ? number : nil
        }
    }

    /// The provider said it checks this answer before letting it out, which OpenAI calls safety buffering.
    /// Every event has the field: `"safety_buffering": false`, or `{"use_cases": [...], "reasons": [...]}`.
    /// An answer can also be held without a notice, so a missing one proves nothing.
    struct Hold: Codable, Sendable, Equatable {
        var useCases: [String]
        var reasons: [String]

        init?(_ notice: JSONValue) {
            guard case .object = notice else { return nil }
            useCases = Self.labels(notice["use_cases"]); reasons = Self.labels(notice["reasons"])
        }

        /// Short labels such as `user_risk`. Anything longer could be a sentence and stays out of the journal.
        private static func labels(_ value: JSONValue) -> [String] {
            value.array.prefix(4).map { label in
                label.string.flatMap { $0.wholeMatch(of: /[a-z][a-z0-9_]{0,31}/) == nil ? nil : $0 } ?? "other"
            }
        }
    }

    enum Frame: Sendable { case metadata, created, other }
    enum Observation: Sendable {
        case sent(ContinuousClock.Instant)
        case received(ContinuousClock.Instant, Frame)
        case text(ContinuousClock.Instant)
        case held(Hold)
        case provider(Provider)
    }

    var sentMS: Int?
    var firstFrameMS: Int?
    var metadataMS: Int?
    var lastFrameBeforeCreatedMS: Int?
    var createdMS: Int?
    var firstTextMS: Int?
    var lastTextMS: Int?
    var textFrames: Int?
    var held: Hold?
    var provider: Provider?

    mutating func record(_ observation: Observation, milliseconds: (ContinuousClock.Instant) -> Int) {
        switch observation {
        case .sent(let at): sentMS = milliseconds(at)
        case .received(let at, let frame):
            let elapsed = milliseconds(at)
            firstFrameMS = firstFrameMS ?? elapsed
            switch frame {
            case .created: createdMS = elapsed
            case .metadata:
                metadataMS = metadataMS ?? elapsed
                lastFrameBeforeCreatedMS = elapsed
            case .other: lastFrameBeforeCreatedMS = elapsed
            }
        case .text(let at):
            let elapsed = milliseconds(at)
            firstTextMS = firstTextMS ?? elapsed
            lastTextMS = elapsed
            textFrames = (textFrames ?? 0) + 1
        case .held(let hold): held = held ?? hold
        case .provider(let timing): provider = timing
        }
    }
}
