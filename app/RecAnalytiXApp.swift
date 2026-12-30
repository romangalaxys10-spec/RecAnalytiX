import SwiftUI
import AVFoundation

@main
struct RecAnalytiXApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var app = AppState()
    @StateObject private var updates = UpdateService()

    init() {
        if CommandLine.arguments.contains("--self-test") {
            let root = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
            let failed = SelfTest.run(rootOverride: root)
            exit(failed == 0 ? 0 : 1)
        }
        if CommandLine.arguments.contains("--version") {
            let v = (try? Core.version()) ?? [:]
            print("\(v["brand"] ?? "RecAnalytiX") \(v["version"] ?? "?") rust=\(v["rust"] ?? "?")")
            exit(0)
        }
        if CommandLine.arguments.contains("--bench") {
            let r = (try? Core.call("bench.run")) ?? [:]
            print(r)
            exit(0)
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(app)
                .environmentObject(app.providers)
                .environmentObject(app.recorder)
                .environmentObject(app.player)
                .environmentObject(app.processing)
                .environmentObject(updates)
                .frame(minWidth: 1020, minHeight: 680)
                .task {
                    // slight delay so first paint is not blocked on network
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    await updates.check()
                }
        }
        .windowStyle(.automatic)
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Recording") {
                    NotificationCenter.default.post(name: .newRecording, object: nil)
                }
                .keyboardShortcut("n")
            }
            CommandGroup(after: .sidebar) {
                Button("Settings") {
                    NotificationCenter.default.post(name: .openSettings, object: nil)
                }
                .keyboardShortcut(",")
                Button("Run setup wizard again") {
                    UserDefaults.standard.set(false, forKey: "wizard.completed.v1")
                    NotificationCenter.default.post(name: .openWizard, object: nil)
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    Task { await updates.check() }
                }
                .keyboardShortcut("u", modifiers: [.command])
            }
        }
    }
}

extension Notification.Name {
    static let newRecording = Notification.Name("newRecording")
    static let openSettings = Notification.Name("openSettings")
    static let openWizard = Notification.Name("openWizard")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Mic usage string is in Info.plist. Do not prompt until Record is pressed.
    }
}
