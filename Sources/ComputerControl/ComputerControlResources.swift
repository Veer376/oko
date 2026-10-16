import Foundation

struct ComputerControlResources: Sendable {
    static let metadataPrefix = "Computer control runtime for this accepted turn (data; old turn sessions are revoked):\n"
    let skillRoot: URL
    let skill: CodexSkill
    let executable: URL
    static var macOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
    static func groundingAccepted(report: URL, model: String = CodexRuntimeSettings.model, osVersion: String = macOSVersion) -> Bool {
        guard let data = try? Data(contentsOf: report), data.count <= 1_048_576,
              let value = try? JSONDecoder().decode(ControlValue.self, from: data),
              value["model"].text == model, value["macOSVersion"].text == osVersion, value["allPassed"].flag,
              let count = value["caseCount"].int, count > 0, value["correctCount"].int == count,
              value["cases"].values.count == count, value["cases"].values.allSatisfy({ $0["passed"].flag }),
              value["manifestSHA256"].text?.count == 64, value["predictionsSHA256"].text?.count == 64 else { return false }
        return true
    }
    static var groundingReport: URL { CodexRuntimeSettings.standard.home.appendingPathComponent("control-grounding-acceptance.json") }
    static func bundled(in bundle: Bundle = .main) -> Self? {
        guard let root = bundle.resourceURL?.appendingPathComponent("ComputerSkills"),
              let bin = bundle.executableURL?.deletingLastPathComponent().appendingPathComponent("companion-control") else { return nil }
        let path = root.appendingPathComponent("companion-computer-use/SKILL.md")
        guard FileManager.default.isReadableFile(atPath: path.path), FileManager.default.isExecutableFile(atPath: bin.path) else { return nil }
        return .init(skillRoot: root, skill: .init(name: "companion-computer-use", path: path.path,
            description: "Observe and operate Mac application UI through Companion's native controller.", scope: "user"), executable: bin)
    }
    func runtimeInput(session: URL, policy: ComputerControlPolicy) -> String {
        let data = ControlValue.object(["cli": .string(executable.path), "sessionFile": .string(session.path),
            "foregroundAllowed": .bool(policy.foregroundAllowed), "experimentalRouting": .bool(policy.experimentalRouting),
            "experimentalWindowIdentity": .bool(policy.experimentalWindowIdentity),
            "visualGroundingEnabled": .bool(policy.visualGroundingEnabled)])
        return Self.metadataPrefix +
            String(decoding: (try? JSONEncoder().encode(data)) ?? Data(), as: UTF8.self)
    }
}
