#!/usr/bin/env python3
"""Offline first-PCM comparison; synthetic text cadence, real cached Kokoro.

Usage: python3 benchmark.py REPO OUTPUT
No app control, model download, audio hardware or persisted PCM. Compiles each
actual Swift planner/segmenter, checks text preservation, then alternates plans
on one warmed production worker. This is NOT signed-app audible latency.
"""
import hashlib
import json
import os
from pathlib import Path
import select
import statistics
import subprocess
import sys
import time
import uuid


def main():
    repo, output = map(Path, sys.argv[1:])
    evidence = Path(__file__).resolve().parent
    baseline = evidence / "BoundedSpeechPhrasePlanner.before.swift"
    output.mkdir(parents=True, exist_ok=True)
    texts = {
        "sentence": "The model is ready and this sentence can be spoken now. The rest of the explanation can arrive while it plays.",
        "long": "We can make the first spoken response begin sooner by keeping the model ready and sending a useful phrase while the remaining explanation is still arriving from the agent without cutting it into tiny fragments or increasing the inference input beyond its existing limit.",
    }
    # Fixed, declared input cadence; not a replay of user/model deltas.
    fixtures = {}
    for name, text in texts.items():
        position = 0
        deltas = []
        for word in text.split():
            delta = word + " "
            deltas.append(dict(seconds=position / 80, text=delta))
            position += len(delta)
        fixtures[name] = dict(text=text, deltas=deltas)
    fixture_path = output / "fixtures.json"
    fixture_path.write_text(json.dumps(fixtures, indent=2))
    contracts = (repo / "Sources/Speech/SpeechContracts.swift").read_text()
    shared = contracts[contracts.index("enum SpeechSegmentationPolicy:"):contracts.index("@MainActor\nprotocol SpeechAudioPlaying")]
    segmenter_path = evidence / "SpeechTextSegmenter.before.swift"
    segmenter = segmenter_path.read_text()
    harness = r'''
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let fixtures = try JSONSerialization.jsonObject(with: data) as! [String: [String: Any]]
var results = [String: [[String: Any]]]()
for (name, fixture) in fixtures {
    var planner = SpeechTextSegmenter(policy: .boundedClauses)
    var rows = [[String: Any]]()
    var spoken = [SpeechPhrase]()
    let deltas = fixture["deltas"] as! [[String: Any]]
    for delta in deltas {
        let phrases = planner.append(delta["text"] as! String)
        for phrase in phrases {
            rows.append(["releaseSeconds": delta["seconds"]!, "text": phrase.text,
                         "inferenceText": BoundedSpeechPhrasePlanner.inferenceText(phrase),
                         "boundary": phrase.boundary.rawValue])
        }
        spoken += phrases
    }
    let tail = planner.complete(finalText: fixture["text"] as! String + " ")
    for phrase in tail {
        rows.append(["releaseSeconds": deltas.last!["seconds"]!, "text": phrase.text,
                     "inferenceText": BoundedSpeechPhrasePlanner.inferenceText(phrase),
                     "boundary": phrase.boundary.rawValue])
    }
    spoken += tail
    precondition(spoken.map(\.text).joined(separator: " ") == fixture["text"] as! String)
    precondition(spoken.allSatisfy { BoundedSpeechPhrasePlanner.inferenceText($0).unicodeScalars.count <= 120 })
    results[name] = rows
}
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]))
'''
    plans = {}
    after = evidence / "BoundedSpeechPhrasePlanner.after.swift"
    paths = {"before": baseline, "after": after}
    for variant, path in paths.items():
        source = output / (variant + ".swift")
        source.write_text("import Foundation\n" + shared + segmenter + path.read_text() + harness)
        binary = output / variant
        subprocess.run(["swiftc", "-module-cache-path", str(output / "swift-cache"), str(source), "-o", str(binary)], check=True)
        plans[variant] = json.loads(subprocess.check_output([str(binary), str(fixture_path)]))
    (output / "plans.json").write_text(json.dumps(plans, indent=2))
    # The earlier release must not buy time by shortening/changing model input.
    for name in texts:
        assert plans["before"][name][0]["inferenceText"] == plans["after"][name][0]["inferenceText"]
        assert plans["before"][name][0]["boundary"] == plans["after"][name][0]["boundary"]

    root = Path.home() / "Library/Application Support/Companion/Speech/kokoro"
    worker = repo / "Resources/Voice/Kokoro/kokoro_worker.py"
    environment = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    rows = []
    with (output / "worker.stderr").open("w") as stderr:
        launched = time.monotonic()
        process = subprocess.Popen([str(root / "python/bin/python"), "-B", str(worker), str(root / "model"), "af_heart"],
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=stderr, env=environment)
        def receive(timeout=60):
            if not select.select([process.stdout], [], [], timeout)[0]:
                raise TimeoutError("worker progress deadline")
            line = process.stdout.readline()
            if not line:
                raise RuntimeError("worker exited")
            return json.loads(line)
        def send(value):
            process.stdin.write((json.dumps(value) + "\n").encode()); process.stdin.flush()
        def synthesize(plan, name, variant, repetition):
            started = time.monotonic()
            release = plan["releaseSeconds"]
            time.sleep(max(0, started + release - time.monotonic()))
            request = str(uuid.uuid4())
            dispatched = time.monotonic()
            send(dict(type="synthesize", id=request, text=plan["inferenceText"], boundary=plan["boundary"]))
            first = None
            packets = 0
            while True:
                event = receive()
                assert event.get("id") == request, event
                if event["type"] == "done":
                    break
                assert event["type"] == "audio", event
                if first is None:
                    first = time.monotonic()
                packets += 1
                send(dict(type="ack", id=request))
            assert packets and first is not None
            row = dict(case=name, variant=variant, repetition=repetition, releaseSeconds=release,
                       firstPCMSeconds=first - started, dispatchToPCMSeconds=first - dispatched,
                       firstPhraseCompleteSeconds=time.monotonic() - started, packets=packets)
            print(json.dumps(row), flush=True)
            return row
        try:
            assert receive()["type"] == "ready"
            ready_seconds = time.monotonic() - launched
            synthesize(dict(releaseSeconds=0, inferenceText="The voice is ready.", boundary="sentence"), "warmup", "none", -1)
            for repetition in range(5):
                for name in texts:
                    order = ["before", "after"] if repetition % 2 == 0 else ["after", "before"]
                    for variant in order:
                        rows.append(synthesize(plans[variant][name][0], name, variant, repetition))
        finally:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill(); process.wait(timeout=5)
        assert process.poll() is not None
    summary = {}
    for name in texts:
        summary[name] = {}
        for variant in paths:
            matching = [row for row in rows if row["case"] == name and row["variant"] == variant]
            summary[name][variant] = {key: statistics.median(row[key] for row in matching)
                                      for key in ["releaseSeconds", "firstPCMSeconds", "dispatchToPCMSeconds"]}
    result = dict(cadenceScalarsPerSecond=80, warmRepetitionsPerCase=5, workerReadySeconds=ready_seconds,
                  workerExited=True, samples=rows, summary=summary,
                  sourceHashes={str(path): hashlib.sha256(path.read_bytes()).hexdigest() for path in [*paths.values(), segmenter_path, worker]},
                  limitations=["Synthetic input cadence, not actual Codex timing", "First PCM only; no speaker or audible-word measurement", "Warm inference; startup measured separately", "Only first phrase synthesized; no naturalness or whole-answer throughput conclusion"])
    installation = json.loads((root / "installation.json").read_text())
    result["configuration"] = dict(provider="kokoro", voice="af_heart", precision="BF16", mlxAudio="0.5.9",
                                   modelRepository=installation["repository"], modelRevision=installation["revision"])
    (output / "results.json").write_text(json.dumps(result, indent=2))
    print(json.dumps(summary, indent=2), flush=True)


if __name__ == "__main__":
    main()
