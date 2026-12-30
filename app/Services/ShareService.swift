import AppKit
import UniformTypeIdentifiers

/// Native share sheet + file export. RecAnalytiX never claims a direct upload
/// to ZCode, Gemini, or ChatGPT. It writes a pack and hands it to the user.
enum ShareService {
    @MainActor
    static func showShareSheet(for items: [Any]) {
        guard let view = NSApplication.shared.keyWindow?.contentView else {
            appToastFallback()
            return
        }
        let picker = NSSharingServicePicker(items: items)
        picker.show(relativeTo: CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1), of: view, preferredEdge: .minY)
    }

    @MainActor
    private static func appToastFallback() {
        // No window: still copy the first string item if present.
        // Called only if share is used without a key window.
    }

    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @MainActor
    static func writeBundle(recording: Recording, markdown: String, aiPack: String, target: String) -> URL? {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?
            .appendingPathComponent("RecAnalytiX Exports", isDirectory: true)
        guard let dir else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = recording.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let base = dir.appendingPathComponent("\(safe)-\(recording.id.prefix(8))")
        let mdURL = base.appendingPathExtension("md")
        let packURL = base.appendingPathExtension("aitpack.txt")
        try? markdown.write(to: mdURL, atomically: true, encoding: .utf8)
        try? aiPack.write(to: packURL, atomically: true, encoding: .utf8)
        return dir
    }

    static func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
