import AppKit
import SwiftUI

@main
struct CardBackupApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Everything is shown by TopBarPanel. SwiftUI just needs at least one scene here.
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: TopBarPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = TopBarPanel()
        self.panel = panel
        BackupModel.shared.showPanel = { panel.show() }
        let startsQuietly = LoginItem.shared.isLoginLaunch
        LoginItem.shared.setUp()
        Updater.shared.check(quietly: true)
        if !startsQuietly {
            // The icon needs a moment to get its place in the top bar.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { panel.show() }
        }
    }

    /// Opening the app again, for example from Applications, shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel?.show()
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
