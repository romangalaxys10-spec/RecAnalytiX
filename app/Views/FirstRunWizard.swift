import SwiftUI
import AVFoundation
import AppKit
import ApplicationServices

/// First-run setup.
/// Mic TCC, Accessibility drag-and-drop, and at least one AI provider/model.
/// RecAnalytiX never clicks System Settings and never scrapes other apps' keys.
enum PermissionCenter {
    static var micStatus: AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    static var accessibilityGranted: Bool {
        AXIsProcessTrusted()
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

    /// Reset TCC for RecAnalytiX only. User-clicked. Not a global mic reset.
    static func resetTCC(service: String) -> String? {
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

    /// Apple's official prompt. Opens a system dialog; we do not click Settings.
    static func promptAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let opts = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    @MainActor
    static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            ?? URL(string: "x-apple.systempreferences:com.apple.Settings.extension.Privacy")!
        NSWorkspace.shared.open(url)
    }

    @MainActor
    static func openScreenRecordingSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
            ?? URL(string: "x-apple.systempreferences:com.apple.Settings.extension.Privacy")!
        NSWorkspace.shared.open(url)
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

@MainActor
final class WizardState: ObservableObject {
    @Published var step = 0
    @Published var mic: AVAudioApplication.recordPermission = .undetermined
    @Published var ax = false
    @Published var busy = false
    @Published var storePath = ""
    @Published var selectedProviderID: String?
    @Published var keyDraft = ""
    @Published var models: [ModelInfo] = []
    @Published var fetchNote = ""
    @Published var fetching = false
    @Published var demoRan = false
    @Published var demoError: String?
    @Published var demoRecordingID: String?

    static let completedKey = "wizard.completed.v1"

    /// When Record fails on permissions, the app opens the wizard on the mic step.
    static var repairMic = false

    static var shouldShow: Bool {
        !UserDefaults.standard.bool(forKey: completedKey)
    }

    init() {
        refresh()
        storePath = AppState.defaultRoot()
        selectedProviderID = nil
    }

    func refresh() {
        mic = PermissionCenter.micStatus
        ax = PermissionCenter.accessibilityGranted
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

    static let totalSteps = 6
}

struct FirstRunWizard: View {
    @EnvironmentObject var providers: ProviderStore
    @EnvironmentObject var app: AppState
    @StateObject private var wiz = WizardState()
    @Environment(\.dismiss) var dismiss

    static func checkShouldShow() -> Bool {
        WizardState.shouldShow
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch wiz.step {
                case 0: welcome
                case 1: microphone
                case 2: accessibility
                case 3: providerStep
                case 4: howTo
                default: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
            Divider()
            footer
        }
        .frame(width: 620, height: 560)
        .onAppear {
            wiz.refresh()
            if WizardState.repairMic {
                wiz.step = 1
                WizardState.repairMic = false
            }
            if wiz.selectedProviderID == nil {
                wiz.selectedProviderID = providers.speechProviderID ?? providers.profiles.first?.id
            }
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
                Text("Welcome to RecAnalytiX")
                    .font(.headline)
                Text("Step \(wiz.step + 1) of \(WizardState.totalSteps)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<WizardState.totalSteps, id: \.self) { i in
                    Circle()
                        .fill(i <= wiz.step ? Color.pink : Color.secondary.opacity(0.3))
                        .frame(width: 8, height: 8)
                }
            }
        }
        .padding()
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What this app does")
                .font(.title3).bold()
            bullet("Records your microphone to AAC/m4a after you press Record.")
            bullet("Keeps notes, instructions, participants, transcript, and analysis on this Mac.")
            bullet("Sends audio/text to an AI provider only when you press Process.")
            bullet("First run walks mic, Accessibility, and one provider/model.")
            Text("What it does not do")
                .font(.title3).bold()
            bullet("Mic is the default. System audio (Zoom/Teams) is optional, audio-only, and only if you tick it.")
            bullet("No clicking System Settings or other apps. You drag / toggle.")
            bullet("No automatic upload to ZCode, Gemini, or ChatGPT.")
            Text("Storage: \(wiz.storePath)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private var microphone: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Microphone")
                .font(.title3).bold()
            Text("RecAnalytiX needs macOS microphone access. Drag the icon into the Microphone list, or use Repair / Open Settings.")
            HStack(spacing: 16) {
                DragAppIcon(destination: .microphone)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Drag into Privacy & Security → Microphone")
                        .font(.callout).bold()
                    Text("Or press Repair. RecAnalytiX does not click the toggle for you.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))

            statusCard(
                icon: wiz.micGranted ? "mic.fill" : "mic.slash",
                title: wiz.micGranted ? "Granted" : wiz.micDenied ? "Denied" : "Not asked yet",
                subtitle: "TCC microphone permission",
                ok: wiz.micGranted
            )
            if wiz.micUndetermined {
                Button {
                    Task { await wiz.requestMic() }
                } label: {
                    Label("Allow microphone", systemImage: "mic.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)
                .disabled(wiz.busy)
            }
            if wiz.micDenied {
                Label("Access is denied. Try Repair first (resets RecAnalytiX's mic entry and asks macOS again). If that does not pop a prompt, use Open Settings and toggle RecAnalytiX on.", systemImage: "wrench.and.screwdriver")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Button {
                    Task {
                        let err = PermissionCenter.resetTCC(service: "Microphone")
                        if let err {
                            wiz.fetchNote = "tccutil: \(err)"
                        }
                        await wiz.requestMic()
                    }
                } label: {
                    Label("Repair: reset mic permission and ask again", systemImage: "wrench.and.screwdriver")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(wiz.busy)
                Button {
                    PermissionCenter.openMicSettings()
                } label: {
                    Label("Open Microphone settings", systemImage: "gear")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
            }
            if wiz.micGranted {
                Label("Microphone access granted. Record will still wait for you to press it.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }

            Divider()
            Text("Optional: system audio (remote participants)")
                .font(.headline)
            Text("If you record Zoom/Teams and want the other side, drag the same icon into Screen Recording. RecAnalytiX captures audio only, never video, and only when you tick the box on the Record screen.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                DragAppIcon(destination: .screenRecording)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Drag into Privacy & Security → Screen Recording")
                        .font(.callout).bold()
                    Text("System audio is a second m4a. Mic still records. Nothing is sent anywhere until Process.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        PermissionCenter.openScreenRecordingSettings()
                    } label: {
                        Label("Open Screen Recording settings", systemImage: "gear")
                    }
                }
            }
            .padding(12)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))

            Text("Screen Recording, Full Disk, Automation, and Apple Events for controlling other apps are not requested. System-audio capture uses Screen Recording for audio only.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

}

struct DragAppIcon: View {
    enum Destination {
        case microphone
        case screenRecording
        case accessibility

        var label: String {
            switch self {
            case .microphone: return "Microphone"
            case .screenRecording: return "Screen Recording"
            case .accessibility: return "Accessibility"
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
    private var accessibility: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Accessibility")
                .font(.title3).bold()
            Text("Drag the RecAnalytiX icon into the Accessibility list, or press + in System Settings and add the app. RecAnalytiX does not toggle that switch for you.")
            HStack(spacing: 18) {
                draggableAppIcon
                VStack(alignment: .leading, spacing: 8) {
                    Text("Drag this icon into Accessibility")
                        .font(.callout).bold()
                    Text("Or click + in System Settings → Privacy & Security → Accessibility, then add RecAnalytiX.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button {
                            PermissionCenter.openAccessibilitySettings()
                        } label: {
                            Label("Open Accessibility", systemImage: "gear")
                        }
                        Button {
                            PermissionCenter.promptAccessibility()
                        } label: {
                            Label("Ask macOS to prompt", systemImage: "questionmark.bubble")
                        }
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([PermissionCenter.appURL])
                        } label: {
                            Label("Reveal app", systemImage: "folder")
                        }
                    }
                    Button {
                        let err = PermissionCenter.resetTCC(service: "Accessibility")
                        wiz.fetchNote = err ?? "Accessibility TCC reset. Reopen RecAnalytiX, then drag the icon again."
                        wiz.refresh()
                    } label: {
                        Label("Repair: reset Accessibility for RecAnalytiX", systemImage: "wrench.and.screwdriver")
                    }
                }
            }
            .padding(14)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))

            statusCard(
                icon: wiz.ax ? "accessibility" : "accessibility",
                title: wiz.ax ? "Granted" : "Not granted yet",
                subtitle: "AXIsProcessTrusted",
                ok: wiz.ax
            )
            if wiz.ax {
                Label("Accessibility granted. This build still does not control other apps.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            } else {
                Label("You can skip this and grant later. After granting, quit and reopen RecAnalytiX.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("RecAnalytiX does not use Accessibility to click other apps or to type into them.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var draggableAppIcon: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
                .shadow(radius: 6, y: 2)
            Text("RecAnalytiX")
                .font(.caption)
            Text("drag me →")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.pink.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        )
        .onDrag {
            let url = PermissionCenter.appURL
            let item = NSItemProvider()
            item.suggestedName = "RecAnalytiX"
            _ = item.registerObject(url as NSURL, visibility: .all)
            return item
        }
        .help("Drag RecAnalytiX into the Accessibility list")
    }

    private var providerStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AI provider and model")
                .font(.title3).bold()
            Text("Pick at least one provider. Paste its API key (stored in the login Keychain). Choose speech-to-text and chat models. You can fetch the model list or type ids. Nothing is called until you press Process later.")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))], spacing: 8) {
                    ForEach(providers.profiles) { p in
                        Button {
                            wiz.selectedProviderID = p.id
                            wiz.models = p.lastModels
                            wiz.fetchNote = ""
                            wiz.keyDraft = ""
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(p.name).bold().lineLimit(1)
                                Text(p.kind)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 4) {
                                    Image(systemName: providers.hasKey(p.id) ? "key.fill" : "key")
                                        .font(.caption2)
                                        .foregroundStyle(providers.hasKey(p.id) ? .green : .secondary)
                                    if providers.speechProviderID == p.id {
                                        Text("STT").font(.caption2)
                                    }
                                    if providers.chatProviderID == p.id {
                                        Text("chat").font(.caption2)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(
                                wiz.selectedProviderID == p.id ? Color.pink.opacity(0.15) : Color(nsColor: .controlBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(wiz.selectedProviderID == p.id ? Color.pink : Color.clear, lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 140)

            if let p = providers.byID(wiz.selectedProviderID) {
                Form {
                    Section("Configure \(p.name)") {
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
                                    var notes = ["Key saved to Keychain (\(providers.peekKeyLength(p.id)) chars)."]
                                    if providers.speechProviderID == nil {
                                        providers.speechProviderID = p.id
                                        notes.append("Set as STT.")
                                    }
                                    if providers.chatProviderID == nil {
                                        providers.chatProviderID = p.id
                                        notes.append("Set as chat.")
                                    }
                                    providers.persist()
                                    wiz.fetchNote = notes.joined(separator: " ")
                                }
                                .disabled(wiz.keyDraft.isEmpty)
                                if providers.hasKey(p.id) {
                                    Text("stored, \(providers.peekKeyLength(p.id)) chars")
                                        .font(.caption)
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                        HStack {
                            TextField("STT model", text: Binding(
                                get: { p.sttModel },
                                set: { providers.upsert(p.sttModel($0)) }
                            ))
                            Menu("pick") {
                                ForEach(wiz.models) { m in
                                    Button(m.id) {
                                        providers.upsert(p.sttModel(m.id))
                                    }
                                }
                            }
                        }
                        HStack {
                            TextField("Chat model", text: Binding(
                                get: { p.chatModel },
                                set: { providers.upsert(p.chatModel($0)) }
                            ))
                            Menu("pick") {
                                ForEach(wiz.models) { m in
                                    Button(m.id) {
                                        providers.upsert(p.chatModel(m.id))
                                    }
                                }
                            }
                        }
                        HStack {
                            Button("Fetch models") {
                                Task { await fetchModels(p) }
                            }
                            .disabled(wiz.fetching)
                            Button("Use as speech + chat") {
                                providers.speechProviderID = p.id
                                providers.chatProviderID = p.id
                                providers.persist()
                                wiz.fetchNote = "Set \(p.name) as STT and chat provider."
                            }
                            if p.kind != "mock" {
                                Button("Connection test (models list)") {
                                    Task { await fetchModels(p) }
                                }
                                .disabled(wiz.fetching)
                            }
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
                        Text("A failed fetch keeps the existing profile and models. Manual ids always work.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)
                .frame(maxHeight: 220)
            } else {
                Text("Select a provider above.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func fetchModels(_ p: ProviderProfile) async {
        wiz.fetching = true
        wiz.fetchNote = "Fetching models from \(p.name)…"
        do {
            let list = try await HTTPClient.fetchModels(provider: p, key: providers.apiKey(p.id))
            var copy = p
            copy.lastModels = list
            copy.lastFetchError = nil
            copy.lastFetchAt = Date()
            providers.upsert(copy)
            wiz.models = list
            wiz.fetchNote = "Fetched \(list.count) models. Existing profile kept."
        } catch {
            var copy = p
            copy.lastFetchError = error.localizedDescription
            providers.upsert(copy)
            wiz.fetchNote = "Fetch failed (profile preserved): \(error.localizedDescription)"
        }
        wiz.fetching = false
    }

    private var howTo: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("End-to-end in five moves")
                    .font(.title3).bold()
                Text("After this wizard you can record a real meeting. This tour is what you will actually do.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                howCard(1, "Record", "record.circle", "Home screen. Type a title, tick consent, press Record. Red badge, timer, level meter. Stop saves m4a.")
                howCard(2, "Notes", "square.and.pencil", "Open the recording. Edit title, About, Instructions (English), participant names. Instructions go to every analysis and chat.")
                howCard(3, "Process", "sparkles", "Press Process. RecAnalytiX names the audio host and text host. Nothing uploads until you press it. Transcript, outline, decisions, actions, analysis.")
                howCard(4, "Chat", "bubble.left.and.bubble.right", "Ask questions about that recording. [mm:ss] citations are kept only if the time exists in the transcript.")
                howCard(5, "Export", "square.and.arrow.up", "Share the m4a, copy markdown, or copy a pack for ZCode / Gemini / GPT. RecAnalytiX does not upload by itself.")
                Divider()
                Text("Consent: tick the box only when participants know they are recorded. Mic-only: remote Zoom/Teams audio is not captured unless it plays through your speakers into the mic.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func howCard(_ n: Int, _ title: String, _ icon: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.pink)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(n). \(title)").font(.callout).bold()
                Text(body).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }

    private var done: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 48))
                .foregroundStyle(.green)
            Text("Ready")
                .font(.title2).bold()
            VStack(alignment: .leading, spacing: 8) {
                row("Mic", wiz.micGranted ? "granted" : "not granted")
                row("Accessibility", wiz.ax ? "granted" : "skipped / not granted")
                let speech = providers.speech()
                let chat = providers.chat()
                row("STT provider", speech.map { "\($0.name) / \($0.sttModel)" } ?? "none")
                row("Chat provider", chat.map { "\($0.name) / \($0.chatModel)" } ?? "none")
                row("Key on STT", speech.map { providers.hasKey($0.id) || $0.kind == "ollama" || $0.kind == "mock" ? "yes/local" : "no" } ?? "—")
            }
            .padding()
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))

            if providers.speech() == nil || providers.chat() == nil {
                Label("No provider selected. You can still finish and add one in Settings. Process needs a chat provider; transcribe needs an STT provider.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text(wiz.micGranted
                 ? "Press Record when participants have consented."
                 : "Microphone is still not granted. Allow it later from the Record screen or System Settings.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)

            Divider()
            Text("Test drive (offline, mock provider, synthetic tone — no real mic, no credits)")
                .font(.headline)
            Text("Creates a demo recording, transcribes it with the mock adapter, runs analysis, and opens it so you can try Chat and Export immediately.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let err = wiz.demoError {
                Text(err).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button {
                    Task { await runDemo() }
                } label: {
                    if wiz.busy {
                        ProgressView()
                        Text("Running demo…")
                    } else {
                        Label(wiz.demoRan ? "Re-run demo" : "Run end-to-end demo", systemImage: "play.circle")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(wiz.busy)
                if wiz.demoRan, let id = wiz.demoRecordingID {
                    Button("Open the demo recording") {
                        wiz.finish()
                        dismiss()
                        if let rec = app.recordings.first(where: { $0.id == id }) {
                            app.loadDetail(rec)
                        }
                    }
                }
            }
            if wiz.demoRan {
                Label("Demo finished. Transcript, analysis, chat, and export are live on that recording.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
            }
        }
    }

    @MainActor
    private func runDemo() async {
        wiz.busy = true
        wiz.demoError = nil
        defer { wiz.busy = false }
        let mock = app.mockProfile()
        app.providers.upsert(mock)
        // Demo always uses mock so a real key is never spent during onboarding.
        app.providers.speechProviderID = app.providers.speechProviderID ?? mock.id
        app.providers.chatProviderID = app.providers.chatProviderID ?? mock.id

        guard let audio = SyntheticAudio.writeSineM4A(seconds: 1.5) else {
            wiz.demoError = "Could not write synthetic m4a (afconvert)."
            return
        }
        guard let rec = app.createRecording(title: "Wizard demo") else {
            wiz.demoError = app.loadError ?? "Could not create demo recording"
            return
        }
        app.attachAudio(recID: rec.id, src: audio, duration: 1.5)
        do {
            try await app.processing.runAll(
                recording: app.recordings.first { $0.id == rec.id } ?? rec,
                audioPath: audio.path,
                stt: mock,
                chat: mock,
                keyStt: nil,
                keyChat: nil
            )
            wiz.demoRan = true
            wiz.demoRecordingID = rec.id
            app.loadDetail(app.recordings.first { $0.id == rec.id } ?? rec)
        } catch {
            wiz.demoError = error.localizedDescription
        }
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
            if wiz.step > 0 {
                Button("Back") { wiz.step -= 1 }
            }
            if wiz.step == 2 || wiz.step == 3 {
                Button("Skip for now") {
                    wiz.step += 1
                }
            }
            if wiz.step == 4 {
                Button("Skip tour") {
                    wiz.step += 1
                }
            }
            Spacer()
            if wiz.step < WizardState.totalSteps - 1 {
                Button(wiz.step == 0 ? "Get started" : "Continue") {
                    wiz.step += 1
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            } else {
                Button("Start using RecAnalytiX") {
                    wiz.finish()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 6))
                .foregroundStyle(.pink)
                .padding(.top, 6)
            Text(text)
        }
    }
}
