import Foundation
import AppKit
import AVFoundation

@MainActor
final class AppState: ObservableObject {
    @Published var recordings: [Recording] = []
    @Published var selectedID: String?
    @Published var transcript: Transcript?
    @Published var analysis: Analysis?
    @Published var chat: [ChatItem] = []
    @Published var loadError: String?
    @Published var storeRoot: String
    @Published var toast: String?

    let recorder = RecorderEngine()
    let player = PlayerEngine()
    let processing = ProcessingService()
    let providers = ProviderStore.shared
    let systemAudio = SystemAudioRecorder()

    nonisolated static func defaultRoot() -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("RecAnalytiX", isDirectory: true)
        return base?.path ?? ("~/Library/Application Support/RecAnalytiX" as String)
    }

    init(root: String? = nil) {
        storeRoot = root ?? Self.defaultRoot()
        openStore()
        refresh()
    }

    func openStore() {
        do {
            _ = try Core.call("store.open", ["root": storeRoot])
            loadError = nil
        } catch {
            loadError = "Could not open store: \(error.localizedDescription)"
        }
    }

    func refresh() {
        do {
            let list = try Core.call("store.list") as? [[String: Any]] ?? []
            recordings = list.compactMap { item in
                guard let data = try? JSONSerialization.data(withJSONObject: item) else { return nil }
                return try? JSONDecoder().decode(Recording.self, from: data)
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    func selected() -> Recording? {
        recordings.first { $0.id == selectedID }
    }

    func audioURL(_ rec: Recording) -> URL? {
        guard rec.audioFile != nil else { return nil }
        return URL(fileURLWithPath: storeRoot)
            .appendingPathComponent("recordings")
            .appendingPathComponent(rec.id)
            .appendingPathComponent("audio.m4a")
    }

    func createRecording(title: String) -> Recording? {
        do {
            let any = try Core.call("store.create", [
                "title": title.isEmpty ? "Untitled recording" : title,
                "recorded_at": ISO8601DateFormatter().string(from: Date()),
            ])
            guard let data = try? JSONSerialization.data(withJSONObject: any),
                  let rec = try? JSONDecoder().decode(Recording.self, from: data) else {
                throw CoreError.failed("bad create response")
            }
            refresh()
            selectedID = rec.id
            return rec
        } catch {
            loadError = error.localizedDescription
            return nil
        }
    }

    func update(_ id: String, patch: [String: Any]) {
        do {
            _ = try Core.call("store.update", ["id": id, "patch": patch])
            refresh()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func delete(_ id: String) {
        do {
            _ = try Core.call("store.delete", ["id": id])
            if selectedID == id {
                selectedID = nil
                transcript = nil
                analysis = nil
                chat = []
            }
            refresh()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func loadDetail(_ rec: Recording) {
        selectedID = rec.id
        do {
            let tAny = try Core.call("store.load_transcript", ["id": rec.id])
            transcript = (tAny is NSNull) ? nil : Transcript.from(tAny)
            let aAny = try Core.call("store.load_analysis", ["id": rec.id])
            analysis = (aAny is NSNull) ? nil : Analysis.from(aAny)
            let cAny = try Core.call("store.load_chat", ["id": rec.id])
            chat = ChatItem.from(cAny)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    func saveNotes(_ rec: Recording, about: String, instructions: String, participants: [String], title: String) {
        update(rec.id, patch: [
            "about": about,
            "instructions": instructions,
            "participants": participants,
            "title": title,
        ])
    }

    func attachAudio(recID: String, src: URL, duration: Double) {
        do {
            _ = try Core.call("store.attach_audio", [
                "id": recID,
                "src": src.path,
                "duration_secs": duration,
            ])
            refresh()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func beginRecording(title: String) -> Recording? {
        guard let rec = createRecording(title: title) else { return nil }
        update(rec.id, patch: ["status": "recording"])
        return rec
    }

    func finishRecording(recID: String, url: URL, duration: Double) {
        systemAudio.stop()
        attachAudio(recID: recID, src: url, duration: duration)
        update(recID, patch: ["status": "ready", "consent_notified": true])
        loadDetail(selected() ?? dummyForLoad(recID: recID))
    }

    private func dummyForLoad(recID: String) -> Recording {
        recordings.first { $0.id == recID } ?? Recording(
            id: recID, title: "Recording", createdAt: "", recordedAt: "", durationSecs: 0,
            participants: [], about: "", instructions: "", status: "ready",
            audioFile: nil, audioSize: 0, hasTranscript: false, hasAnalysis: false,
            chatCount: 0, consentNotified: true, micOnly: true
        )
    }

    func processSelected() async {
        guard let rec = selected() else { return }
        let stt = providers.speech()
        let chatProv = providers.chat()
        do {
            try await processing.runAll(
                recording: rec,
                audioPath: audioURL(rec)?.path,
                stt: stt,
                chat: chatProv ?? stt ?? mockProfile(),
                keyStt: stt.flatMap { providers.apiKey($0.id) },
                keyChat: (chatProv ?? stt).flatMap { providers.apiKey($0.id) }
            )
            loadDetail(rec)
            toast = "Processing finished"
        } catch {
            toast = "Processing failed: \(error.localizedDescription)"
        }
    }

    func mockProfile() -> ProviderProfile {
        ProviderProfile(
            id: "mock", name: "Mock", kind: "mock",
            baseURL: "http://127.0.0.1:0", sttModel: "mock-transcribe",
            chatModel: "mock-chat"
        )
    }

    func ask(question: String) async {
        guard let rec = selected(), !question.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let chatProv = providers.chat() ?? mockProfile()
        let item = ChatItem(id: UUID().uuidString, role: "user", text: question, createdAt: ISO8601DateFormatter().string(from: Date()), citations: [], model: "")
        chat.append(item)
        do {
            let reply = try await processing.ask(
                recordingID: rec.id,
                question: question,
                history: chat,
                chat: chatProv,
                key: providers.apiKey(chatProv.id)
            )
            chat.append(reply)
            _ = try Core.call("store.append_chat", [
                "id": rec.id,
                "messages": [[
                    "id": item.id, "role": "user", "text": item.text,
                    "created_at": item.createdAt, "citations": [], "model": "",
                ] as [String: Any]],
            ])
        } catch {
            toast = "Q&A failed: \(error.localizedDescription)"
        }
    }

    func exportMarkdown() -> String {
        guard let rec = selected() else { return "" }
        return (try? Core.call("export.markdown", ["id": rec.id]) as? [String: Any])?["markdown"] as? String ?? ""
    }

    func exportPack(target: String) -> String {
        guard let rec = selected() else { return "" }
        return (try? Core.call("export.ai_pack", ["id": rec.id, "target": target]) as? [String: Any])?["text"] as? String ?? ""
    }

    func stats() -> String {
        guard let s = try? Core.call("store.stats") as? [String: Any] else { return "" }
        return "count \(s["count"] ?? 0) with_transcript \(s["with_transcript"] ?? 0)"
    }
}

enum SyntheticAudio {
    /// Writes a short AAC/m4a sine so QA never touches the real microphone.
    static func writeSineM4A(seconds: Double = 2, sampleRate: Double = 44100) -> URL? {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("recanalyx-sine-\(UUID().uuidString).m4a")
        // AVAudioRecorder cannot synthesize; write WAV then afconvert.
        let wav = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("recanalyx-sine-\(UUID().uuidString).wav")
        guard writeWAV(to: wav, seconds: seconds, sampleRate: sampleRate) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        proc.arguments = ["-f", "m4af", "-d", "aac", "-b", "96000", wav.path, url.path]
        let pipe = Pipe()
        proc.standardError = pipe
        proc.standardOutput = pipe
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return nil
        }
        try? FileManager.default.removeItem(at: wav)
        guard proc.terminationStatus == 0, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private static func writeWAV(to url: URL, seconds: Double, sampleRate: Double) -> Bool {
        let n = Int(seconds * sampleRate)
        var samples = [Int16](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sampleRate
            let v = sin(2 * .pi * 440 * t) * 0.4 + sin(2 * .pi * 880 * t) * 0.2
            samples[i] = Int16(v * 32767)
        }
        var data = Data()
        func le32(_ x: UInt32) {
            var v = x.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        func le16(_ x: UInt16) {
            var v = x.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        data.append("RIFF".data(using: .ascii)!)
        le32(UInt32(36 + n * 2))
        data.append("WAVEfmt ".data(using: .ascii)!)
        le32(16)
        le16(1)
        le16(1)
        le32(UInt32(sampleRate))
        le32(UInt32(sampleRate * 2))
        le16(2)
        le16(16)
        data.append("data".data(using: .ascii)!)
        le32(UInt32(n * 2))
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        do {
            try data.write(to: url)
            return true
        } catch {
            return false
        }
    }
}
