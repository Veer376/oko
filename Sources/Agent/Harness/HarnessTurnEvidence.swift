import Foundation

/// Dimensions of the bytes sent: the encoder supplies JPEG sizes, attachments read PNG IHDR.
struct HarnessImageDiagnostic: Codable, Sendable, Equatable {
    enum Source: String, Codable, Sendable { case scene, window, attachment }
    enum Detail: String, Codable, Sendable { case auto }
    static let sampleLimit = 8
    let source: Source
    let detail: Detail
    var width: UInt32?
    var height: UInt32?

    init(width: Int, height: Int, source: Source, detail: Detail) {
        self.source = source; self.detail = detail
        self.width = UInt32(exactly: width); self.height = UInt32(exactly: height)
    }

    init(png: Data, source: Source, detail: Detail) {
        self.source = source
        self.detail = detail
        guard png.count >= 33, png[8..<16].elementsEqual([0, 0, 0, 13, 73, 72, 68, 82]) else { return }
        let w = png[16..<20].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        let h = png[20..<24].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard w > 0, h > 0 else { return }
        width = w
        height = h
    }
}

/// Added to the existing turn summary. Older records have no harness evidence.
struct HarnessTurnEvidence: Codable, Sendable, Equatable {
    enum Stage: String, Codable, Sendable { case configuration, input, workspace, request, model, tools, answer }
    enum Answer: String, Codable, Sendable { case text, blocks, textAndBlocks }
    var lastStage = Stage.configuration
    /// Nil until input preparation finishes. Total image count is in turn.input.
    var images: [HarnessImageDiagnostic]?
    var unavailableScenes: Int?
    var answer: Answer?
}
