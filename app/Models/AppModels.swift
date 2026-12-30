import Foundation

struct Recording: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var createdAt: String
    var recordedAt: String
    var durationSecs: Double
    var participants: [String]
    var about: String
    var instructions: String
    var status: String
    var audioFile: String?
    var audioSize: Int
    var hasTranscript: Bool
    var hasAnalysis: Bool
    var chatCount: Int
    var consentNotified: Bool
    var micOnly: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, about, instructions, status, participants
        case createdAt = "created_at"
        case recordedAt = "recorded_at"
        case durationSecs = "duration_secs"
        case audioFile = "audio_file"
        case audioSize = "audio_size"
        case hasTranscript = "has_transcript"
        case hasAnalysis = "has_analysis"
        case chatCount = "chat_count"
        case consentNotified = "consent_notified"
        case micOnly = "mic_only"
    }

    var statusDisplay: String {
        switch status {
        case "recording": return "Recording"
        case "processing": return "Processing"
        case "error": return "Error"
        default: return "Ready"
        }
    }
}

struct Segment: Identifiable, Hashable {
    var id: String { "\(start ?? -1)-\(text.hashValue)" }
    var start: Double?
    var end: Double?
    var text: String
    var speaker: String?
}

struct Transcript {
    var language: String?
    var source: String
    var generatedAt: String
    var timestampsAvailable: Bool
    var segments: [Segment]

    static func from(_ any: Any) -> Transcript? {
        guard let dict = any as? [String: Any] else { return nil }
        let segs = (dict["segments"] as? [[String: Any]] ?? []).map { s in
            Segment(
                start: s["start"] as? Double,
                end: s["end"] as? Double,
                text: s["text"] as? String ?? "",
                speaker: s["speaker"] as? String
            )
        }
        return Transcript(
            language: dict["language"] as? String,
            source: dict["source"] as? String ?? "",
            generatedAt: dict["generated_at"] as? String ?? "",
            timestampsAvailable: dict["timestamps_available"] as? Bool ?? false,
            segments: segs
        )
    }
}

struct Citation: Hashable {
    var start: Double?
    var end: Double?
    var label: String
    var verified: Bool
}

struct ActionItem: Hashable {
    var text: String
    var owner: String
    var due: String
    var citations: [Citation]
}

struct Decision: Hashable {
    var text: String
    var citations: [Citation]
}

struct OutlineNode {
    var title: String
    var time: Double?
    var children: [OutlineNode]
    var summary: String
}

struct Analysis {
    var outline: [OutlineNode]
    var decisions: [Decision]
    var actions: [ActionItem]
    var analysis: String
    var participantsInferred: [String]
    var topics: [String]
    var generatedAt: String
    var source: String
    var model: String
    var warnings: [String]

    static func from(_ any: Any) -> Analysis? {
        guard let d = any as? [String: Any] else { return nil }
        func cites(_ v: Any?) -> [Citation] {
            (v as? [[String: Any]] ?? []).map { c in
                Citation(
                    start: c["start"] as? Double,
                    end: c["end"] as? Double,
                    label: c["label"] as? String ?? "",
                    verified: c["verified"] as? Bool ?? false
                )
            }
        }
        func node(_ v: [String: Any]) -> OutlineNode {
            OutlineNode(
                title: v["title"] as? String ?? "",
                time: v["time"] as? Double,
                children: (v["children"] as? [[String: Any]] ?? []).map(node),
                summary: v["summary"] as? String ?? ""
            )
        }
        return Analysis(
            outline: (d["outline"] as? [[String: Any]] ?? []).map(node),
            decisions: (d["decisions"] as? [[String: Any]] ?? []).map {
                Decision(text: $0["text"] as? String ?? "", citations: cites($0["citations"]))
            },
            actions: (d["actions"] as? [[String: Any]] ?? []).map {
                ActionItem(
                    text: $0["text"] as? String ?? "",
                    owner: $0["owner"] as? String ?? "Unassigned",
                    due: $0["due"] as? String ?? "",
                    citations: cites($0["citations"])
                )
            },
            analysis: d["analysis"] as? String ?? "",
            participantsInferred: d["participants_inferred"] as? [String] ?? [],
            topics: d["topics"] as? [String] ?? [],
            generatedAt: d["generated_at"] as? String ?? "",
            source: d["source"] as? String ?? "",
            model: d["model"] as? String ?? "",
            warnings: d["warnings"] as? [String] ?? []
        )
    }
}

struct ChatItem: Identifiable, Hashable {
    var id: String
    var role: String
    var text: String
    var createdAt: String
    var citations: [Citation]
    var model: String

    static func from(_ any: Any) -> [ChatItem] {
        (any as? [[String: Any]] ?? []).map { m in
            ChatItem(
                id: m["id"] as? String ?? UUID().uuidString,
                role: m["role"] as? String ?? "user",
                text: m["text"] as? String ?? "",
                createdAt: m["created_at"] as? String ?? "",
                citations: (m["citations"] as? [[String: Any]] ?? []).map { c in
                    Citation(
                        start: c["start"] as? Double,
                        end: c["end"] as? Double,
                        label: c["label"] as? String ?? "",
                        verified: c["verified"] as? Bool ?? false
                    )
                },
                model: m["model"] as? String ?? ""
            )
        }
    }
}

enum Clock {
    static func format(_ secs: Double?) -> String {
        guard let secs, secs.isFinite, secs >= 0 else { return "--:--" }
        let total = Int(secs.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
