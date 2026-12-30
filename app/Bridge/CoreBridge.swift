import Foundation

/// Thin C ABI wrapper around the Rust core. Never logs payloads that could
/// contain transcript text or keys. Keys never enter this layer.
@_silgen_name("recanalyx_call")
func recanalyx_call(_ method: UnsafePointer<CChar>?, _ payload: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?

@_silgen_name("recanalyx_free")
func recanalyx_free(_ ptr: UnsafeMutablePointer<CChar>?)

@_silgen_name("recanalyx_version")
func recanalyx_version() -> UnsafeMutablePointer<CChar>?

enum CoreError: LocalizedError {
    case failed(String)
    case badJSON(String)

    var errorDescription: String? {
        switch self {
        case .failed(let m): return m
        case .badJSON(let m): return "Core returned invalid JSON: \(m)"
        }
    }
}

enum Core {
    static let brand = "RecAnalytiX"

    static func rawCall(_ method: String, _ payload: String) throws -> String {
        let out = method.withCString { m in
            payload.withCString { p in
                recanalyx_call(m, p)
            }
        }
        guard let out else {
            throw CoreError.failed("core returned null")
        }
        defer { recanalyx_free(out) }
        return String(cString: out)
    }

    /// Returns the `data` member on success, throws on `ok == false`.
    static func call(_ method: String, _ payload: Any = [:]) throws -> Any {
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed])
        let body = String(data: data, encoding: .utf8) ?? "{}"
        let raw = try rawCall(method, body)
        guard let obj = parse(raw) as? [String: Any] else {
            throw CoreError.badJSON(String(raw.prefix(200)))
        }
        if obj["ok"] as? Bool == true {
            return obj["data"] ?? NSNull()
        }
        throw CoreError.failed(obj["error"] as? String ?? "unknown core error")
    }

    static func version() throws -> [String: Any] {
        let raw = try unwrapCString(recanalyx_version())
        guard let obj = parse(raw) as? [String: Any] else {
            throw CoreError.badJSON(String(raw.prefix(200)))
        }
        if let data = obj["data"] as? [String: Any] {
            return data
        }
        return obj
    }

    private static func unwrapCString(_ ptr: UnsafeMutablePointer<CChar>?) -> String {
        guard let ptr else { return "{}" }
        defer { recanalyx_free(ptr) }
        return String(cString: ptr)
    }

    static func parse(_ text: String) -> Any? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }
}
