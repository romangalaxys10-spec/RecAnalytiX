import SwiftUI
import AVFoundation
import AppKit

/// First-run setup.
/// Microphone status and optional AI configuration.
/// RecAnalytiX never clicks System Settings and never scrapes other apps' keys.
enum PermissionCenter {
    static var micStatus: AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    static func requestMic() async -> Bool {
        await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in
                Task { @MainActor in
                    cont.resume(returning: granted)
                }
            }
        }
    }

    @MainActor
    static func openMicSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
            ?? URL(string: "x-apple.systempreferences:com.apple.Settings.extension.Privacy")!
        NSWorkspace.shared.open(url)
    }

    @MainActor
    static func openScreenRecordingSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
            ?? URL(string: "x-apple.systempreferences:com.apple.Settings.extension.Privacy")!
        NSWorkspace.shared.open(url)
    }

    /// Reset TCC for RecAnalytiX only. User-clicked. Microphone/Accessibility only.
    static func resetTCC(service: String) -> String? {
        guard ["Microphone", "Accessibility"].contains(service) else {
            return "service not allowed: \(service)"
        }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.recanalytix.app"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        proc.arguments = ["reset", service, bundleID]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return error.localizedDescription
        }
        if proc.terminationStatus != 0 {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? "tccutil exit \(proc.terminationStatus)"
        }
        return nil
    }

    static var appURL: URL {
        let path = Bundle.main.bundlePath
        if path.hasSuffix(".app") {
            return URL(fileURLWithPath: path)
        }
        // raw binary (debug): still hand back something draggable if a bundle exists nearby
        return URL(fileURLWithPath: path)
    }
}

enum WizardNavigation {
    static func canContinue(step: Int, microphoneAllowed: Bool, busy: Bool, fetching: Bool) -> Bool {
        !busy && !fetching && (step != 0 || microphoneAllowed)
    }
}

@MainActor
final class WizardState: ObservableObject {
    @Published var step = 0
    @Published var mic: AVAudioApplication.recordPermission = .undetermined
    @Published var busy = false
    @Published var selectedProviderID: String?
    @Published var keyDraft = ""
    @Published var models: [ModelInfo] = []
    @Published var fetchNote = ""
    @Published var fetching = false
    @Published var repairing = false

    static let completedKey = "wizard.completed.v1"

    /// When Record fails on permissions, the app opens the wizard on the mic step.
    static var repairMic = false

    static var shouldShow: Bool {
        !UserDefaults.standard.bool(forKey: completedKey)
    }

    init() {
        refresh()
        selectedProviderID = nil
    }

    func refresh() {
        mic = PermissionCenter.micStatus
    }

    func requestMic() async {
        busy = true
        _ = await PermissionCenter.requestMic()
        refresh()
        busy = false
    }

    func finish() {
        UserDefaults.standard.set(true, forKey: Self.completedKey)
    }

    var micGranted: Bool { mic == .granted }
    var micDenied: Bool { mic == .denied }
    var micUndetermined: Bool { mic == .undetermined }

    static let totalSteps = 3
}

struct FirstRunWizard: View {
    @EnvironmentObject var providers: ProviderStore
    @StateObject private var wiz = WizardState()
    @Environment(\.dismiss) var dismiss

    static func checkShouldShow() -> Bool {
        WizardState.shouldShow
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                switch wiz.step {
                case 0: microphone
                case 1: providerStep
                default: done
                }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: 650, height: 600)
        .onAppear {
            wiz.refresh()
            if WizardState.repairMic {
                wiz.step = 0
                wiz.repairing = true
                WizardState.repairMic = false
            }
            if wiz.selectedProviderID == nil {
                wiz.selectedProviderID = providers.speechProviderID ?? providers.profiles.first?.id
            }
            wiz.models = providers.byID(wiz.selectedProviderID)?.lastModels ?? []
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            wiz.refresh()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform.badge.plus")
                .font(.title2)
                .foregroundStyle(.pink)
            VStack(alignment: .leading) {
                Text(wiz.repairing ? "Fix microphone access" : "Set up RecAnalytiX")
                    .font(.headline)
                Text(wiz.repairing ? "Recording permissions" : "\(wiz.step + 1) of \(WizardState.totalSteps) · " + ["Microphone", "AI (optional)", "Finish"][wiz.step])
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !wiz.repairing {
                HStack(spacing: 6) {
                    ForEach(0..<WizardState.totalSteps, id: \.self) { i in
                        Circle()
                            .fill(i <= wiz.step ? Color.pink : Color.secondary.opacity(0.3))
                            .frame(width: 8, height: 8)
                    }
                }
            }
        }
        .padding()
    }

    private var microphone: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Record conversations")
                .font(.largeTitle.bold())
            Text("Allow microphone access to record when you press Record. Nothing starts automatically.")
                .foregroundStyle(.secondary)
            statusCard(
                icon: wiz.micGranted ? "mic.fill" : "mic.slash",
                title: wiz.micGranted ? "Microphone ready" : wiz.micDenied ? "Microphone blocked" : "Microphone access needed",
                subtitle: wiz.micGranted ? "You can record after participants consent." : wiz.micDenied ? "Enable RecAnalytiX in System Settings, then return here." : "macOS will ask you to allow microphone access.",
                ok: wiz.micGranted
            )
            if wiz.micUndetermined {
                Button {
                    Task { await wiz.requestMic() }
                } label: {
                    Label(wiz.busy ? "Waiting for macOS…" : "Allow microphone", systemImage: "mic")
                }
                .buttonStyle(.borderedProminent)
                .disabled(wiz.busy)
            } else if wiz.micDenied {
                Button {
                    Task {
                        let err = PermissionCenter.resetTCC(service: "Microphone")
                        if let err {
                            wiz.fetchNote = "tccutil: \(err)"
                        }
                        await wiz.requestMic()
                    }
                } label: {
                    Label(wiz.busy ? "Asking macOS…" : "Repair: reset and ask again", systemImage: "wrench.and.screwdriver")
                }
                .buttonStyle(.borderedProminent)
                .disabled(wiz.busy)
                Button {
                    PermissionCenter.openMicSettings()
                } label: {
                    Label("Open Microphone settings", systemImage: "gear")
                }
                .buttonStyle(.bordered)
                Text("Turn on RecAnalytiX in Privacy & Security → Microphone. Return here to refresh its status.")
                    .font(.callout)
                Button("Check again") { wiz.refresh() }
            }
            Divider()
            DisclosureGroup("Optional · Record remote participants’ audio") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("For Zoom or Teams, you can choose system audio when recording. This optional feature may require macOS Screen & System Audio Recording permission. Microphone-only recording does not need it.")
                    HStack(spacing: 16) {
                        DragAppIcon(destination: .screenRecording)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Add RecAnalytiX if macOS offers an app list, then enable the app yourself.")
                            Button("Open Screen & System Audio Recording settings") {
                                PermissionCenter.openScreenRecordingSettings()
                            }
                        }
                    }
                }
                .font(.callout)
                .padding(.top, 8)
            }
            Label("Your recordings stay on this Mac until you choose to process or share them.", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

}

struct DragAppIcon: View {
    enum Destination {
        case screenRecording

        var label: String {
            switch self {
            case .screenRecording: return "Screen & System Audio Recording"
            }
        }
    }

    let destination: Destination

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .shadow(radius: 5, y: 2)
            Text("RecAnalytiX")
                .font(.caption)
            Text("drag me → \(destination.label)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.pink.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        )
        .onDrag {
            let url = PermissionCenter.appURL
            let item = NSItemProvider()
            item.suggestedName = "RecAnalytiX"
            _ = item.registerObject(url as NSURL, visibility: .all)
            return item
        }
        .help("Drag RecAnalytiX into \(destination.label)")
    }
}

extension FirstRunWizard {
    private var providerStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect AI (optional)")
                .font(.largeTitle.bold())
            Text("You can record without AI. Choose a provider for transcription and analysis, or set it up later in Settings. Model discovery contacts that provider; it does not upload recordings.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("Provider", selection: Binding(
                get: { wiz.selectedProviderID },
                set: { id in
                    wiz.selectedProviderID = id
                    wiz.models = providers.byID(id)?.lastModels ?? []
                    wiz.fetchNote = ""
                    wiz.keyDraft = ""
                }
            )) {
                Text("Select provider").tag(String?.none)
                ForEach(providers.profiles) { p in
                    Text(p.name).tag(Optional(p.id))
                }
            }
            .disabled(wiz.fetching)
            Text("Add custom providers in Settings → Providers.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let p = providers.byID(wiz.selectedProviderID) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Configure \(p.name)").font(.headline)
                        if p.kind == "ollama" {
                            Text("Local server. No API key. Make sure Ollama is running at \(p.baseURL).")
                                .font(.caption)
                        } else if p.kind == "mock" {
                            Text("Offline mock. No key, no network. Good for a first try of Process and Chat.")
                                .font(.caption)
                        } else {
                            HStack {
                                SecureField("API key (paste, not shown again)", text: $wiz.keyDraft)
                                Button("Save key") {
                                    do {
                                        try providers.setKey(p.id, wiz.keyDraft)
                                    } catch {
                                        wiz.fetchNote = "Keychain save failed: \(error.localizedDescription)"
                                        return
                                    }
                                    wiz.keyDraft = ""
                                    wiz.fetchNote = "Key saved to Keychain."
                                }
                                .disabled(wiz.keyDraft.isEmpty)
                                if providers.hasKey(p.id) {
                                    Text("Key saved")
                                        .font(.caption)
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                        Text("Speech-to-text model").font(.caption).bold()
                        HStack {
                            TextField("STT model", text: Binding(
                                get: { p.sttModel },
                                set: { providers.upsert(p.sttModel($0)) }
                            ))
                            Menu("Choose") {
                                ForEach(wiz.models) { m in
                                    Button(m.id) {
                                        providers.upsert(p.sttModel(m.id))
                                    }
                                }
                            }
                        }
                        Text("Analysis & chat model").font(.caption).bold()
                        HStack {
                            TextField("Chat model", text: Binding(
                                get: { p.chatModel },
                                set: { providers.upsert(p.chatModel($0)) }
                            ))
                            Menu("Choose") {
                                ForEach(wiz.models) { m in
                                    Button(m.id) {
                                        providers.upsert(p.chatModel(m.id))
                                    }
                                }
                            }
                        }
                        HStack {
                            Button("Fetch models / check connection") {
                                Task { await fetchModels(p) }
                            }
                            .disabled(wiz.fetching)
                            if wiz.fetching { ProgressView().controlSize(.small) }
                        }
                        HStack {
                            Button(providers.speechProviderID == p.id ? "Selected for transcription" : "Use for transcription") {
                                providers.speechProviderID = p.id
                                providers.persist()
                                wiz.fetchNote = "Selected \(p.name) for transcription."
                            }
                            .disabled(!p.sttSupported || providers.speechProviderID == p.id)
                            Button(providers.chatProviderID == p.id ? "Selected for chat" : "Use for analysis & chat") {
                                providers.chatProviderID = p.id
                                providers.persist()
                                wiz.fetchNote = "Selected \(p.name) for analysis and chat."
                            }
                            .disabled(p.chatModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || providers.chatProviderID == p.id)
                        }
                        if !wiz.fetchNote.isEmpty {
                            Text(wiz.fetchNote)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !wiz.models.isEmpty {
                            Text("\(wiz.models.count) models on file. Audio-capable: \(wiz.models.filter(\.audioCapable).count).")
                                .font(.caption)
                        }
                        Text("A failed fetch keeps your existing settings. Model availability depends on the provider.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                }
                .padding(16)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                .disabled(wiz.fetching)
            } else {
                Text("Select a provider above.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func fetchModels(_ p: ProviderProfile) async {
        guard !wiz.fetching else { return }
        wiz.fetching = true
        defer { wiz.fetching = false }
        wiz.fetchNote = "Fetching models from \(p.name)…"
        do {
            let list = try await HTTPClient.fetchModels(provider: p, key: providers.apiKey(p.id))
            guard var copy = providers.byID(p.id) else { return }
            copy.lastModels = list
            copy.lastFetchError = nil
            copy.lastFetchAt = Date()
            providers.upsert(copy)
            wiz.models = list
            wiz.fetchNote = "Fetched \(list.count) models. Existing profile kept."
        } catch {
            guard var copy = providers.byID(p.id) else { return }
            copy.lastFetchError = error.localizedDescription
            providers.upsert(copy)
            wiz.fetchNote = "Fetch failed (profile preserved): \(error.localizedDescription)"
        }
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: wiz.micGranted ? "checkmark.seal.fill" : "mic.slash")
                .font(.system(size: 42))
                .foregroundStyle(wiz.micGranted ? .green : .orange)
            Text(wiz.micGranted ? "Ready to record" : "Setup saved")
                .font(.largeTitle.bold())
            Text(wiz.micGranted ? "Press Record after everyone has agreed to be recorded." : "You can browse the app now. Recording requires microphone access.")
                .foregroundStyle(.secondary)
            row("Microphone", wiz.micGranted ? "Allowed" : "Needs access")
            row("Transcription", providerStatus(providers.byID(providers.speechProviderID), speech: true))
            row("Analysis & chat", providerStatus(providers.byID(providers.chatProviderID), speech: false))
            Text("AI model and connection settings can be changed at any time. A saved configuration is not proof of a working AI connection.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            Label("Record → Add notes → Process → Chat or share", systemImage: "waveform")
                .font(.callout)
        }
    }

    private func providerStatus(_ p: ProviderProfile?, speech: Bool) -> String {
        guard let p else { return "Set up later" }
        let model = speech ? p.sttModel : p.chatModel
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "Choose model in Settings" }
        if p.kind == "mock" { return "Demo only (not real AI)" }
        if p.kind != "ollama" && !providers.hasKey(p.id) { return "API key needed" }
        return "\(p.name) · Configured"
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.callout)
            Spacer()
            Text(value).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func statusCard(icon: String, title: String, subtitle: String, ok: Bool) -> some View {
        HStack {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(ok ? .green : .secondary)
            VStack(alignment: .leading) {
                Text(title).font(.callout).bold()
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var footer: some View {
        HStack {
            if !wiz.repairing && wiz.step > 0 {
                Button("Back") { wiz.step -= 1 }
                    .disabled(wiz.fetching || wiz.busy)
            }
            if wiz.repairing || wiz.step == 0 {
                Button("Not now") {
                    if !wiz.repairing { wiz.finish() }
                    dismiss()
                }
                .disabled(wiz.busy)
            }
            if !wiz.repairing && wiz.step == 1 {
                Button("Set up AI later") { wiz.step = 2 }
                    .disabled(wiz.fetching)
            }
            Spacer()
            if wiz.repairing {
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!wiz.micGranted || wiz.busy)
            } else if wiz.step < WizardState.totalSteps - 1 {
                Button("Continue") { wiz.step += 1 }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!WizardNavigation.canContinue(step: wiz.step, microphoneAllowed: wiz.micGranted, busy: wiz.busy, fetching: wiz.fetching))
            } else {
                Button("Open RecAnalytiX") {
                    wiz.finish()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }
}
