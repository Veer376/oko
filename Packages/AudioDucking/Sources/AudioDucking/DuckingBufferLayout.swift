/// HAL's logical StartingChannel is not an AudioBufferList offset. On macOS 27
/// the observed tap stream starts at logical channel 5 but has a single stereo
/// input buffer. Validate the actual buffer geometry used by the C IOProc.
enum DuckingBufferLayout {
    static func accepts(input: [UInt32], output: [UInt32], physicalChannels: UInt32) -> Bool {
        guard physicalChannels <= 64, !input.isEmpty, input.count <= 66,
              input.allSatisfy({ $0 > 0 && $0 <= 64 }),
              output == [2] || output == [1, 1] else { return false }
        var consumed: UInt32 = 0
        var index = 0
        while consumed < physicalChannels && index < input.count {
            consumed += input[index]; index += 1
        }
        guard consumed == physicalChannels else { return false }
        let tap = Array(input.dropFirst(index))
        return tap == [2] || tap == [1, 1]
    }
}
