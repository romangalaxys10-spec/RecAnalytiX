import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var providers: ProviderStore
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) var dismiss
    @State private var selectedID: String?
    @State private var keyDraft = ""
    @State private var busy = false
    @State private var status = ""
    @State private var showAdd = false
    @State private var draft = ProviderProfile(id: "", name: "", kind: "openai", baseURL: "", sttModel: "", chatModel: "")
    @State private var manualModel = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedID) {
                Section("Roles") {
                    Picker("Speech-to-text", selection: $providers.speechProviderID) {
                        Text("— none —").tag(String?.none)
                        ForEach(providers.profiles) { p in
                            Text("\(p.name) (\(p.kind))").tag(String?.some(p.id))
                        }
                    }
                    .onChange(of: providers.speechProviderID) { _ in providers.persist() }

                    Picker("Chat / analysis", selection: $providers.chatProviderID) {
                        Text("— none —").tag(String?.none)
                        ForEach(providers.profiles) { p in
                            Text("\(p.name) (\(p.kind))").tag(String?.some(p.id))
                        }
                    }
                    .onChange(of: providers.chatProviderID) { _ in providers.persist() }
                }
                Section("Providers") {
                    ForEach(providers.profiles) { p in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(p.name)
                                Text("\(p.kind) · \(p.baseURL)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if providers.hasKey(p.id) {
                                Image(systemName: "key.fill").foregroundStyle(.green)
                            } else {
                                Image(systemName: "key").foregroundStyle(.secondary)
                            }
                        }
                        .tag(p.id)
                    }
                    .onDelete { idx in
                        for i in idx {
                            if let p = providers.profiles[safe: i] {
                                providers.remove(p.id)
                            }
                        }
                    }
                }
                Button("Add custom provider") { showAdd = true }
            }
            .frame(minWidth: 240)
        } detail: {
            if let p = providers.byID(selectedID) {
                editor(p)
            } else {
                VStack {
                    Text("Select a provider").foregroundStyle(.secondary)
                    Text("Keys are stored in the login Keychain. Fetch models uses each provider's documented list endpoint. A failed fetch keeps the existing profile.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            addSheet
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Text(status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
            }
            .padding()
        }
        .frame(minWidth: 820, minHeight: 560)
    }

    private func editor(_ p: ProviderProfile) -> some View {
        Form {
            Section("Connection") {
                LabeledContent("Name") {
                    TextField("Name", text: Binding(
                        get: { p.name },
                        set: { providers.upsert(p.name($0)) }
                    ))
                }
                LabeledContent("Kind") {
                    Picker("", selection: Binding(
                        get: { p.kind },
                        set: { providers.upsert(p.kind($0)) }
                    )) {
                        Text("openai").tag("openai")
                        Text("gemini").tag("gemini")
                        Text("anthropic").tag("anthropic")
                        Text("ollama").tag("ollama")
                        Text("mock").tag("mock")
                    }
                    .labelsHidden()
                }
                LabeledContent("Base URL") {
                    TextField("https://…", text: Binding(
                        get: { p.baseURL },
                        set: { providers.upsert(p.baseURL($0)) }
                    ))
                }
                LabeledContent("STT model") {
                    modelPicker(p, field: \.sttModel)
                }
                LabeledContent("Chat model") {
                    modelPicker(p, field: \.chatModel)
                }
                LabeledContent("API key") {
                    SecureField("paste key (not shown again)", text: $keyDraft)
                    Button("Save key") {
                        try? providers.setKey(p.id, keyDraft)
                        keyDraft = ""
                        status = "Key saved to Keychain (len \(providers.peekKeyLength(p.id)))"
                    }
                    .disabled(keyDraft.isEmpty)
                    if providers.hasKey(p.id) {
                        Text("stored, \(providers.peekKeyLength(p.id)) chars")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                HStack {
                    Button("Fetch models") { Task { await fetchModels(p) } }
                        .disabled(busy)
                    Button("Connection test (synthetic)") { Task { await testConn(p) } }
                        .disabled(busy)
                    if p.kind != "mock" {
                        Text("Test sends a models-list GET only, or a 1-token chat if you confirm.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let err = p.lastFetchError {
                    Text(err).font(.caption).foregroundStyle(.orange)
                }
                Text("Manual model entry is always available if discovery fails.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Models on file (\(p.lastModels.count))") {
                if p.lastModels.isEmpty {
                    Text("None fetched yet. Type a model id below.").font(.caption)
                }
                ForEach(p.lastModels) { m in
                    HStack {
                        Text(m.id)
                        Spacer()
                        Text(m.audioCapable ? "audio" : "chat")
                            .font(.caption2)
                            .padding(2)
                            .background(.quaternary, in: Capsule())
                    }
                }
                HStack {
                    TextField("model id", text: $manualModel)
                    Button("Use as STT") {
                        providers.upsert(p.sttModel(manualModel))
                        manualModel = ""
                    }
                    Button("Use as chat") {
                        providers.upsert(p.chatModel(manualModel))
                        manualModel = ""
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func modelPicker(_ p: ProviderProfile, field: WritableKeyPath<ProviderProfile, String>) -> some View {
        HStack {
            TextField("model id", text: Binding(
                get: { p[keyPath: field] },
                set: { newValue in
                    var copy = p
                    copy[keyPath: field] = newValue
                    providers.upsert(copy)
                }
            ))
            Menu("recent") {
                ForEach(p.lastModels) { m in
                    Button(m.id) {
                        var copy = p
                        if field == \.sttModel {
                            copy.sttModel = m.id
                        } else {
                            copy.chatModel = m.id
                        }
                        providers.upsert(copy)
                    }
                }
            }
        }
    }

    private func fetchModels(_ p: ProviderProfile) async {
        busy = true
        status = "Fetching models from \(p.name)…"
        do {
            let models = try await HTTPClient.fetchModels(provider: p, key: providers.apiKey(p.id))
            var copy = p
            copy.lastModels = models
            copy.lastFetchError = nil
            copy.lastFetchAt = Date()
            providers.upsert(copy)
            status = "Fetched \(models.count) models. Existing profile kept on failure."
        } catch {
            var copy = p
            copy.lastFetchError = error.localizedDescription
            providers.upsert(copy)
            status = "Fetch failed (profile preserved): \(error.localizedDescription)"
        }
        busy = false
    }

    private func testConn(_ p: ProviderProfile) async {
        busy = true
        status = "Connection test (models list)…"
        do {
            let models = try await HTTPClient.fetchModels(provider: p, key: providers.apiKey(p.id))
            status = "OK: \(models.count) models visible."
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
        busy = false
    }

    private var addSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add provider").font(.headline)
            TextField("Name", text: $draft.name)
            Picker("Kind", selection: $draft.kind) {
                Text("OpenAI-compatible").tag("openai")
                Text("Gemini").tag("gemini")
                Text("Anthropic").tag("anthropic")
                Text("Ollama").tag("ollama")
                Text("Mock").tag("mock")
            }
            TextField("Base URL", text: $draft.baseURL)
            TextField("STT model (optional)", text: $draft.sttModel)
            TextField("Chat model", text: $draft.chatModel)
            Text("Use a documented public API. RecAnalytiX does not scrape other apps' credentials.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismissAdd() }
                Spacer()
                Button("Add") {
                    var d = draft
                    if d.id.isEmpty { d.id = d.name.lowercased().replacingOccurrences(of: " ", with: "-") + "-" + UUID().uuidString.prefix(6) }
                    providers.upsert(d)
                    selectedID = d.id
                    dismissAdd()
                }
                .disabled(draft.name.isEmpty || draft.baseURL.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func dismissAdd() {
        draft = ProviderProfile(id: "", name: "", kind: "openai", baseURL: "", sttModel: "", chatModel: "")
        showAdd = false
    }
}

extension Collection {
    subscript(safe i: Index) -> Element? {
        indices.contains(i) ? self[i] : nil
    }
}

extension ProviderProfile {
    func name(_ v: String) -> ProviderProfile { var c = self; c.name = v; return c }
    func kind(_ v: String) -> ProviderProfile { var c = self; c.kind = v; return c }
    func baseURL(_ v: String) -> ProviderProfile { var c = self; c.baseURL = v; return c }
    func sttModel(_ v: String) -> ProviderProfile { var c = self; c.sttModel = v; return c }
    func chatModel(_ v: String) -> ProviderProfile { var c = self; c.chatModel = v; return c }
}
