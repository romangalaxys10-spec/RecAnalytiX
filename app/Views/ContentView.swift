import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var providers: ProviderStore
    @EnvironmentObject var recorder: RecorderEngine
    @EnvironmentObject var updates: UpdateService
    @State private var showSettings = false
    @State private var newTitle = ""
    @State private var showNewSheet = false
    @State private var showWizard = FirstRunWizard.checkShouldShow()
    @State private var showUpdate = false

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .navigationTitle("RecAnalytiX")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showNewSheet = true
                } label: {
                    Label("New recording", systemImage: "record.circle")
                }
                Button {
                    showSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(providers)
                .frame(minWidth: 780, minHeight: 560)
        }
        .sheet(isPresented: $showNewSheet) {
            NewRecordingSheet(title: $newTitle) { title in
                if app.createRecording(title: title) == nil {
                    app.toast = app.loadError ?? "Could not create recording"
                }
            }
        }
        .sheet(isPresented: $showWizard, onDismiss: { recorder.syncPermission() }) {
            FirstRunWizard()
                .environmentObject(providers)
                .environmentObject(app)
                .interactiveDismissDisabled(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .newRecording)) { _ in
            showNewSheet = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { _ in
            showSettings = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .openWizard)) { _ in
            showWizard = true
        }
        .onChange(of: updates.available) { av in
            if av != nil { showUpdate = true }
        }
        .sheet(isPresented: $showUpdate) {
            UpdateOfferView()
                .environmentObject(updates)
                .frame(width: 420)
        }
        .overlay(alignment: .bottom) {
            if let toast = app.toast {
                Text(toast)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                            app.toast = nil
                        }
                    }
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .alert("Store error", isPresented: Binding(
            get: { app.loadError != nil },
            set: { if !$0 { app.loadError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(app.loadError ?? "")
        }
    }

    private var subtitle: String {
        if recorder.isRecording {
            return "Recording… \(Clock.format(recorder.elapsed))"
        }
        if let rec = app.selected() {
            return rec.title
        }
        return "Mic-only meeting recorder"
    }

    @ViewBuilder
    private var detail: some View {
        if recorder.isRecording {
            RecorderHome()
        } else if let sel = app.selectedID, app.recordings.contains(where: { $0.id == sel }) {
            RecordingDetailView()
        } else {
            RecorderHome()
        }
    }

    private var sidebar: some View {
        List(selection: Binding(
            get: { app.selectedID },
            set: { id in
                if let id, let rec = app.recordings.first(where: { $0.id == id }) {
                    app.loadDetail(rec)
                } else {
                    app.selectedID = nil
                }
            }
        )) {
            Section("Capture") {
                Button {
                    showNewSheet = true
                } label: {
                    Label("New recording", systemImage: "record.circle")
                }
                .buttonStyle(.plain)
                Button {
                    showSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .buttonStyle(.plain)
            }
            Section("Recordings (\(app.recordings.count))") {
                if app.recordings.isEmpty {
                    Text("Nothing yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(app.recordings) { rec in
                    HStack(spacing: 8) {
                        Image(systemName: icon(for: rec))
                            .foregroundStyle(rec.status == "error" ? Color.orange : Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rec.title)
                                .lineLimit(1)
                            Text("\(rec.statusDisplay) · \(Clock.format(rec.durationSecs))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if rec.hasAnalysis {
                            Image(systemName: "checkmark.seal")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }
                    .tag(rec.id)
                    .contextMenu {
                        Button("Delete", role: .destructive) {
                            app.delete(rec.id)
                        }
                    }
                }
            }
            Section {
                Label("Mic-only. Remote call audio is not captured.", systemImage: "mic.slash")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.sidebar)
    }

    private func icon(for rec: Recording) -> String {
        switch rec.status {
        case "recording": return "record.circle.fill"
        case "error": return "exclamationmark.triangle"
        case "processing": return "sparkles"
        default: return "waveform"
        }
    }
}

struct UpdateOfferView: View {
    @EnvironmentObject var updates: UpdateService
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Update available", systemImage: "arrow.down.circle.fill")
                .font(.title3).bold()
            if let rel = updates.available {
                Text("\(rel.name) (\(rel.tag))")
                    .font(.headline)
                Text("Current: \(UpdateService.currentVersion)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView {
                    Text(rel.notes.isEmpty ? "See release notes on GitHub." : rel.notes)
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                Text("RecAnalytiX downloads the zip to Downloads. You unzip and drag to Applications. It does not replace the running app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let note = updates.note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Later") { dismiss() }
                Spacer()
                Button("Open release page") {
                    updates.openRelease()
                    dismiss()
                }
                Button("Download .app.zip") {
                    Task {
                        await updates.download()
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
    }
}

struct NewRecordingSheet: View {
    @Binding var title: String
    var onStart: (String) -> Void
    @Environment(\.dismiss) var dismiss
    @State private var consent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("New recording", systemImage: "record.circle")
                .font(.title2).bold()
            TextField("Meeting title", text: $title)
                .textFieldStyle(.roundedBorder)
            Toggle(isOn: $consent) {
                Text("All participants have been told this meeting is recorded.")
            }
            .toggleStyle(.checkbox)
            Label("Mic-only. RecAnalytiX does not capture system audio or other apps.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create") {
                    onStart(title)
                    title = ""
                    dismiss()
                }
                .disabled(!consent)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

struct RecorderHome: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var recorder: RecorderEngine
    @State private var title = ""
    @State private var consent = false
    @State private var captureSystem = false
    @State private var systemGranted = SystemAudioRecorder.preflightGranted()

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    if recorder.isRecording {
                        RecordingLiveView()
                            .frame(maxWidth: 520)
                            .padding(.top, max(40, geo.size.height * 0.12))
                    } else {
                        idle
                            .frame(maxWidth: 480)
                            .padding(.top, max(32, geo.size.height * 0.08))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: geo.size.height)
            }
        }
    }

    private var idle: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(Color.pink.opacity(0.12))
                    .frame(width: 88, height: 88)
                Image(systemName: "waveform")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(Color.pink)
            }
            VStack(spacing: 6) {
                Text("Ready to record")
                    .font(.title2).bold()
                Text("Capture your microphone, save an m4a, then run analysis with your own providers.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            TextField("Meeting title", text: $title)
                .textFieldStyle(.roundedBorder)
            Toggle(isOn: $consent) {
                Text("Participants have been notified")
                    .font(.callout)
            }
            .toggleStyle(.checkbox)
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(isOn: $captureSystem) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also capture system audio (Zoom / Teams remote)")
                        .font(.callout)
                    Text(systemGranted
                         ? "Screen Recording permission is used for audio only. No video is saved."
                         : "Needs Screen Recording. The wizard can grant it, or press Record and macOS will ask.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            .disabled(recorder.isRecording)

            Button {
                Task { await startFlow() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "record.circle")
                        .font(.title3)
                    Text("Record")
                        .font(.title3).bold()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(!consent)

            if let err = recorder.lastError {
                Label(err, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if recorder.permissionGranted == false {
                Button {
                    WizardState.repairMic = true
                    NotificationCenter.default.post(name: .openWizard, object: nil)
                } label: {
                    Label("Fix microphone in the setup wizard", systemImage: "wrench.and.screwdriver")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Label("Nothing uploads until you press Process.", systemImage: "lock.shield")
                Label("Pick speech + chat providers in Settings.", systemImage: "cpu")
                Label("Export copies a pack; RecAnalytiX does not post to ZCode/Gemini/GPT.", systemImage: "square.and.arrow.up")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func startFlow() async {
        recorder.syncPermission()
        let granted = await recorder.requestPermission()
        guard granted else {
            recorder.lastError = "Microphone permission is blocking Record. Opening the setup wizard to repair it."
            WizardState.repairMic = true
            NotificationCenter.default.post(name: .openWizard, object: nil)
            return
        }
        let rec = app.beginRecording(
            title: title.isEmpty ? "Meeting \(Date().formatted(date: .abbreviated, time: .shortened))" : title
        )
        guard let rec else { return }
        let dir = URL(fileURLWithPath: app.storeRoot)
            .appendingPathComponent("recordings")
            .appendingPathComponent(rec.id)
        let url = dir.appendingPathComponent("audio.m4a")
        if captureSystem {
            let granted = await SystemAudioRecorder.requestAccess()
            var started = false
            if granted {
                started = await app.systemAudio.start(to: dir.appendingPathComponent("system.m4a"))
            }
            if !started {
                app.toast = app.systemAudio.lastError ?? "System audio not captured (permission or stream failed). Mic still records."
            }
        }
        if recorder.start(to: url) {
            recorder.activeRecordingID = rec.id
            app.selectedID = nil
            title = ""
            consent = false
        } else {
            app.update(rec.id, patch: ["status": "error"])
            app.systemAudio.stop()
            recorder.syncPermission()
            if !recorder.permissionGranted {
                recorder.lastError = "Microphone access is required."
                WizardState.repairMic = true
                NotificationCenter.default.post(name: .openWizard, object: nil)
            } else {
                recorder.lastError = recorder.lastError ?? "Microphone could not start. Check your audio input device and try again."
            }
        }
    }
}

struct RecordingLiveView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var recorder: RecorderEngine

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 10) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 14, height: 14)
                    .opacity(recorder.isRecording ? (Int(recorder.elapsed * 2) % 2 == 0 ? 1 : 0.25) : 0)
                Text("RECORDING")
                    .font(.caption).bold()
                    .foregroundStyle(.red)
                    .kerning(1.2)
                Spacer()
                Text(Clock.format(recorder.elapsed))
                    .font(.system(.title, design: .monospaced).weight(.medium))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(nsColor: .controlBackgroundColor))
                    Capsule()
                        .fill(LinearGradient(colors: [.green, .yellow, .red], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * CGFloat(min(1, max(0.02, (recorder.level + 60) / 60))))
                }
            }
            .frame(height: 14)

            HStack {
                Label("Mic-only", systemImage: "mic")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Label("Consent confirmed", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.green)
            }

            Button {
                stopAndSave()
            } label: {
                HStack {
                    Image(systemName: "stop.fill")
                    Text("Stop and save")
                        .font(.title3).bold()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.primary)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Color.red.opacity(0.35), lineWidth: 1)
        )
    }

    private func stopAndSave() {
        let id = recorder.activeRecordingID
            ?? app.recordings.first(where: { $0.status == "recording" })?.id
        if let out = recorder.stop() {
            if let id {
                app.finishRecording(recID: id, url: out.url, duration: out.duration)
                app.selectedID = id
                if let rec = app.selected() {
                    app.loadDetail(rec)
                }
            }
            recorder.activeRecordingID = nil
        }
    }
}
