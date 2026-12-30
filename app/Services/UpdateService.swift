import Foundation
import AppKit

/// Checks GitHub Releases (public, no token in the app).
/// Offers an update. Never silently replaces the running app.
@MainActor
final class UpdateService: ObservableObject {
    static let owner = "romangalaxys10-spec"
    static let repo = "RecAnalytiX"

    @Published var available: Release?
    @Published var checking = false
    @Published var lastChecked: Date?
    @Published var note: String?

    struct Release: Identifiable, Equatable {
        let tag: String
        let name: String
        let notes: String
        let htmlURL: String
        let zipURL: String?

        var id: String { tag }
    }

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? "1.0.0"
    }

    func check() async {
        checking = true
        note = nil
        defer { checking = false }
        lastChecked = Date()
        let url = URL(string: "https://api.github.com/repos/\(Self.owner)/\(Self.repo)/releases/latest")!
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                if status == 404 {
                    note = "No release published yet."
                } else {
                    note = "Update check HTTP \(status)"
                }
                available = nil
                return
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                note = "Bad release JSON"
                return
            }
            let tag = json["tag_name"] as? String ?? ""
            let name = json["name"] as? String ?? tag
            let body = json["body"] as? String ?? ""
            let html = json["html_url"] as? String ?? "https://github.com/\(Self.owner)/\(Self.repo)/releases"
            let assets = json["assets"] as? [[String: Any]] ?? []
            let zip = assets.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }?["browser_download_url"] as? String
            let rel = Release(tag: tag, name: name, notes: body, htmlURL: html, zipURL: zip)
            if Self.isNewer(rel.tag, than: Self.currentVersion) {
                available = rel
            } else {
                available = nil
                note = "You are on \(Self.currentVersion), latest is \(tag)."
            }
        } catch {
            note = "Update check failed: \(error.localizedDescription)"
        }
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let clean: (String) -> [Int] = { s in
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                .split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = clean(candidate)
        let b = clean(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    @MainActor
    func openRelease() {
        guard let rel = available else { return }
        NSWorkspace.shared.open(URL(string: rel.htmlURL)!)
    }

    /// Downloads the .app.zip to ~/Downloads and reveals it. User drags to /Applications.
    @MainActor
    func download() async {
        guard let rel = available, let zip = rel.zipURL else {
            openRelease()
            return
        }
        note = "Downloading \(rel.tag)…"
        do {
            let (tmp, resp) = try await URLSession.shared.download(from: URL(string: zip)!)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                note = "Download HTTP \(status)"
                return
            }
            let dest = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("RecAnalytiX-\(rel.tag).app.zip")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            note = "Saved \(dest.lastPathComponent). Unzip and drag to Applications."
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            note = "Download failed: \(error.localizedDescription)"
        }
    }
}
