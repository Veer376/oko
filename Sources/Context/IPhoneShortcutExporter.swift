// File: IPhoneShortcutExporter.swift
// Builds and signs a pre-configured Apple Shortcut (.shortcut) for iPhone Back Tap handoff,
// discovers reachable local network endpoints, and renders scannable QR codes.

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Darwin
import Foundation

struct IPhoneHandoffEndpointOption: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let host: String
    let endpointURL: String
    let healthURL: String
    let detail: String
}

enum IPhoneShortcutExportError: Error, LocalizedError, Sendable {
    case encodingFailed
    case signingFailed(String)

    var errorDescription: String? {
        switch self {
        case .encodingFailed:
            "Could not encode the Apple Shortcut file."
        case .signingFailed(let detail):
            detail.isEmpty ? "Could not sign the Apple Shortcut file." : "Could not sign the shortcut: \(detail)"
        }
    }
}

enum IPhoneShortcutExporter {
    /// Discovers reachable endpoints for this Mac (Personal Hotspot / Wi-Fi IP, Bonjour .local, and Tailscale IP).
    static func discoverEndpoints(port: UInt16, bonjourHost: String) -> [IPhoneHandoffEndpointOption] {
        var options: [IPhoneHandoffEndpointOption] = []
        var seenHosts: Set<String> = []

        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddrPointer) == 0, let first = ifaddrPointer {
            defer { freeifaddrs(first) }
            var current: UnsafeMutablePointer<ifaddrs>? = first
            while let ptr = current {
                let flags = Int32(ptr.pointee.ifa_flags)
                let isUp = (flags & IFF_UP) != 0
                let isLoopback = (flags & IFF_LOOPBACK) != 0
                if isUp, !isLoopback, let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(
                        addr,
                        socklen_t(addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    ) == 0 {
                        let ip = String(cString: hostname)
                        let iface = String(cString: ptr.pointee.ifa_name)
                        if !ip.isEmpty, !ip.hasPrefix("169.254."), !seenHosts.contains(ip) {
                            if iface.hasPrefix("en") {
                                seenHosts.insert(ip)
                                let isHotspot = ip.hasPrefix("172.20.10.")
                                options.append(IPhoneHandoffEndpointOption(
                                    id: "lan:\(ip)",
                                    label: isHotspot ? "iPhone Hotspot (\(ip))" : "Local Wi-Fi (\(ip))",
                                    host: ip,
                                    endpointURL: "http://\(ip):\(port)/handoff/screenshot",
                                    healthURL: "http://\(ip):\(port)/handoff/health",
                                    detail: isHotspot ? "Fastest on Personal Hotspot" : "Direct LAN IP on \(iface)"
                                ))
                            } else if iface.hasPrefix("utun"), isTailscaleIPv4(ip) {
                                seenHosts.insert(ip)
                                options.append(IPhoneHandoffEndpointOption(
                                    id: "tailscale:\(ip)",
                                    label: "Tailscale (\(ip))",
                                    host: ip,
                                    endpointURL: "http://\(ip):\(port)/handoff/screenshot",
                                    healthURL: "http://\(ip):\(port)/handoff/health",
                                    detail: "Works across any Wi-Fi or 5G"
                                ))
                            }
                        }
                    }
                }
                current = ptr.pointee.ifa_next
            }
        }

        let normalizedBonjour = IPhoneHandoffConfig.normalizeBonjourHost(bonjourHost)
        if !seenHosts.contains(normalizedBonjour) {
            options.append(IPhoneHandoffEndpointOption(
                id: "bonjour:\(normalizedBonjour)",
                label: "Bonjour (\(normalizedBonjour))",
                host: normalizedBonjour,
                endpointURL: "http://\(normalizedBonjour):\(port)/handoff/screenshot",
                healthURL: "http://\(normalizedBonjour):\(port)/handoff/health",
                detail: "Auto-resolves on home/office Wi-Fi"
            ))
        }

        // Order: Hotspot IP first if active, otherwise Bonjour first, then LAN IP, then Tailscale.
        return options.sorted { lhs, rhs in
            priority(lhs) < priority(rhs)
        }
    }

    private static func priority(_ option: IPhoneHandoffEndpointOption) -> Int {
        if option.host.hasPrefix("172.20.10.") { return 0 }
        if option.id.hasPrefix("bonjour:") { return 1 }
        if option.id.hasPrefix("lan:") { return 2 }
        return 3
    }

    /// Tailscale assigns CGNAT addresses in 100.64.0.0/10 (100.64.0.0 – 100.127.255.255).
    private static func isTailscaleIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 100 && parts[1] >= 64 && parts[1] <= 127
    }

    /// Where a shortcut file is written for AirDrop. The file holds the token, so it is removed when Oko starts and quits.
    static let sharedCopiesDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("oko-airdrop", isDirectory: true)

    static func removeSharedCopies() {
        try? FileManager.default.removeItem(at: sharedCopiesDirectory)
    }

    /// Builds a direct Safari download URL that serves the signed `Ask Oko.shortcut` over the local handoff server.
    static func installDownloadURL(for option: IPhoneHandoffEndpointOption, port: UInt16, token: String) -> String {
        var components = URLComponents()
        components.scheme = "http"
        components.host = option.host
        components.port = Int(port)
        components.path = "/handoff/shortcut"
        components.queryItems = [
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "endpoint", value: option.endpointURL)
        ]
        return components.string ?? "http://\(option.host):\(port)/handoff/shortcut"
    }

    /// Builds the unsigned binary plist data for the pre-configured "Ask Oko" Apple Shortcut.
    static func buildUnsignedShortcutData(endpointURL: String, token: String) throws -> Data {
        let screenshotUUID = "A1B2C3D4-1111-4A1B-8C2D-000000000001"
        let convertUUID = "A1B2C3D4-2222-4A1B-8C2D-000000000002"
        let uploadUUID = "A1B2C3D4-3333-4A1B-8C2D-000000000003"

        let screenshotOutputRef: [String: Any] = [
            "Value": [
                "OutputName": "Screenshot",
                "OutputUUID": screenshotUUID,
                "Type": "ActionOutput"
            ],
            "WFSerializationType": "WFTextTokenAttachment"
        ]

        let convertedOutputRef: [String: Any] = [
            "Value": [
                "OutputName": "Converted Image",
                "OutputUUID": convertUUID,
                "Type": "ActionOutput"
            ],
            "WFSerializationType": "WFTextTokenAttachment"
        ]

        let headerItems: [[String: Any]] = [
            [
                "WFItemType": 0,
                "WFKey": [
                    "Value": ["string": "X-Oko-Token"],
                    "WFSerializationType": "WFTextTokenString"
                ],
                "WFValue": [
                    "Value": ["string": token],
                    "WFSerializationType": "WFTextTokenString"
                ]
            ],
            [
                "WFItemType": 0,
                "WFKey": [
                    "Value": ["string": "Content-Type"],
                    "WFSerializationType": "WFTextTokenString"
                ],
                "WFValue": [
                    "Value": ["string": "image/jpeg"],
                    "WFSerializationType": "WFTextTokenString"
                ]
            ]
        ]

        let actions: [[String: Any]] = [
            [
                "WFWorkflowActionIdentifier": "is.workflow.actions.takescreenshot",
                "WFWorkflowActionParameters": [
                    "UUID": screenshotUUID
                ]
            ],
            [
                "WFWorkflowActionIdentifier": "is.workflow.actions.image.convert",
                "WFWorkflowActionParameters": [
                    "UUID": convertUUID,
                    "WFImage": screenshotOutputRef,
                    "WFImageFormat": "JPEG",
                    "WFImageCompressionQuality": 0.6,
                    "WFImagePreserveMetadata": false
                ]
            ],
            [
                "WFWorkflowActionIdentifier": "is.workflow.actions.downloadurl",
                "WFWorkflowActionParameters": [
                    "UUID": uploadUUID,
                    "WFURL": endpointURL,
                    "WFHTTPMethod": "POST",
                    "WFHTTPBodyType": "File",
                    "WFRequestVariable": convertedOutputRef,
                    "ShowHeaders": true,
                    "WFHTTPHeaders": [
                        "Value": [
                            "WFDictionaryFieldValueItems": headerItems
                        ],
                        "WFSerializationType": "WFDictionaryFieldValue"
                    ]
                ]
            ]
        ]

        let plist: [String: Any] = [
            "WFWorkflowActions": actions,
            "WFWorkflowClientVersion": "2605.0.5",
            "WFWorkflowHasOutputFallback": false,
            "WFWorkflowHasShortcutInputVariables": false,
            "WFWorkflowIcon": [
                "WFWorkflowIconGlyphNumber": 59761,
                "WFWorkflowIconStartColor": 4274264319
            ],
            "WFWorkflowImportQuestions": [],
            "WFWorkflowInputContentItemClasses": [
                "WFImageContentItem"
            ],
            "WFWorkflowMinimumClientVersion": 900,
            "WFWorkflowMinimumClientVersionString": "900",
            "WFWorkflowOutputContentItemClasses": [],
            "WFWorkflowTypes": []
        ]

        do {
            return try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        } catch {
            throw IPhoneShortcutExportError.encodingFailed
        }
    }

    /// Generates and Apple-signs a ready-to-import `Ask Oko.shortcut` file using `/usr/bin/shortcuts sign --mode anyone`.
    static func buildSignedShortcutData(endpointURL: String, token: String) async throws -> Data {
        let unsignedData = try buildUnsignedShortcutData(endpointURL: endpointURL, token: token)
        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let workDir = fm.temporaryDirectory.appendingPathComponent("oko-shortcut-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: workDir) }

            let unsignedURL = workDir.appendingPathComponent("Ask Oko unsigned.shortcut")
            let signedURL = workDir.appendingPathComponent("Ask Oko.shortcut")
            try unsignedData.write(to: unsignedURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unsignedURL.path)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["sign", "--mode", "anyone", "--input", unsignedURL.path, "--output", signedURL.path]
            let stderrPipe = Pipe()
            process.standardError = stderrPipe
            process.standardOutput = Pipe()

            try process.run()
            process.waitUntilExit()

            guard process.terminationStatus == 0,
                  let signedData = try? Data(contentsOf: signedURL),
                  !signedData.isEmpty else {
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                throw IPhoneShortcutExportError.signingFailed(errText)
            }
            return signedData
        }.value
    }

    /// Renders a crisp, high-contrast QR code image for the given string.
    static func qrCodeImage(for string: String, dimension: CGFloat = 180) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = max(1, floor(dimension / max(extent.width, extent.height)))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = NSSize(width: dimension, height: dimension)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
