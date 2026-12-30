import Foundation
import AVFoundation

/// CLI self-test. No real mic, no live provider. Synthetic audio + mock adapters.
enum SelfTest {
    static func run(rootOverride: String?) -> Int {
        let root = rootOverride ?? (NSTemporaryDirectory() as String)
            .appending("recanalyx-selftest-\(UUID().uuidString)")
        var checks: [(String, Bool, String)] = []
        func add(_ name: String, _ ok: Bool, _ detail: String = "") {
            checks.append((name, ok, detail))
            print("\(ok ? "PASS" : "FAIL") \(name) \(detail)")
        }

        // 1. core version
        do {
            let v = try Core.version()
            add("core.version", (v["brand"] as? String) == "RecAnalytiX" && (v["version"] as? String) == "1.0.0", "\(v)")
        } catch {
            add("core.version", false, "\(error)")
        }

        // 2. store lifecycle
        do {
            _ = try Core.call("store.open", ["root": root])
            let recAny = try Core.call("store.create", [
                "title": "Selftest meeting",
                "recorded_at": "2026-01-01T00:00:00.000Z",
            ])
            let rec = recAny as! [String: Any]
            let id = rec["id"] as! String
            add("store.create", !id.isEmpty, id)

            _ = try Core.call("store.update", [
                "id": id,
                "patch": [
                    "about": "about text",
                    "instructions": "cite timestamps",
                    "participants": ["Alice", "Bob"],
                ],
            ])
            let got = try Core.call("store.get", ["id": id]) as! [String: Any]
            add("store.update_notes", got["about"] as? String == "about text", "")
            add("store.instructions", got["instructions"] as? String == "cite timestamps", "")
            add("store.participants", (got["participants"] as? [String])?.count == 2, "")

            // 3. synthetic audio
            guard let audio = SyntheticAudio.writeSineM4A(seconds: 1.5) else {
                add("audio.synthetic", false, "afconvert failed")
                return report(checks)
            }
            add("audio.synthetic", FileManager.default.fileExists(atPath: audio.path), audio.path)
            _ = try Core.call("store.attach_audio", [
                "id": id, "src": audio.path, "duration_secs": 1.5,
            ])
            let withAudio = try Core.call("store.get", ["id": id]) as! [String: Any]
            add("store.attach_audio", withAudio["audio_file"] as? String == "audio.m4a", "")

            // 4. mock transcribe
            let provider: [String: Any] = [
                "id": "mock", "name": "Mock", "kind": "mock",
                "base_url": "http://127.0.0.1:0",
                "stt_model": "mock-transcribe", "chat_model": "mock-chat",
            ]
            let tbp = try Core.call("pipeline.build_transcribe_request", [
                "provider": provider, "audio_path": audio.path, "language": "en",
            ]) as! [String: Any]
            add("pipeline.transcribe_blueprint", tbp["kind"] as? String == "multipart", "\(tbp["kind"] ?? "")")
            let mockRes = try MockProvider.respond(blueprint: tbp, provider: ProviderProfile(
                id: "mock", name: "Mock", kind: "mock", baseURL: "x", sttModel: "m", chatModel: "c"
            ))
            let tParsed = try Core.call("pipeline.parse_transcribe", [
                "kind": "multipart", "body": mockRes.json,
            ]) as! [String: Any]
            let segs = tParsed["segments"] as? [[String: Any]] ?? []
            add("pipeline.transcribe_segments", !segs.isEmpty && tParsed["timestamps_available"] as? Bool == true, "segs=\(segs.count)")

            _ = try Core.call("store.save_transcript", ["id": id, "transcript": tParsed])

            // 5. analysis via mock chat
            let abp = try Core.call("pipeline.build_analysis", [
                "id": id, "provider": provider, "chunk_chars": 8000,
            ]) as! [String: Any]
            add("pipeline.analysis_blueprint", abp["blueprint"] != nil, "")
            let aRes = try MockProvider.respond(blueprint: abp["blueprint"] as! [String: Any], provider: ProviderProfile(
                id: "mock", name: "Mock", kind: "mock", baseURL: "x", sttModel: "m", chatModel: "c"
            ))
            let extracted = SelfTest.extract(body: aRes.json)
            add("pipeline.analysis_text", !extracted.isEmpty, extracted.prefix(60).description)
            let analysis = try Core.call("pipeline.parse_analysis", [
                "id": id, "model": "mock-chat", "text": extracted,
            ]) as! [String: Any]
            add("analysis.decisions", !(analysis["decisions"] as? [[String: Any]] ?? []).isEmpty, "")
            add("analysis.actions_owner_alice", ((analysis["actions"] as? [[String: Any]])?.first?["owner"] as? String) == "Alice", "")
            add("analysis.no_invented", !(analysis["participants_inferred"] as? [String] ?? []).contains("Zaphod"), "")

            // 6. chat with citation
            let cbp = try Core.call("pipeline.build_chat", [
                "id": id, "question": "What was decided?", "history": [], "provider": provider,
            ]) as! [String: Any]
            let cRes = try MockProvider.respond(blueprint: cbp, provider: ProviderProfile(
                id: "mock", name: "Mock", kind: "mock", baseURL: "x", sttModel: "m", chatModel: "c"
            ))
            let msg = try Core.call("pipeline.parse_chat", [
                "id": id, "kind": "mock", "model": "mock-chat", "body": cRes.json,
            ]) as! [String: Any]
            add("chat.reply", !(msg["text"] as? String ?? "").isEmpty, "")
            let cites = msg["citations"] as? [[String: Any]] ?? []
            add("chat.verified_citation", cites.contains { $0["verified"] as? Bool == true }, "\(cites)")

            // 7. export
            let md = try Core.call("export.markdown", ["id": id]) as! [String: Any]
            let markdown = md["markdown"] as? String ?? ""
            add("export.markdown", markdown.contains("RecAnalytiX export") && markdown.contains("Selftest meeting"), "")
            add("export.mic_only", markdown.contains("Mic-only"), "")
            let pack = try Core.call("export.ai_pack", ["id": id, "target": "zcode"]) as! [String: Any]
            add("export.no_upload_claim", (pack["text"] as? String ?? "").contains("does not upload files by itself"), "")

            // 8. persistence
            _ = try Core.call("store.open", ["root": root]) // reopen + recover
            let list = try Core.call("store.list") as! [[String: Any]]
            add("persist.reopen", list.contains { $0["id"] as? String == id }, "n=\(list.count)")

            // 9. keychain (may fail in headless; disclose)
            do {
                try KeychainStore.set("selftest", "secret-value")
                let got = KeychainStore.get("selftest")
                add("keychain.roundtrip", got == "secret-value", "len=\(got?.count ?? 0)")
                KeychainStore.delete("selftest")
            } catch {
                add("keychain.roundtrip", false, "keychain unavailable: \(error)")
            }

            // 10. crash recovery marker
            _ = try Core.call("store.update", [
                "id": id,
                "patch": ["status": "recording"],
            ])
            _ = try Core.call("store.open", ["root": root])
            let after = try Core.call("store.get", ["id": id]) as! [String: Any]
            // audio exists so it should recover to ready
            add("crash.recover_with_audio", after["status"] as? String == "ready", after["status"] as? String ?? "")

            _ = try Core.call("store.delete", ["id": id])
            let empty = try Core.call("store.list") as? [[String: Any]] ?? []
            add("store.delete", !empty.contains { $0["id"] as? String == id }, "")

            try? FileManager.default.removeItem(atPath: root)
        } catch {
            add("selftest.exception", false, "\(error)")
        }

        return report(checks)
    }

    static func extract(body: [String: Any]) -> String {
        if let choices = body["choices"] as? [[String: Any]],
           let msg = choices.first?["message"] as? [String: Any] {
            return msg["content"] as? String ?? ""
        }
        if let cands = body["candidates"] as? [[String: Any]] {
            let parts = (cands.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            return parts.compactMap { $0["text"] as? String }.joined()
        }
        return ""
    }

    private static func report(_ checks: [(String, Bool, String)]) -> Int {
        let failed = checks.filter { !$0.1 }.count
        print("SUMMARY pass=\(checks.count - failed) fail=\(failed) total=\(checks.count)")
        return failed
    }
}
