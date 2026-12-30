import SwiftUI
import AppKit
import AVFoundation

struct RecordingDetailView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerEngine
    @EnvironmentObject var processing: ProcessingService
    @EnvironmentObject var providers: ProviderStore
    @State private var tab = "notes"
    @State private var about = ""
    @State private var instructions = ""
    @State private var title = ""
    @State private var participants: [String] = []
    @State private var newPerson = ""
    @State private var question = ""
    @State private var showDestination = false
    @State private var loadedForID: String?

    private var rec: Recording? { app.selected() }

    var body: some View {
        Group {
            if let rec {
                VStack(spacing: 0) {
                    header(rec)
                    Divider()
                    tabs
                    Divider()
                    content(rec)
                }
            } else {
                Text("Select a recording").foregroundStyle(.secondary)
            }
        }
        .onAppear { hydrate() }
        .onChange(of: app.selectedID) { _ in hydrate() }
        .onChange(of: app.recordings) { _ in
            // keep local editors in sync if list refreshes after process
            if loadedForID == app.selectedID { return }
            hydrate()
        }
    }

    private func hydrate() {
        guard let rec else { return }
        if loadedForID == rec.id { return }
        loadedForID = rec.id
        title = rec.title
        about = rec.about
        instructions = rec.instructions
        participants = rec.participants
        app.loadDetail(rec)
    }

    private func header(_ rec: Recording) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading) {
                TextField("Title", text: $title, onCommit: saveMeta)
                    .font(.title2).bold()
                    .textFieldStyle(.plain)
                Text("\(rec.statusDisplay) · \(Clock.format(rec.durationSecs)) · \(rec.recordedAt.prefix(16).replacingOccurrences(of: "T", with: " "))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let url = app.audioURL(rec) {
                Button {
                    player.toggle(url: url)
                } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title)
                }
                .buttonStyle(.plain)
                if player.isPlaying {
                    Text(Clock.format(player.currentTime) + " / " + Clock.format(player.duration))
                        .font(.caption.monospacedDigit())
                }
            }
            ProgressView()
                .frame(width: 20)
                .opacity(processing.busy ? 1 : 0)
            Menu {
                Button("Process now") { Task { await app.processSelected() } }
                Button("Show destination disclosure") { showDestination = true }
            } label: {
                Label("Process", systemImage: "sparkles")
            }
            .disabled(processing.busy || rec.audioFile == nil && !rec.hasTranscript)
        }
        .padding()
    }

    private var tabs: some View {
        Picker("Tab", selection: $tab) {
            Text("Notes").tag("notes")
            Text("Transcript").tag("transcript")
            Text("Outline").tag("outline")
            Text("Decisions").tag("decisions")
            Text("Actions").tag("actions")
            Text("Analysis").tag("analysis")
            Text("Chat").tag("chat")
            Text("Export").tag("export")
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func content(_ rec: Recording) -> some View {
        switch tab {
        case "notes": notes(rec)
        case "transcript": transcriptView
        case "outline": outlineView
        case "decisions": decisionsView
        case "actions": actionsView
        case "analysis": analysisView
        case "chat": chatView
        case "export": exportView(rec)
        default: Text("?")
        }
    }

    private func notes(_ rec: Recording) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("About (English brief)").font(.headline)
                TextEditor(text: $about)
                    .frame(minHeight: 90)
                    .scrollContentBackground(.hidden)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                Text("Instructions for AI (English)").font(.headline)
                TextEditor(text: $instructions)
                    .frame(minHeight: 90)
                    .scrollContentBackground(.hidden)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                Text("Participants (used in prompts; the model may not invent others)").font(.headline)
                FlowChips(items: participants, onRemove: { p in
                    participants.removeAll { $0 == p }
                    saveMeta()
                })
                HStack {
                    TextField("Add name", text: $newPerson)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            let name = newPerson.trimmingCharacters(in: .whitespaces)
                            guard !name.isEmpty else { return }
                            participants.append(name)
                            newPerson = ""
                            saveMeta()
                        }
                    Button("Add") {
                        let name = newPerson.trimmingCharacters(in: .whitespaces)
                        guard !name.isEmpty else { return }
                        participants.append(name)
                        newPerson = ""
                        saveMeta()
                    }
                }
                HStack {
                    Button("Save notes") { saveMeta() }
                    Button("Reveal audio in Finder") {
                        if let url = app.audioURL(rec) {
                            ShareService.reveal(url)
                        }
                    }
                    Button("Delete recording", role: .destructive) {
                        app.delete(rec.id)
                        app.selectedID = nil
                    }
                }
                Text("Edits save on Save notes. Instructions are sent to the chat provider with every analysis and question.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }

    private func saveMeta() {
        guard let rec else { return }
        app.saveNotes(rec, about: about, instructions: instructions, participants: participants, title: title)
    }

    private var transcriptView: some View {
        ScrollView {
            if let t = app.transcript {
                if !t.timestampsAvailable {
                    Text("Provider did not return timestamps. None are invented.").font(.caption).foregroundStyle(.orange)
                }
                Text("source: \(t.source) · \(t.segments.count) segments · language \(t.language ?? "?")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(t.segments.enumerated()), id: \.offset) { i, seg in
                    HStack(alignment: .top) {
                        Text(t.timestampsAvailable ? Clock.format(seg.start) : "--:--")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .leading)
                        VStack(alignment: .leading) {
                            if let sp = seg.speaker {
                                Text(sp).font(.caption).bold()
                            }
                            Text(seg.text)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    .id(i)
                }
            } else {
                Text("No transcript yet. Press Process.").foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private var outlineView: some View {
        ScrollView {
            if let a = app.analysis {
                ForEach(Array(a.outline.enumerated()), id: \.offset) { _, n in
                    VStack(alignment: .leading) {
                        HStack {
                            if let t = n.time {
                                Text(Clock.format(t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Text(n.title).bold()
                        }
                        if !n.summary.isEmpty {
                            Text(n.summary).font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(Array(n.children.enumerated()), id: \.offset) { _, c in
                            Text("- \(c.title)").padding(.leading)
                        }
                    }
                    .padding(.bottom, 8)
                }
                if a.outline.isEmpty { Text("Empty outline").foregroundStyle(.secondary) }
            } else {
                Text("No analysis yet.").foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private var decisionsView: some View {
        ScrollView {
            if let a = app.analysis {
                ForEach(Array(a.decisions.enumerated()), id: \.offset) { _, d in
                    VStack(alignment: .leading) {
                        Text(d.text)
                        HStack {
                            ForEach(Array(d.citations.enumerated()), id: \.offset) { _, c in
                                CitationChip(c)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
                if a.decisions.isEmpty { Text("No decisions captured.").foregroundStyle(.secondary) }
            } else {
                Text("No analysis yet.").foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private var actionsView: some View {
        ScrollView {
            if let a = app.analysis {
                ForEach(Array(a.actions.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading) {
                        Text(item.text)
                        Text("owner: \(item.owner)  due: \(item.due.isEmpty ? "—" : item.due)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            ForEach(Array(item.citations.enumerated()), id: \.offset) { _, c in
                                CitationChip(c)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
                if a.actions.isEmpty { Text("No action items captured.").foregroundStyle(.secondary) }
            } else {
                Text("No analysis yet.").foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private var analysisView: some View {
        ScrollView {
            if let a = app.analysis {
                Text(a.analysis.isEmpty ? "(empty)" : a.analysis)
                if !a.warnings.isEmpty {
                    Divider()
                    Text("Pipeline warnings").font(.headline)
                    ForEach(a.warnings, id: \.self) { w in
                        Text("- \(w)").font(.caption).foregroundStyle(.orange)
                    }
                }
                Text("model: \(a.model) at \(a.generatedAt)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("No analysis yet.").foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private var chatView: some View {
        VStack(spacing: 0) {
            ScrollView {
                ForEach(app.chat) { m in
                    HStack {
                        if m.role == "user" { Spacer() }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(m.text)
                                .padding(10)
                                .background(
                                    m.role == "user" ? Color.accentColor.opacity(0.2) : Color(nsColor: .controlBackgroundColor),
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                            if !m.citations.isEmpty {
                                HStack {
                                    ForEach(Array(m.citations.enumerated()), id: \.offset) { _, c in
                                        CitationChip(c)
                                    }
                                }
                            }
                        }
                        if m.role != "user" { Spacer() }
                    }
                    .padding(.vertical, 4)
                }
            }
            HStack {
                TextField("Ask about this recording…", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await send() } }
                Button("Ask") { Task { await send() } }
                    .disabled(question.isEmpty || processing.busy)
            }
            .padding()
        }
    }

    private func send() async {
        let q = question
        question = ""
        await app.ask(question: q)
    }

    private func exportView(_ rec: Recording) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Share / Export").font(.headline)
                Text("RecAnalytiX does not upload to ZCode, Gemini, or ChatGPT by itself. Use Share, copy the pack, or Reveal the files.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Share recording…") {
                        if let url = app.audioURL(rec) {
                            ShareService.showShareSheet(for: [url])
                        } else {
                            app.toast = "No audio file yet"
                        }
                    }
                    Button("Write export bundle to Downloads") {
                        let md = app.exportMarkdown()
                        let pack = app.exportPack(target: "zcode")
                        if let dir = ShareService.writeBundle(recording: rec, markdown: md, aiPack: pack, target: "zcode") {
                            ShareService.reveal(dir)
                        }
                    }
                }
                Divider()
                Text("Instruction pack for ZCode / Gemini / GPT").font(.headline)
                HStack {
                    Button("ZCode pack") { copyPack("zcode") }
                    Button("Gemini pack") { copyPack("gemini") }
                    Button("GPT pack") { copyPack("gpt") }
                    Button("Copy markdown") {
                        ShareService.copyToPasteboard(app.exportMarkdown())
                        app.toast = "Markdown copied"
                    }
                }
                Text("The pack includes title, about, instructions, transcript, and analysis. You paste it into the target chat.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }

    private func copyPack(_ target: String) {
        let text = app.exportPack(target: target)
        ShareService.copyToPasteboard(text)
        app.toast = "\(target) pack copied (\(text.count) chars)"
    }
}

struct CitationChip: View {
    let c: Citation

    init(_ c: Citation) {
        self.c = c
    }

    var body: some View {
        let label = c.verified ? "[\(c.label)]" : "[unverified]"
        Text(label)
            .font(.caption)
            .foregroundStyle(c.verified ? Color.secondary : Color.orange)
    }
}

struct FlowChips: View {
    var items: [String]
    var onRemove: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 8) {
            ForEach(items, id: \.self) { p in
                HStack {
                    Text(p).lineLimit(1)
                    Button {
                        onRemove(p)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
            }
        }
    }
}
