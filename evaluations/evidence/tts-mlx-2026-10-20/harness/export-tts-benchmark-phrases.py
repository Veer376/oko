#!/usr/bin/env python3
"""Export final-answer fixtures using the checkout's actual Swift phrase planner.

Usage: python3 scripts/export-tts-benchmark-phrases.py OUTPUT INPUT.txt ...
Outputs include source hashes and the compiled harness for reproducibility.
"""
import hashlib
import json
from pathlib import Path
import subprocess
import sys


def main():
    output = Path(sys.argv[1]).resolve()
    inputs = [Path(value).resolve() for value in sys.argv[2:]]
    if not inputs:
        raise SystemExit('Supply at least one paragraph file')
    root = Path(__file__).resolve().parents[1]
    output.mkdir(parents=True, exist_ok=True)
    paths = [root / 'Sources/Speech/SpeechContracts.swift',
             root / 'Sources/Speech/SpeechTextSegmenter.swift',
             root / 'Sources/Voice/Chatterbox/ChatterboxPhrasePlanner.swift']
    contracts, segmenter, planner = [path.read_text() for path in paths]
    phrase = contracts[contracts.index('struct SpeechPhrase:'):
                       contracts.index('@MainActor\nprotocol SpeechAudioPlaying')]
    sanitizer = 'enum SpeechTextSanitizer {' + segmenter.split('enum SpeechTextSanitizer {', 1)[1]
    source = 'import Foundation\n' + phrase + sanitizer + '\n' + planner
    source += r'''
var result = [String: [[String: String]]]()
for file in CommandLine.arguments.dropFirst() {
    let source = try String(contentsOfFile: file, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let name = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
    let phrases = ChatterboxPhrasePlanner.split(source)
    precondition(phrases.map(\.text).joined(separator: " ") == source)
    result[name] = phrases.map { phrase in
        let text = ChatterboxPhrasePlanner.inferenceText(phrase)
        precondition(text.unicodeScalars.count <= 120)
        return ["text": phrase.text, "boundary": phrase.boundary.rawValue, "inferenceText": text]
    }
}
let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
FileHandle.standardOutput.write(data)
'''
    harness = output / 'export.swift'
    harness.write_text(source)
    binary = output / 'export-phrases'
    subprocess.run(['swiftc', '-module-cache-path', str(output / 'swift-cache'),
                    str(harness), '-o', str(binary)], check=True)
    with (output / 'phrases.json').open('wb') as wire:
        subprocess.run([str(binary), *map(str, inputs)], stdout=wire, check=True)
    hashes = {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
    hashes.update({str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in inputs})
    (output / 'fixture-source-hashes.json').write_text(json.dumps(hashes, indent=2))


if __name__ == '__main__':
    main()
