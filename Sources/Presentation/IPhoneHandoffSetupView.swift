import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct IPhoneHandoffSetupView: View {
    @ObservedObject var coordinator: AppCoordinator

    @State private var endpoints: [IPhoneHandoffEndpointOption] = []
    @State private var selectedEndpointID: String = ""
    @State private var revealToken = false
    @State private var copiedField: String?
    @State private var isExporting = false
    @State private var statusMessage: String?
    @State private var statusIsError = false

    private var selectedOption: IPhoneHandoffEndpointOption? {
        endpoints.first(where: { $0.id == selectedEndpointID }) ?? endpoints.first
    }

    private var currentConfig: IPhoneHandoffConfig {
        coordinator.iphoneHandoffConfig
    }

    private var maskedToken: String {
        let token = currentConfig.token
        guard token.count > 10 else { return String(repeating: "•", count: token.count) }
        return String(repeating: "•", count: 16) + String(token.suffix(8))
    }

    private var installQRCode: NSImage? {
        guard let option = selectedOption else { return nil }
        let url = IPhoneShortcutExporter.installDownloadURL(
            for: option,
            port: currentConfig.port,
            token: currentConfig.token
        )
        return IPhoneShortcutExporter.qrCodeImage(for: url, dimension: 168)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerSection
                switchSection
                Group {
                    endpointSection
                    installSection
                    tokenSection
                    backTapGuide
                }
                .disabled(!currentConfig.enabled)
                .opacity(currentConfig.enabled ? 1 : 0.45)
            }
            .padding(20)
        }
        .frame(width: 470, height: 590)
        .onAppear { reloadEndpoints() }
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 42, height: 42)
                Image(systemName: "iphone.and.arrow.forward")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("iPhone Back Tap Shortcut")
                    .font(.system(size: 16, weight: .semibold))
                Text("Capture your iPhone screen and start talking to \(AppBrand.displayName) instantly.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 5) {
                Circle()
                    .fill(!currentConfig.enabled ? Color.secondary : coordinator.iphoneHandoffListening ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(!currentConfig.enabled ? "Off" : coordinator.iphoneHandoffListening ? "Port \(String(currentConfig.port))" : "Starting…")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.06), in: Capsule())
        }
    }

    private var switchSection: some View {
        Toggle(isOn: Binding(get: { currentConfig.enabled }, set: { coordinator.setIPhoneHandoffEnabled($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Receive screenshots from my iPhone")
                    .font(.system(size: 13, weight: .medium))
                Text("While this is on, \(AppBrand.displayName) listens on your local network for the shortcut. Off, nothing is listening.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
    }

    private var endpointSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Connection Address")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    reloadEndpoints()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
            }

            if !endpoints.isEmpty {
                Picker("Address", selection: $selectedEndpointID) {
                    ForEach(endpoints) { option in
                        Text(option.label).tag(option.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            if let option = selectedOption {
                HStack(spacing: 8) {
                    Text(option.endpointURL)
                        .font(.system(size: 11.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(copiedField == "url" ? "Copied" : "Copy") {
                        copyText(option.endpointURL, key: "url")
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Text(option.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var installSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Install Pre-Built Shortcut")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(alignment: .center, spacing: 14) {
                Group {
                    if let qr = installQRCode {
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 124, height: 124)
                            .padding(8)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                            .frame(width: 140, height: 140)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Scan with iPhone Camera")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Downloads a signed \"Ask Oko\" shortcut with your address and token already filled in.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            downloadShortcutFile()
                        } label: {
                            if isExporting {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Download", systemImage: "arrow.down.doc")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isExporting || selectedOption == nil)

                        Button {
                            airDropShortcutFile()
                        } label: {
                            Label("AirDrop", systemImage: "airplayaudio")
                        }
                        .controlSize(.small)
                        .disabled(isExporting || selectedOption == nil)
                    }
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(statusIsError ? Color.red : Color.secondary)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var tokenSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Access Token")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("~/.oko/handoff.json")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 6) {
                Text(revealToken ? currentConfig.token : maskedToken)
                    .font(.system(size: 11.5, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    revealToken.toggle()
                } label: {
                    Image(systemName: revealToken ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .help(revealToken ? "Hide token" : "Show token")

                Button(copiedField == "token" ? "Copied" : "Copy") {
                    copyText(currentConfig.token, key: "token")
                }
                .controlSize(.small)

                Button("Regenerate") {
                    coordinator.regenerateIPhoneHandoffToken()
                    statusIsError = false
                    statusMessage = "New token generated. Re-download or scan the QR code to update your iPhone."
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(12)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var backTapGuide: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Finish Setup on iPhone")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("1. Open Settings → Accessibility → Touch → Back Tap → choose Double Tap or Triple Tap → select Ask Oko.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Text("2. Back Tap your iPhone, speak your request, then tap ⌘⌥ on your Mac to send.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }

    private func reloadEndpoints() {
        let discovered = IPhoneShortcutExporter.discoverEndpoints(
            port: currentConfig.port,
            bonjourHost: currentConfig.bonjourHost
        )
        endpoints = discovered
        if !discovered.contains(where: { $0.id == selectedEndpointID }) {
            selectedEndpointID = discovered.first?.id ?? ""
        }
    }

    private func copyText(_ value: String, key: String) {
        ClipboardCopy.write(value)
        copiedField = key
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if copiedField == key { copiedField = nil }
        }
    }

    private func downloadShortcutFile() {
        guard let option = selectedOption else { return }
        isExporting = true
        statusMessage = "Signing Ask Oko.shortcut…"
        statusIsError = false

        Task {
            do {
                let data = try await coordinator.exportSignedIPhoneShortcut(endpointURL: option.endpointURL)
                await MainActor.run {
                    isExporting = false
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = "Ask Oko.shortcut"
                    panel.allowedContentTypes = [UTType(filenameExtension: "shortcut") ?? .data]
                    panel.canCreateDirectories = true
                    if panel.runModal() == .OK, let destination = panel.url {
                        do {
                            try data.write(to: destination, options: .atomic)
                            statusIsError = false
                            statusMessage = "Saved Ask Oko.shortcut. AirDrop it to your iPhone to install."
                            NSWorkspace.shared.activateFileViewerSelecting([destination])
                        } catch {
                            statusIsError = true
                            statusMessage = "Could not save file: \(error.localizedDescription)"
                        }
                    } else {
                        statusMessage = nil
                    }
                }
            } catch {
                await MainActor.run {
                    isExporting = false
                    statusIsError = true
                    statusMessage = error.localizedDescription
                }
            }
        }
    }

    private func airDropShortcutFile() {
        guard let option = selectedOption else { return }
        isExporting = true
        statusMessage = "Preparing AirDrop…"
        statusIsError = false

        Task {
            do {
                let data = try await coordinator.exportSignedIPhoneShortcut(endpointURL: option.endpointURL)
                let tempDir = IPhoneShortcutExporter.sharedCopiesDirectory
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                let fileURL = tempDir.appendingPathComponent("Ask Oko.shortcut")
                try data.write(to: fileURL, options: .atomic)

                await MainActor.run {
                    isExporting = false
                    if let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: [fileURL]) {
                        service.perform(withItems: [fileURL])
                        statusIsError = false
                        statusMessage = "Opened AirDrop for Ask Oko.shortcut."
                    } else {
                        statusIsError = false
                        statusMessage = "AirDrop unavailable here—saved Ask Oko.shortcut in Finder instead."
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    }
                }
            } catch {
                await MainActor.run {
                    isExporting = false
                    statusIsError = true
                    statusMessage = error.localizedDescription
                }
            }
        }
    }
}
