import Foundation

/// The installed bundle supplies the display name. Runtime and storage IDs are separate.
enum AppBrand {
    static let displayName: String = {
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }
        return "Mac Assistant"
    }()
}
