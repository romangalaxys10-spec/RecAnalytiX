import Foundation

struct ProviderProfile: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var kind: String
    var baseURL: String
    var sttModel: String
    var chatModel: String
    var lastModels: [ModelInfo] = []
    var lastFetchError: String?
    var lastFetchAt: Date?

    var sttSupported: Bool {
        !sttModel.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var coreDict: [String: Any] {
        [
            "id": id,
            "name": name,
            "kind": kind,
            "base_url": baseURL,
            "stt_model": sttModel,
            "chat_model": chatModel,
        ]
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind
        case baseURL = "base_url"
        case sttModel = "stt_model"
        case chatModel = "chat_model"
        case lastModels = "last_models"
        case lastFetchError = "last_fetch_error"
        case lastFetchAt = "last_fetch_at"
    }
}

struct ModelInfo: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var ownedBy: String
    var audioCapable: Bool
    var chatCapable: Bool

    enum CodingKeys: String, CodingKey {
        case id, name
        case ownedBy = "owned_by"
        case audioCapable = "audio_capable"
        case chatCapable = "chat_capable"
    }
}

/// Profiles in UserDefaults. Secrets in Keychain under "provider.<id>".
@MainActor
final class ProviderStore: ObservableObject {
    static let shared = ProviderStore()

    @Published var profiles: [ProviderProfile] = []
    @Published var speechProviderID: String?
    @Published var chatProviderID: String?

    private let key = "providers.v1"
    private let speechKey = "speech.provider.id"
    private let chatKey = "chat.provider.id"
    private let defaults = UserDefaults.standard

    init() {
        load()
    }

    func load() {
        if let data = defaults.data(forKey: key),
           let list = try? JSONDecoder().decode([ProviderProfile].self, from: data) {
            profiles = list
        } else {
            profiles = []
            seedFromPresets()
        }
        speechProviderID = defaults.string(forKey: speechKey) ?? profiles.first?.id
        chatProviderID = defaults.string(forKey: chatKey) ?? profiles.first?.id
    }

    private func seedFromPresets() {
        guard let raw = try? Core.call("providers.presets") as? [[String: Any]] else { return }
        let decoder = JSONDecoder()
        profiles = raw.compactMap { item in
            guard let data = try? JSONSerialization.data(withJSONObject: item) else { return nil }
            return try? decoder.decode(ProviderProfile.self, from: data)
        }
    }

    func persist() {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: key)
        }
        defaults.set(speechProviderID, forKey: speechKey)
        defaults.set(chatProviderID, forKey: chatKey)
    }

    func speech() -> ProviderProfile? {
        profiles.first { $0.id == speechProviderID } ?? profiles.first
    }

    func chat() -> ProviderProfile? {
        profiles.first { $0.id == chatProviderID } ?? profiles.first
    }

    func byID(_ id: String?) -> ProviderProfile? {
        profiles.first { $0.id == id }
    }

    func upsert(_ p: ProviderProfile) {
        if let i = profiles.firstIndex(where: { $0.id == p.id }) {
            profiles[i] = p
        } else {
            profiles.append(p)
        }
        persist()
    }

    func remove(_ id: String) {
        profiles.removeAll { $0.id == id }
        if speechProviderID == id { speechProviderID = profiles.first?.id }
        if chatProviderID == id { chatProviderID = profiles.first?.id }
        KeychainStore.delete("provider.\(id)")
        persist()
    }

    func setKey(_ providerID: String, _ value: String) throws {
        try KeychainStore.set("provider.\(providerID)", value)
    }

    func hasKey(_ providerID: String) -> Bool {
        KeychainStore.has("provider.\(providerID)")
    }

    func keyPresent(_ providerID: String) -> Bool {
        hasKey(providerID)
    }

    /// Never returns the key itself.
    func peekKeyLength(_ providerID: String) -> Int {
        KeychainStore.get("provider.\(providerID)")?.count ?? 0
    }

    func apiKey(_ providerID: String) -> String? {
        KeychainStore.get("provider.\(providerID)")
    }

    func asCoreProvider(_ p: ProviderProfile) -> [String: Any] {
        [
            "id": p.id,
            "name": p.name,
            "kind": p.kind,
            "base_url": p.baseURL,
            "stt_model": p.sttModel,
            "chat_model": p.chatModel,
        ]
    }
}
