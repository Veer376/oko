import Foundation

/// Client milestones use the model-call clock. Provider durations have their own clock.
/// Local send → first frame (possibly metadata) → response.created → timing frame → terminal.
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

    enum Frame: Sendable { case metadata, created, other }
    enum Observation: Sendable {
        case sent(ContinuousClock.Instant)
        case received(ContinuousClock.Instant, Frame)
        case provider(Provider)
    }

    var sentMS: Int?
    var firstFrameMS: Int?
    var metadataMS: Int?
    var lastFrameBeforeCreatedMS: Int?
    var createdMS: Int?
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
        case .provider(let timing): provider = timing
        }
    }
}
