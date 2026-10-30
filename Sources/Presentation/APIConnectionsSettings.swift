import SwiftUI

struct APIConnectionsSettings: View {
    @ObservedObject var store: APIConnectionStore
    var changesPending = false
    @State private var editing: APIConnection?
    @State private var deletion: APIConnection?
    @State private var failure: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("API Connections").font(.headline)
            Text("OpenAI-compatible Responses API. Streaming and function-tool calling are required. Chat Completions-only endpoints are unsupported.").font(.caption).foregroundStyle(.secondary)
            if changesPending { Text("Changes apply next request.").font(.caption) }
            if let message = failure ?? store.error { Text(message).foregroundStyle(.red).font(.caption) }
            ForEach(store.connections) { connection in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(connection.name).font(.headline)
                        Spacer()
                        Text(connection.enabled ? "Enabled" : "Disabled").font(.caption)
                    }
                    Text(connection.providerKind.title).font(.caption).foregroundStyle(.secondary)
                    Text("Models: \(connection.models.filter(\.enabled).count) enabled · \(connection.models.count) configured").font(.caption)
                    Text(store.status[connection.id] ?? "Not tested since last save").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button { editing = connection } label: { Image(systemName: "pencil") }.help("Edit connection").accessibilityLabel("Edit " + connection.name)
                        Button { Task { await store.refresh(connection.id, importModels: true) } } label: { Image(systemName: "arrow.clockwise") }.help("Refresh models").accessibilityLabel("Refresh models for " + connection.name)
                            .disabled(store.loading.contains(connection.id))
                        if store.loading.contains(connection.id) { ProgressView().controlSize(.small) }
                        Spacer()
                        Button { deletion = connection } label: { Image(systemName: "trash") }.help("Delete connection").accessibilityLabel("Delete " + connection.name)
                    }.buttonStyle(.borderless)
                }.padding(12).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }
            Button { editing = APIConnection(provider: .openAI, name: "OpenAI", baseURL: APIProvider.openAI.baseURL) } label: { Label("Add API connection", systemImage: "plus") }
                .disabled(store.error != nil)
        }
        .sheet(item: $editing) { connection in
            APIConnectionEditor(store: store, connection: connection) { editing = nil }
        }
        .alert("Delete API connection?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } })) {
            Button("Delete", role: .destructive) {
                if let connection = deletion {
                    do { try store.delete(connection.id) }
                    catch { failure = error.localizedDescription }
                }
                deletion = nil
            }
            Button("Cancel", role: .cancel) { deletion = nil }
        } message: { Text("Chats and external services are preserved. If selected, this connection becomes unavailable.") }
    }
}

struct APIConnectionEditor: View {
    @ObservedObject var store: APIConnectionStore
    @State var connection: APIConnection
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var credentials = APIConnectionSecrets()
    @State private var headerNames: [String] = []
    @State private var headerValues: [String] = []
    @State private var newModel = ""
    @State private var failure: String?
    @State private var result: String?
    @State private var discovering = false
    @State private var loaded = false
    @State private var discoveryToken = UUID()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("API Connection").font(.title2)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Name", text: $connection.name).accessibilityLabel("Connection name")
                    Picker("Provider", selection: Binding(get: { connection.providerKind }, set: changeProvider)) {
                        ForEach(APIProvider.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    TextField("API base URL", text: $connection.baseURL).accessibilityLabel("API base URL")
                        .disabled(connection.providerKind != .custom)
                        .help("Inference uses POST <base URL>/responses. Select Custom to enter a different URL.")
                    Text("Changing provider clears this form’s key, headers and models. Cancel keeps the saved connection.").font(.caption).foregroundStyle(.secondary)
                    Picker("Authentication", selection: $connection.authentication) {
                        Text("None").tag(APIConnection.Authentication.none)
                        Text("Bearer API key").tag(APIConnection.Authentication.bearer)
                    }
                    if connection.authentication == .bearer { SecureField("API key", text: $credentials.apiKey) }
                    Toggle("Enabled", isOn: $connection.enabled)
                    Text("OpenAI-compatible Responses API · streaming and function tools required").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Test connection") { discover(importModels: false) }
                        Button("Refresh models") { discover(importModels: true) }
                        if discovering { ProgressView().controlSize(.small) }
                    }.disabled(discovering || !loaded)
                    Text("Test and Refresh read model IDs only. They do not perform inference or verify billing access.").font(.caption).foregroundStyle(.secondary)
                    if let result { Text(result).font(.caption).foregroundStyle(.secondary) }
                    DisclosureGroup("Advanced connection settings") {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Discovery path", text: $connection.discoveryPath)
                            Toggle("Allow insecure HTTP", isOn: $connection.allowInsecureHTTP)
                            Text("HTTP is unencrypted. Localhost HTTP does not require this option.").font(.caption).foregroundStyle(.secondary)
                            Text("Additional headers").font(.headline)
                            ForEach(headerNames.indices, id: \.self) { i in
                                HStack {
                                    TextField("Header name", text: $headerNames[i])
                                    SecureField("Value", text: $headerValues[i])
                                    Button { headerNames.remove(at: i); headerValues.remove(at: i) } label: { Image(systemName: "minus.circle") }
                                        .help("Remove header").accessibilityLabel("Remove header")
                                }
                            }
                            Button { headerNames.append(""); headerValues.append("") } label: { Label("Add header", systemImage: "plus") }
                            Text("Header values and API keys are stored in Keychain.").font(.caption).foregroundStyle(.secondary)
                        }.padding(.top, 8)
                    }
                    Divider()
                    Text("Models").font(.headline)
                    Text("Discovery advertises IDs, not verified inference capabilities. Enable models and configure their capabilities below.").font(.caption).foregroundStyle(.secondary)
                    ForEach($connection.models) { $model in
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(model.id, isOn: $model.enabled).lineLimit(2)
                            DisclosureGroup("Model settings") {
                                TextField("Display name (optional)", text: $model.name)
                                HStack { Text("Context tokens"); TextField("65536", value: $model.contextWindow, format: .number) }
                                Text("65,536 is an assumed default, not discovered capacity.").font(.caption).foregroundStyle(.secondary)
                                Toggle("Image input", isOn: $model.supportsImages)
                                ForEach(CodexReasoningEffort.known, id: \.self) { level in
                                    Toggle("Supports " + level, isOn: Binding(get: { model.reasoningLevels.contains(level) }, set: { enabled in
                                        if enabled { model.reasoningLevels.append(level) }
                                        else { model.reasoningLevels.removeAll { $0 == level }; if model.defaultReasoning == level { model.defaultReasoning = nil } }
                                    }))
                                }
                                Picker("Default reasoning", selection: Binding(get: { model.defaultReasoning ?? "" }, set: { model.defaultReasoning = $0.isEmpty ? nil : $0 })) {
                                    Text("Provider default (no override)").tag("")
                                    ForEach(model.reasoningLevels, id: \.self) { Text($0).tag($0) }
                                }
                                Button("Remove model", role: .destructive) { connection.models.removeAll { $0.id == model.id } }
                            }.padding(.leading, 8)
                        }.padding(10).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                    HStack {
                        TextField("Exact model ID", text: $newModel)
                        Button { addModel() } label: { Image(systemName: "plus") }.help("Add model").accessibilityLabel("Add model")
                    }
                }.textFieldStyle(.roundedBorder).padding(2)
            }
            if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Save") {
                    do { let values = try form(); try store.save(values.0, credentials: values.1); onSaved(); dismiss() }
                    catch { failure = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(!loaded)
            }
        }.padding(20).frame(minWidth: 300, idealWidth: 450, maxWidth: 560, minHeight: 400, idealHeight: 650, maxHeight: 760)
        .onAppear {
            guard !loaded else { return }
            do {
                credentials = try store.credentials(connection.id)
                headerNames = connection.headerNames; headerValues = headerNames.map { credentials.headers[$0] ?? "" }
                loaded = true
            } catch { failure = error.localizedDescription }
        }
        .onDisappear { discoveryToken = UUID() }
    }
    private func changeProvider(_ provider: APIProvider) {
        guard connection.selectProvider(provider) else { return }
        credentials = .init(); headerNames = []; headerValues = []
        result = nil; failure = nil; discoveryToken = UUID(); discovering = false
    }
    private func form() throws -> (APIConnection, APIConnectionSecrets) {
        var c = connection, secret = credentials
        c.name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        c.baseURL = c.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        c.headerNames = headerNames
        try c.validate()
        secret.headers = Dictionary(uniqueKeysWithValues: zip(headerNames, headerValues))
        if c.authentication == .none { secret.apiKey = "" }
        try secret.validate(for: c)
        return (c, secret)
    }
    private func addModel() {
        let id = newModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !connection.models.contains(where: { $0.id == id }) else { return }
        connection.models.append(.init(id: id)); newModel = ""
    }
    private func discover(importModels: Bool) {
        do {
            let (c, secret) = try form(), token = UUID(); discoveryToken = token; discovering = true; failure = nil
            Task { @MainActor in
                defer { if discoveryToken == token { discovering = false } }
                do {
                    let ids = try await APIConnectionStore.discover(c, credentials: secret)
                    guard discoveryToken == token, (try? form().0) == c, (try? form().1) == secret else { return }
                    if importModels { connection.models += ids.filter { id in !connection.models.contains { $0.id == id } }.map { APIModel(id: $0) } }
                    result = ids.isEmpty ? APIConnectionError.emptyModels.localizedDescription : "Connected · \(ids.count) models advertised. Inference not tested."
                } catch {
                    guard discoveryToken == token, (try? form().0) == c, (try? form().1) == secret else { return }
                    failure = (error as? APIConnectionError)?.localizedDescription ?? "Discovery failed."
                }
            }
        } catch { failure = error.localizedDescription }
    }
}
