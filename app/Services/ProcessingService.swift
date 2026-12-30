import Foundation

/// Explicit processing only. No automatic uploads. Discloses destination.
@MainActor
final class ProcessingService: ObservableObject {
    @Published var busy = false
    @Published var stage = ""
    @Published var progress: Double = 0
    @Published var lastError: String?
    @Published var destinationDisclosure: String = ""

    struct Destination {
        let sttHost: String
        let sttModel: String
        let chatHost: String
        let chatModel: String
    }

    static func destinationSummary(stt: ProviderProfile?, chat: ProviderProfile?) -> String {
        guard let stt, let chat else { return "Select a speech provider and a chat provider in Settings first." }
        func host(_ p: ProviderProfile) -> String {
            URL(string: p.baseURL)?.host ?? p.baseURL
        }
        let audioGoes = stt.sttSupported ? "Audio file to \(stt.name) (\(stt.sttModel)) at \(host(stt))" : "No speech-to-text (no audio upload)"
        let textGoes = "Transcript text to \(chat.name) (\(chat.chatModel)) at \(host(chat))"
        return audioGoes + ". " + textGoes + ". RecAnalytiX does not upload unless you press Process."
    }

    func transcribe(recordingID: String, audioPath: String, stt: ProviderProfile, key: String?) async throws -> Transcript {
        let bp = try Core.call("pipeline.build_transcribe_request", [
            "provider": stt.coreDict,
            "audio_path": audioPath,
            "language": "en",
        ]) as! [String: Any]
        let kind = bp["kind"] as? String ?? "multipart"
        let res = try await HTTPClient.perform(blueprint: bp, provider: stt, key: key)
        let parsed = try Core.call("pipeline.parse_transcribe", [
            "kind": kind,
            "body": res.json,
        ])
        let t = Transcript.from(parsed) ?? Transcript(language: nil, source: stt.name, generatedAt: "", timestampsAvailable: false, segments: [])
        _ = try Core.call("store.save_transcript", ["id": recordingID, "transcript": transcriptJSON(t)])
        return t
    }

    func analyze(recordingID: String, chat: ProviderProfile, key: String?) async throws -> Analysis {
        let built = try Core.call("pipeline.build_analysis", [
            "id": recordingID,
            "provider": chat.coreDict,
            "chunk_chars": 8000,
        ]) as! [String: Any]
        let bp = built["blueprint"] as! [String: Any]
        let res = try await HTTPClient.perform(blueprint: bp, provider: chat, key: key)
        let extracted = try extractText(kind: bp["kind"] as? String ?? "openai_chat", body: res.json, provider: chat)
        let analysisAny = try Core.call("pipeline.parse_analysis", [
            "id": recordingID,
            "model": chat.chatModel,
            "text": extracted,
        ])
        return Analysis.from(analysisAny) ?? emptyAnalysis()
    }

    private func extractText(kind: String, body: [String: Any], provider: ProviderProfile) throws -> String {
        // Reuse Rust extract by wrapping as a chat parse on a throwaway? Better: call pipeline.parse_chat
        // We already have extract in Rust but it is not exposed standalone except via parse_chat.
        // parse_analysis takes text. So extract here for the four kinds.
        switch provider.kind {
        case "openai", "mock":
            let choices = body["choices"] as? [[String: Any]] ?? []
            let msg = choices.first?["message"] as? [String: Any]
            return msg?["content"] as? String ?? ""
        case "gemini":
            let cands = body["candidates"] as? [[String: Any]] ?? []
            let parts = (cands.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            return parts.compactMap { $0["text"] as? String }.joined()
        case "anthropic":
            let content = body["content"] as? [[String: Any]] ?? []
            return content.filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }
                .joined()
        case "ollama":
            let msg = body["message"] as? [String: Any]
            return msg?["content"] as? String ?? ""
        default:
            let choices = body["choices"] as? [[String: Any]] ?? []
            let msg = choices.first?["message"] as? [String: Any]
            return msg?["content"] as? String ?? ""
        }
    }

    private func transcriptJSON(_ t: Transcript) -> [String: Any] {
        [
            "language": t.language ?? NSNull(),
            "source": t.source,
            "generated_at": t.generatedAt,
            "timestamps_available": t.timestampsAvailable,
            "segments": t.segments.map { s in
                [
                    "start": s.start ?? NSNull(),
                    "end": s.end ?? NSNull(),
                    "text": s.text,
                    "speaker": s.speaker ?? NSNull(),
                ] as [String: Any]
            },
        ]
    }

    func ask(recordingID: String, question: String, history: [ChatItem], chat: ProviderProfile, key: String?) async throws -> ChatItem {
        let hist = history.map { m in
            [
                "id": m.id,
                "role": m.role,
                "text": m.text,
                "created_at": m.createdAt,
                "citations": [] as [[String: Any]],
                "model": m.model,
            ] as [String: Any]
        }
        let bp = try Core.call("pipeline.build_chat", [
            "id": recordingID,
            "question": question,
            "history": hist,
            "provider": chat.coreDict,
        ]) as! [String: Any]
        let res = try await HTTPClient.perform(blueprint: bp, provider: chat, key: key)
        let kind = bp["kind"] as? String ?? "openai_chat"
        let msgAny = try Core.call("pipeline.parse_chat", [
            "id": recordingID,
            "kind": chat.kind == "mock" ? "mock" : chat.kind,
            "model": chat.chatModel,
            "body": res.json,
        ])
        guard let d = msgAny as? [String: Any] else { throw CoreError.failed("bad chat reply") }
        return ChatItem(
            id: d["id"] as? String ?? UUID().uuidString,
            role: d["role"] as? String ?? "assistant",
            text: d["text"] as? String ?? "",
            createdAt: d["created_at"] as? String ?? "",
            citations: (d["citations"] as? [[String: Any]] ?? []).map { c in
                Citation(
                    start: c["start"] as? Double,
                    end: c["end"] as? Double,
                    label: c["label"] as? String ?? "",
                    verified: c["verified"] as? Bool ?? false
                )
            },
            model: d["model"] as? String ?? ""
        )
    }

    private func emptyAnalysis() -> Analysis {
        Analysis(outline: [], decisions: [], actions: [], analysis: "", participantsInferred: [], topics: [], generatedAt: "", source: "", model: "", warnings: [])
    }

    /// Full explicit run: transcribe (if needed) then analysis.
    func runAll(recording: Recording, audioPath: String?, stt: ProviderProfile?, chat: ProviderProfile, keyStt: String?, keyChat: String?) async throws {
        busy = true
        lastError = nil
        defer { busy = false }
        do {
            destinationDisclosure = Self.destinationSummary(stt: stt, chat: chat)
            var transcriptLoaded = try Core.call("store.load_transcript", ["id": recording.id])
            if transcriptLoaded is NSNull {
                guard let stt, let audioPath, FileManager.default.fileExists(atPath: audioPath) else {
                    throw CoreError.failed("No transcript and no audio to transcribe.")
                }
                stage = "Transcribing with \(stt.name) / \(stt.sttModel)"
                progress = 0.15
                _ = try await transcribe(recordingID: recording.id, audioPath: audioPath, stt: stt, key: keyStt)
                transcriptLoaded = try Core.call("store.load_transcript", ["id": recording.id])
            }
            stage = "Analyzing with \(chat.name) / \(chat.chatModel)"
            progress = 0.55
            _ = try await analyze(recordingID: recording.id, chat: chat, key: keyChat)
            stage = "Done"
            progress = 1
        } catch {
            lastError = error.localizedDescription
            stage = "Failed"
            throw error
        }
    }
}
