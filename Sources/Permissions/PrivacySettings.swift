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

    /// What to do on the control page. From 27.3 on macOS then asks how far the access goes:
    /// Override System Protections is every app, Choose Apps is only the ones picked.
    func controlSteps(for app: String) -> String {
        addsAppsByHand
            ? "Press + in \(controlPage) and choose \(app). Then choose Override System Protections for every app, or Choose Apps for some."
            : "Turn on \(app) in \(controlPage)."
    }

    /// For an app the Screen Recording page does not list. Its first list is the one for the
    /// screen; the second is for sound only.
    func missingFromScreenRecording(_ app: String) -> String? {
        addsAppsByHand ? "If it is not in the list, press the top + and choose \(app)." : nil
    }
}
