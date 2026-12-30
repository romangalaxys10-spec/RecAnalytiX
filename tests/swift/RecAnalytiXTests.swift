import XCTest
@testable import RecAnalytiX

final class RecAnalytiXTests: XCTestCase {
    func testWizardNavigation() {
        for mic in [false, true] {
            for busy in [false, true] {
                for fetching in [false, true] {
                    XCTAssertEqual(WizardNavigation.canContinue(step: 0, microphoneAllowed: mic, busy: busy, fetching: fetching), mic && !busy && !fetching)
                    XCTAssertEqual(WizardNavigation.canContinue(step: 1, microphoneAllowed: mic, busy: busy, fetching: fetching), !busy && !fetching)
                }
            }
        }
    }

    func testCoreVersion() throws {
        let v = try Core.version()
        XCTAssertEqual(v["brand"] as? String, "RecAnalytiX")
        XCTAssertEqual(v["version"] as? String, "1.0.0")
    }

    func testStoreLifecycle() throws {
        let root = NSTemporaryDirectory() + "recanalyx-xctest-\(UUID().uuidString)"
        _ = try Core.call("store.open", ["root": root])
        let rec = try Core.call("store.create", ["title": "XCTest", "recorded_at": "2026-01-01T00:00:00.000Z"]) as! [String: Any]
        let id = rec["id"] as! String
        _ = try Core.call("store.update", [
            "id": id,
            "patch": ["about": "a", "instructions": "i", "participants": ["Alice"]],
        ])
        let got = try Core.call("store.get", ["id": id]) as! [String: Any]
        XCTAssertEqual(got["about"] as? String, "a")
        XCTAssertEqual((got["participants"] as? [String])?.count, 1)
        _ = try Core.call("store.delete", ["id": id])
        try? FileManager.default.removeItem(atPath: root)
    }

    func testMockPipeline() throws {
        let root = NSTemporaryDirectory() + "recanalyx-xctest-\(UUID().uuidString)"
        _ = try Core.call("store.open", ["root": root])
        let rec = try Core.call("store.create", ["title": "Mock", "recorded_at": "2026-01-01T00:00:00.000Z"]) as! [String: Any]
        let id = rec["id"] as! String
        let provider: [String: Any] = [
            "id": "mock", "name": "Mock", "kind": "mock",
            "base_url": "http://127.0.0.1:0",
            "stt_model": "mock-transcribe", "chat_model": "mock-chat",
        ]
        let bp = try Core.call("pipeline.build_transcribe_request", [
            "provider": provider, "audio_path": "/tmp/x.m4a", "language": "en",
        ]) as! [String: Any]
        XCTAssertEqual(bp["kind"] as? String, "multipart")
        let mock = try MockProvider.respond(
            blueprint: bp,
            provider: ProviderProfile(id: "mock", name: "M", kind: "mock", baseURL: "x", sttModel: "m", chatModel: "c")
        )
        let t = try Core.call("pipeline.parse_transcribe", ["kind": "multipart", "body": mock.json]) as! [String: Any]
        XCTAssertEqual(t["timestamps_available"] as? Bool, true)
        _ = try Core.call("store.save_transcript", ["id": id, "transcript": t])
        let loaded = try Core.call("store.load_transcript", ["id": id]) as! [String: Any]
        XCTAssertEqual((loaded["segments"] as? [Any])?.count, 4)
        try FileManager.default.removeItem(atPath: root)
    }

    func testCitationClock() {
        XCTAssertEqual(Clock.format(75), "01:15")
        XCTAssertEqual(Clock.format(nil), "--:--")
    }

    func testProviderPresets() throws {
        let presets = try Core.call("providers.presets") as! [[String: Any]]
        XCTAssertTrue(presets.contains { $0["id"] as? String == "openai" })
        XCTAssertTrue(presets.contains { $0["id"] as? String == "mock" })
        XCTAssertTrue(presets.contains { $0["id"] as? String == "gemini" })
    }
}
