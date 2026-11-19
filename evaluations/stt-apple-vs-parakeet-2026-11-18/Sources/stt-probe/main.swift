import Foundation
import Speech
import STTEval

let usage = """
usage: stt-probe status
       stt-probe run --arm ARM --clips DIR [--round N]   warm sessions, one JSON line per clip
       stt-probe cold --arm ARM --clip FILE [--round N]  first press in this fresh process
       stt-probe record --prompts FILE --out DIR         push-to-talk corpus (run it yourself)
       stt-probe release-locales                         undo this tool's AssetInventory reservations
arms: parakeet | speech-<locale>[-final|-fast] | dictation-<locale>[-short]   e.g. dictation-en-IN
env:  OKO_PARAKEET_HELPER, OKO_PARAKEET_MODELS override the installed Oko helper and model pack
"""

func option(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    return args[index + 1]
}

func required(_ name: String) -> String {
    guard let value = option(name) else { fail(usage) }
    return value
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func emit(_ value: some Encodable) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

/// The installed Oko app's helper and the Parakeet pack its manifest names.
func parakeet() throws -> ParakeetHelperTranscriber {
    let environment = ProcessInfo.processInfo.environment
    let app = URL(fileURLWithPath: "/Applications/Oko.app/Contents")
    let helper = environment["OKO_PARAKEET_HELPER"].map(URL.init(fileURLWithPath:))
        ?? app.appendingPathComponent("Helpers/ParakeetWorker.app/Contents/MacOS/ParakeetWorker")
    var models = environment["OKO_PARAKEET_MODELS"].map(URL.init(fileURLWithPath:))
    if models == nil {
        struct Manifest: Decodable { struct Pack: Decodable { let id: String; let revision: String }; let packs: [Pack] }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: app.appendingPathComponent(
            "Resources/VoiceModels.json")))
        guard let revision = manifest.packs.first(where: { $0.id == "parakeet" })?.revision else {
            throw ProbeError.helper("no parakeet pack in VoiceModels.json")
        }
        models = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Oko/VoiceModels/parakeet/\(revision)", isDirectory: true)
    }
    return ParakeetHelperTranscriber(executable: helper, models: models!)
}

func transcriber(for arm: String) throws -> any StreamingTranscriber {
    if arm == "parakeet" { return try parakeet() }
    let parts = arm.split(separator: "-").map(String.init)
    guard parts.count == 3 || parts.count == 4, let module = AppleSpeechTranscriber.Module(rawValue: parts[0]) else {
        throw ProbeError.unknownArm(arm)
    }
    return AppleSpeechTranscriber(arm: arm, module: module, locale: Locale(identifier: "\(parts[1])-\(parts[2])"),
                                  variant: parts.count == 4 ? parts[3] : "")
}

func clips(in directory: String) throws -> [URL] {
    let root = URL(fileURLWithPath: directory, isDirectory: true)
    return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension.lowercased() == "wav" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

struct Status: Encodable {
    let os: String
    let speechRecognitionAuthorization: String
    let microphoneAuthorization: String
    let speechTranscriberAvailable: Bool
    let speechInstalled: [String]
    let dictationInstalled: [String]
    let assetStatus: [String: String]
    let reservedLocales: [String]
    let maximumReservedLocales: Int
}

func status() async {
    var assets: [String: String] = [:]
    for id in ["en-IN", "en-US"] {
        let locale = Locale(identifier: id)
        assets["speech-\(id)"] = "\(await AssetInventory.status(forModules: [SpeechTranscriber(locale: locale, preset: .transcription)]))"
        assets["dictation-\(id)"] = "\(await AssetInventory.status(forModules: [DictationTranscriber(locale: locale, preset: .shortDictation)]))"
    }
    let speech = SFSpeechRecognizer.authorizationStatus()
    try? emit(Status(
        os: ProcessInfo.processInfo.operatingSystemVersionString,
        speechRecognitionAuthorization: ["notDetermined", "denied", "restricted", "authorized"][speech.rawValue],
        microphoneAuthorization: "\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue) (0 notDetermined, 3 authorized)",
        speechTranscriberAvailable: SpeechTranscriber.isAvailable,
        speechInstalled: await SpeechTranscriber.installedLocales.map(\.identifier).sorted(),
        dictationInstalled: await DictationTranscriber.installedLocales.map(\.identifier).sorted(),
        assetStatus: assets,
        reservedLocales: await AssetInventory.reservedLocales.map(\.identifier).sorted(),
        maximumReservedLocales: AssetInventory.maximumReservedLocales))
}

do {
    switch CommandLine.arguments.dropFirst().first {
    case "status":
        await status()
    case "run":
        let engine = try transcriber(for: required("--arm"))
        let round = Int(option("--round") ?? "1") ?? 1
        let files = try clips(in: required("--clips"))
        guard let first = files.first else { fail("no .wav clips") }
        try await engine.prepare()
        // Untimed warm-up: loads the model, as an earlier press would have.
        _ = await PushToTalkReplay.run(try PCMClip.load(first), on: engine, kind: "warmup", round: round)
        for file in files {
            try await Task.sleep(for: .milliseconds(300))
            try emit(await PushToTalkReplay.run(try PCMClip.load(file), on: engine, kind: "warm", round: round))
        }
        await engine.close()
    case "cold":
        let engine = try transcriber(for: required("--arm"))
        let clip = try PCMClip.load(URL(fileURLWithPath: required("--clip")))
        try emit(await PushToTalkReplay.run(clip, on: engine, kind: "cold", round: Int(option("--round") ?? "1") ?? 1))
        await engine.close()
    case "record":
        let prompts = try Prompt.read(URL(fileURLWithPath: required("--prompts")))
        try await PushToTalkRecorder().run(prompts: prompts, into: URL(fileURLWithPath: required("--out"), isDirectory: true))
    case "release-locales":
        for locale in await AssetInventory.reservedLocales {
            print(locale.identifier, await AssetInventory.release(reservedLocale: locale) ? "released" : "kept")
        }
    default:
        fail(usage)
    }
} catch {
    fail("error: \(error)")
}
