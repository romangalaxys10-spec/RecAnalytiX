import Foundation
import CryptoKit

/// Executes provider blueprints from the Rust core. Injects Keychain keys at
/// the last moment. Mock providers never touch the network.
enum HTTPClient {
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 600
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    struct Result {
        let status: Int
        let json: [String: Any]
        let data: Data
    }

    static func perform(blueprint: [String: Any], provider: ProviderProfile, key: String?) async throws -> Result {
        let kind = blueprint["kind"] as? String ?? ""
        // Mock adapter: no network, deterministic shapes the Rust parsers accept.
        if provider.kind == "mock" || kind == "mock" {
            return try MockProvider.respond(blueprint: blueprint, provider: provider)
        }

        guard let urlText = blueprint["url"] as? String, var comps = URLComponents(string: urlText) else {
            throw CoreError.failed("bad url in blueprint")
        }
        let method = blueprint["method"] as? String ?? "GET"
        let keyLocation = blueprint["key_location"] as? String ?? "bearer"

        var request = URLRequest(url: comps.url!)
        request.httpMethod = method
        request.timeoutInterval = 180

        if let extra = blueprint["headers"] as? [String: Any] {
            for (k, v) in extra {
                request.setValue(v as? String, forHTTPHeaderField: k)
            }
        }

        switch keyLocation {
        case "bearer":
            guard let key, !key.isEmpty else {
                throw CoreError.failed("missing API key for \(provider.name). Add it in Settings.")
            }
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case "x-api-key":
            guard let key, !key.isEmpty else {
                throw CoreError.failed("missing API key for \(provider.name). Add it in Settings.")
            }
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case "query":
            guard let key, !key.isEmpty else {
                throw CoreError.failed("missing API key for \(provider.name). Add it in Settings.")
            }
            var items = comps.queryItems ?? []
            items.append(URLQueryItem(name: "key", value: key))
            comps.queryItems = items
            request.url = comps.url
        case "none":
            break
        default:
            break
        }

        if kind == "multipart" {
            guard let audioPath = blueprint["audio_path"] as? String else {
                throw CoreError.failed("missing audio_path")
            }
            let audioURL = URL(fileURLWithPath: audioPath)
            let audioData = try Data(contentsOf: audioURL)
            let boundary = "RecAnalytiX-\(UUID().uuidString)"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            var body = Data()
            func field(_ name: String, _ value: String) {
                body.append("--\(boundary)\r\n")
                body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
                body.append("\(value)\r\n")
            }
            if let form = blueprint["form"] as? [String: Any] {
                for (name, value) in form where name != "file" {
                    field(name, "\(value)")
                }
            }
            body.append("--\(boundary)\r\n")
            body.append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.m4a\"\r\n")
            body.append("Content-Type: audio/mp4\r\n\r\n")
            body.append(audioData)
            body.append("\r\n--\(boundary)--\r\n")
            request.httpBody = body
        } else if kind == "gemini_audio" {
            guard let audioPath = blueprint["audio_path"] as? String else {
                throw CoreError.failed("missing audio_path")
            }
            let audioData = try Data(contentsOf: URL(fileURLWithPath: audioPath))
            let b64 = audioData.base64EncodedString()
            let prompt = blueprint["prompt"] as? String ?? "Transcribe this audio."
            let mime = blueprint["mime_type"] as? String ?? "audio/mp4"
            let body: [String: Any] = [
                "contents": [[
                    "parts": [
                        ["inline_data": ["mime_type": mime, "data": b64]],
                        ["text": prompt],
                    ]
                ]]
            ]
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else if let bodyObj = blueprint["body"] as? [String: Any] {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
        }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(data: data, encoding: .utf8) ?? ""
        let json = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any] ?? [:]
        guard (200..<300).contains(status) else {
            let snippet = text.prefix(400)
            throw CoreError.failed("HTTP \(status) from \(provider.name): \(snippet)")
        }
        return Result(status: status, json: json, data: data)
    }

    static func fetchModels(provider: ProviderProfile, key: String?) async throws -> [ModelInfo] {
        let bp = try Core.call(
            "providers.build_models_request",
            ["provider": provider.coreDict]
        ) as! [String: Any]
        let result = try await perform(blueprint: bp, provider: provider, key: key)
        let parsed = try Core.call("providers.parse_models", [
            "kind": provider.kind,
            "body": result.json,
        ]) as! [[String: Any]]
        let decoder = JSONDecoder()
        return parsed.compactMap { item in
            guard let data = try? JSONSerialization.data(withJSONObject: item) else { return nil }
            return try? decoder.decode(ModelInfo.self, from: data)
        }
    }
}

extension Data {
    mutating func append(_ s: String) {
        append(Data(s.utf8))
    }
}

/// Offline adapter. Same JSON shapes as the real APIs so the pipeline is exercised.
enum MockProvider {
    static func respond(blueprint: [String: Any], provider: ProviderProfile) throws -> HTTPClient.Result {
        let kind = blueprint["kind"] as? String ?? ""
        let url = blueprint["url"] as? String ?? ""
        var json: [String: Any]
        if url.contains("/models") || kind == "models" {
            json = [
                "data": [
                    ["id": "mock-transcribe", "owned_by": "recanalyx", "capabilities": ["audio": true]],
                    ["id": "mock-chat", "owned_by": "recanalyx"],
                ]
            ]
        } else if kind == "multipart" || url.contains("transcriptions") {
            json = [
                "text": "Alice: Hello everyone. [00:01] Alice: Let's start. [00:05] Bob: We decided to ship Friday. [00:12] Alice: I will send the summary.",
                "language": "en",
                "segments": [
                    ["start": 0.0, "end": 1.2, "text": "Hello everyone.", "speaker": "Alice"],
                    ["start": 1.0, "end": 4.8, "text": "Let's start.", "speaker": "Alice"],
                    ["start": 5.0, "end": 11.0, "text": "We decided to ship Friday.", "speaker": "Bob"],
                    ["start": 12.0, "end": 15.0, "text": "I will send the summary.", "speaker": "Alice"],
                ],
            ]
        } else if url.contains("/chat/completions") || kind.contains("chat") {
            let body = blueprint["body"] as? [String: Any] ?? [:]
            let msgs = body["messages"] as? [[String: Any]] ?? []
            let last = (msgs.last?["content"] as? String) ?? ""
            let reply: String
            if last.lowercased().contains("json") || last.lowercased().contains("analyze") {
                reply = """
                {"outline":[{"title":"Opening","time":1,"summary":"Alice opened.","children":[]}],"decisions":[{"text":"Ship on Friday","citations":[{"start":5,"end":8,"label":"00:05"}]}],"actions":[{"text":"Send the summary","owner":"Alice","due":"","citations":[{"start":12,"end":14,"label":"00:12"}]}],"analysis":"Mock analysis of a short sync. Alice and Bob decided to ship Friday. Alice owns the summary.","topics":["shipping"],"participants_inferred":["Alice","Bob"]}
                """
            } else {
                reply = "From this recording: the budget discussion is not in the transcript. Shipping Friday was mentioned at [00:05]."
            }
            json = ["choices": [["message": ["content": reply]]]]
        } else {
            json = ["ok": true]
        }
        let data = try JSONSerialization.data(withJSONObject: json)
        return HTTPClient.Result(status: 200, json: json, data: data)
    }
}
