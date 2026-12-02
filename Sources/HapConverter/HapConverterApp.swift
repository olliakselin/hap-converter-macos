import AppKit
import SwiftUI

@main
struct HapConverterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("HAP Converter", id: "main") {
            ContentView()
                .environmentObject(Converter.shared)
                .frame(minWidth: 680, minHeight: 420)
        }
        .defaultSize(width: 820, height: 540)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About HAP Converter") { AppDelegate.showAbout() }
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Files…") { Converter.shared.presentOpenPanel() }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .help) {
                Button("Open-Source Licenses") { AppDelegate.showLicenses() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Files dropped on the Dock icon or opened with "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        Converter.shared.add(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Converter.shared.isRunning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Stop converting and quit?"
        alert.informativeText = "Files that are still converting will be left unfinished and removed."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        Converter.shared.stop()
    }

    static func showAbout() {
        let credits = NSAttributedString(
            string: "Batch-converts video to the HAP codec.\nUses FFmpeg (LGPL 2.1) and Snappy (BSD). See Help › Open-Source Licenses.",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        )
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }

    static func showLicenses() {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Licenses"),
              FileManager.default.fileExists(atPath: url.path) else { NSSound.beep(); return }
        NSWorkspace.shared.open(url)
    }
}
