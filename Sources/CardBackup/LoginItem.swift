import AppKit
import ServiceManagement

/// Opens the app when the user logs in, so its icon is always in the top bar.
@MainActor
final class LoginItem: ObservableObject {
    static let shared = LoginItem()

    @Published private(set) var isOn = false
    @Published private(set) var problem: String?

    private let service = SMAppService.mainApp
    private static let choiceKey = "openAtLogin"

    /// The first time the app runs from Applications this is switched on. After that the
    /// user's choice stands, including one made in System Settings.
    func setUp() {
        let choice = UserDefaults.standard.object(forKey: Self.choiceKey) as? Bool
        let isInstalled = Bundle.main.bundlePath.contains("/Applications/")
        if service.status != .requiresApproval, choice ?? isInstalled, service.status != .enabled {
            set(true)
        }
        isOn = service.status == .enabled
    }

    func set(_ on: Bool) {
        problem = nil
        do {
            if on { try service.register() } else { try service.unregister() }
            UserDefaults.standard.set(on, forKey: Self.choiceKey)
        } catch {
            problem = "Couldn't change this: \(error.localizedDescription)"
        }
        if on, service.status == .requiresApproval {
            problem = "Allow Card Backup in System Settings, under General, Login Items."
        }
        isOn = service.status == .enabled
    }

    /// True when macOS opened the app at login, rather than the user opening it.
    /// The Dock starts at login too, so a Dock that only just started means the same.
    /// If the user opens the app themselves in that first minute, the window still appears,
    /// because the app is already running by then.
    var isLoginLaunch: Bool {
        guard service.status == .enabled,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let started = dock.launchDate else { return false }
        return Date().timeIntervalSince(started) < 60
    }
}
