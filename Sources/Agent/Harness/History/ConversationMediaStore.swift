import CryptoKit
import Foundation

/// Content-addressed immutable blob store under `History/media/<sha256>.<ext>`.
/// Keeps rollout `.jsonl` files free of multi-megabyte inline base64 strings.
actor ConversationMediaStore {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    func store(data: Data, mimeType: String, role: MediaRef.Role, detail: String? = nil, label: String? = nil) throws -> MediaRef {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let ext = Self.fileExtension(for: mimeType)
        let target = directory.appendingPathComponent("\(hash).\(ext)")
        if !FileManager.default.fileExists(atPath: target.path) {
            try data.write(to: target, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        }
        return MediaRef(
            sha256: hash,
            ext: ext,
            mimeType: mimeType,
            role: role,
            detail: detail,
            bytes: data.count,
            label: label
        )
    }

    func load(_ ref: MediaRef) -> Data? {
        guard Self.isValidHash(ref.sha256), Self.isValidExt(ref.ext) else { return nil }
        let url = directory.appendingPathComponent("\(ref.sha256).\(ref.ext)")
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// Walks a Responses API item (`message` or `function_call_output`) and replaces any
    /// inline `data:<mime>;base64,...` `input_image` with a compact `oko_media_ref` object.
    func externalizeImages(in value: JSONValue, capturedParts: Set<Int> = [], defaultRole: MediaRef.Role) throws -> JSONValue {
        switch value {
        case .object(var dict):
            // Case 1: direct input_image object
            if dict["type"]?.string == "input_image",
               let url = dict["image_url"]?.string,
               let parsed = Self.parseDataURL(url) {
                let ref = try store(data: parsed.data, mimeType: parsed.mimeType, role: defaultRole, detail: dict["detail"]?.string)
                return ref.jsonValue
            }
            // Case 2: message with `content` array where capturedParts tracks indices
            if dict["type"]?.string == "message", case .array(let parts) = dict["content"] {
                var updated: [JSONValue] = []
                updated.reserveCapacity(parts.count)
                for (index, part) in parts.enumerated() {
                    let role: MediaRef.Role = capturedParts.contains(index) ? .capturedScreenshot : defaultRole
                    updated.append(try externalizeImages(in: part, capturedParts: [], defaultRole: role))
                }
                dict["content"] = .array(updated)
                return .object(dict)
            }
            // Case 3: recursive walk for function_call_output or nested arrays/objects
            for (key, child) in dict {
                dict[key] = try externalizeImages(in: child, capturedParts: [], defaultRole: defaultRole)
            }
            return .object(dict)
        case .array(let items):
            return .array(try items.map { try externalizeImages(in: $0, capturedParts: [], defaultRole: defaultRole) })
        default:
            return value
        }
    }

    /// Rehydrates `oko_media_ref` placeholders back into Responses API items.
    /// Earlier captured screenshots are projected directly to `[Earlier screenshot removed]`
    /// without reading disk; missing blobs degrade gracefully to `[Image unavailable]`.
    func hydrateImages(in value: JSONValue, isLatestUser: Bool) -> JSONValue {
        switch value {
        case .object(var dict):
            if let ref = MediaRef.decode(from: value) {
                if ref.role == .capturedScreenshot && !isLatestUser {
                    return .object(["type": .string("input_text"), "text": .string("[Earlier screenshot removed]")])
                }
                if let data = load(ref) {
                    var imageObj: [String: JSONValue] = [
                        "type": .string("input_image"),
                        "image_url": .string("data:\(ref.mimeType);base64,\(data.base64EncodedString())")
                    ]
                    if let detail = ref.detail { imageObj["detail"] = .string(detail) }
                    return .object(imageObj)
                }
                let fallback = ref.label.map { "[Image unavailable: \($0)]" } ?? "[Image unavailable]"
                return .object(["type": .string("input_text"), "text": .string(fallback)])
            }
            for (key, child) in dict {
                dict[key] = hydrateImages(in: child, isLatestUser: isLatestUser)
            }
            return .object(dict)
        case .array(let items):
            return .array(items.map { hydrateImages(in: $0, isLatestUser: isLatestUser) })
        default:
            return value
        }
    }

    /// Removes media blobs whose SHA-256 hash is no longer referenced by any remaining thread.
    func pruneUnreferenced(keeping hashes: Set<String>) {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        for file in files {
            let stem = file.deletingPathExtension().lastPathComponent
            if Self.isValidHash(stem), !hashes.contains(stem) {
                try? manager.removeItem(at: file)
            }
        }
    }

    /// Collects all `sha256` hashes referenced by `oko_media_ref` entries inside a `JSONValue`.
    static func collectHashes(in value: JSONValue, into set: inout Set<String>) {
        switch value {
        case .object(let dict):
            if let ref = MediaRef.decode(from: value) {
                set.insert(ref.sha256)
                return
            }
            for child in dict.values { collectHashes(in: child, into: &set) }
        case .array(let items):
            for item in items { collectHashes(in: item, into: &set) }
        default:
            break
        }
    }

    static func parseDataURL(_ url: String) -> (mimeType: String, data: Data)? {
        guard url.hasPrefix("data:"), let comma = url.firstIndex(of: ",") else { return nil }
        let header = String(url[url.index(url.startIndex, offsetBy: 5)..<comma])
        guard header.hasSuffix(";base64") else { return nil }
        let mimeType = String(header.dropLast(";base64".count))
        guard !mimeType.isEmpty else { return nil }
        let b64 = String(url[url.index(after: comma)...])
        guard let data = Data(base64Encoded: b64) else { return nil }
        return (mimeType, data)
    }

    private static func fileExtension(for mimeType: String) -> String {
        switch mimeType.lowercased() {
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/png": return "png"
        case "image/webp": return "webp"
        case "image/gif": return "gif"
        default: return "bin"
        }
    }

    private static func isValidHash(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") }
    }

    private static func isValidExt(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 8 && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
}
