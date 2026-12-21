import AppKit
import BackupCore
import SwiftUI

@main
struct CardBackupApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = BackupModel.shared

    var body: some Scene {
        // The icon in the top bar, next to the battery and clock.
        MenuBarExtra {
            MenuBarMenu(model: model, openWindow: { delegate.showWindow() })
        } label: {
            Image(systemName: model.menuBarIcon)
            if let percent = model.percentDone { Text(percent) }
        }
    }
}

private struct MenuBarMenu: View {
    @ObservedObject var model: BackupModel
    let openWindow: () -> Void

    var body: some View {
        Text(model.statusText)
        Divider()
        Button("Open Card Backup") { openWindow() }
        if model.isRunning {
            Button("Cancel Backup") { model.cancel() }
        }
        if model.canEject {
            Button("Eject Card") {
                model.ejectCard()
                if model.errorMessage != nil { openWindow() }
            }
        }
        Divider()
        Button("Quit Card Backup") { NSApp.terminate(nil) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        BackupModel.shared.onCardInserted = { [weak self] in self?.showWindow() }
        showWindow()
        stress(0)
    }

    /// Test only: switches screens and progress text as fast as possible.
    func stress(_ n: Int) {
        let model = BackupModel.shared
        if n >= 12000 { print("STRESS SURVIVED"); exit(0) }
        if n % 40 == 0 { model.phase = .setup; model.errorMessage = n % 80 == 0 ? String(repeating: "long message ", count: n % 23) : nil }
        else if n % 40 < 4 { model.phase = .running(BackupProgress(stage: .reading)) }
        else {
            model.phase = .running(BackupProgress(stage: n % 40 < 8 ? .comparing : .copying, fileName: "DSC\(n).ARW",
                                                  filesDone: n, filesTotal: 12000, fraction: Double(n) / 12000))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.002) { self.stress(n + 1) }
    }

    func showWindow() {
        if window == nil {
            let content = NSHostingController(rootView: ContentView(model: BackupModel.shared))
            // The window keeps one size. Letting it resize to fit each screen crashes
            // when progress updates arrive while macOS is still laying it out.
            let old = ProcessInfo.processInfo.environment["OLD_SIZING"] != nil
            content.sizingOptions = old ? .preferredContentSize : []
            let window = NSWindow(contentViewController: content)
            if !old { window.setContentSize(ContentView.size) }
            window.title = "Card Backup"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Closing the window leaves the app in the top bar, ready for the next card.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard BackupModel.shared.isRunning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "A backup is still running"
        alert.informativeText = "If you quit now, the rest of the card won't be copied. You can carry on later with the same project name."
        alert.addButton(withTitle: "Keep Copying")
        alert.addButton(withTitle: "Quit")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}
