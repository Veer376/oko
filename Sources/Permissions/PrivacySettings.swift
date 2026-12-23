import Foundation

/// How this macOS names, and hands out, the access Oko needs to read and act in other apps.
/// It is one permission everywhere (`AXIsProcessTrusted`), and one link opens its page
/// (`Privacy_Accessibility`). System Settings renamed that page twice, and changed how an app
/// gets onto its lists.
///
///   macOS         page in Privacy & Security          how Oko gets onto a list
///   up to 26      Accessibility                       the request lists it, switched off
///   27.0 – 27.2   Device Control and Data Access      the request lists it, switched off
///   27.3 on       System & App Protection Override    the person adds it with +
///
/// The last row holds for Screen Recording too, whose page kept its name.
struct PrivacySettings: Equatable, Sendable {
    static let current = PrivacySettings(ProcessInfo.processInfo.operatingSystemVersion)

    let controlPage: String
    let addsAppsByHand: Bool

    init(_ macOS: OperatingSystemVersion) {
        addsAppsByHand = (macOS.majorVersion, macOS.minorVersion) >= (27, 3)
        controlPage = addsAppsByHand ? "System & App Protection Override"
            : macOS.majorVersion == 27 ? "Device Control and Data Access" : "Accessibility"
    }

    /// What the person does at a page that does not list the app by itself, one press at a time.
    struct Steps: Equatable, Sendable { let title: String, steps: [String], note: String }

    /// After the + macOS asks how far the access goes. Override System Protections is every app, and
    /// macOS lists what that means before it allows it. Choose Apps is only the apps picked.
    func controlSteps(for app: String) -> Steps? {
        guard addsAppsByHand else { return nil }
        return Steps(title: "Add \(app) to the list",
                     steps: ["Press + under the list.", "Choose \(app), then press Add.", "Choose Override System Protections.",
                             "Read each warning and press OK, then Allow at the bottom.", "Confirm with Touch ID or your password."],
                     note: "Choose Apps instead limits \(app) to the apps you pick.")
    }

    /// System Settings reopens the app itself, and only while it is still open.
    func screenRecordingSteps(for app: String) -> Steps? {
        guard addsAppsByHand else { return nil }
        return Steps(title: "Add \(app) to the top list",
                     steps: ["Press + under the top list. macOS may ask for your password.", "Choose \(app), then press Add.",
                             "Choose Quit & Reopen.", "Keep System Settings open until \(app) is back, about 3 seconds."],
                     note: "Is \(app) in the list already? Just turn it on.")
    }

    /// For an app the Screen Recording page does not list. Its first list is the one for the
    /// screen; the second is for sound only.
    func missingFromScreenRecording(_ app: String) -> String? {
        addsAppsByHand ? "If it is not in the list, press the top + and choose \(app)." : nil
    }
}
