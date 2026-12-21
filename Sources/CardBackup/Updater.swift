import AppKit
import BackupCore

/// Finds new versions on GitHub and swaps this app for the new one.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle, checking, upToDate, installing
        case available(Release)
        case failed(String)
    }

    @Published var state = State.idle

    private let currentBuild = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0

    /// The automatic test points this at a local file.
    private let feed = ProcessInfo.processInfo.environment["CARDBACKUP_UPDATE_FEED"].flatMap(URL.init(string:))
        ?? URL(string: "https://api.github.com/repos/Svageman/card-backup/releases/latest")!

    var isBusy: Bool { state == .checking || state == .installing }

    var buttonTitle: String {
        switch state {
        case .checking: return "Checking for Updates…"
        case .installing: return "Updating…"
        case .available: return "Update Now"
        case .upToDate: return "Up to Date"
        case .idle, .failed: return "Check for Updates"
        }
    }

    func buttonPressed() {
        if case .available(let release) = state { install(release) } else { check(quietly: false) }
    }

    /// A quiet check, used when the app opens, doesn't complain when there's no internet.
    func check(quietly: Bool) {
        guard !isBusy else { return }
        state = .checking
        Task {
            do {
                let release = try Release(json: await Self.fetch(feed))
                state = release.build > currentBuild ? .available(release) : .upToDate
            } catch {
                state = quietly ? .idle : .failed("Couldn't check for updates: \(error.localizedDescription)")
            }
        }
    }

    private func install(_ release: Release) {
        guard !BackupModel.shared.isRunning else {
            state = .failed("Wait for the backup to finish, then update.")
            return
        }
        let app = Bundle.main.bundleURL
        guard !app.path.contains("/AppTranslocation/") else {
            state = .failed("Move Card Backup into your Applications folder and open it from there first.")
            return
        }
        state = .installing
        Task {
            do {
                let zip = try await Self.fetch(release.download)
                try await Task.detached { try Self.replace(app, with: zip, release: release) }.value
                // The backup button stays usable during the download, so look again.
                guard !BackupModel.shared.isRunning else {
                    state = .failed("The update is installed. It will be used the next time you open the app.")
                    return
                }
                try Self.reopen(app)
                NSApp.terminate(nil)
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    private nonisolated static func fetch(_ url: URL) async throws -> Data {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw BackupError("GitHub answered with error \(http.statusCode).")
        }
        return data
    }

    private nonisolated static func replace(_ app: URL, with zip: Data, release: Release) throws {
        try release.check(zip)
        let files = FileManager.default
        // A folder on the same disk as the app, so the swap happens in one step.
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: work) }
        let archive = work.appendingPathComponent("update.zip")
        try zip.write(to: archive)
        try run("/usr/bin/ditto", "-x", "-k", archive.path, work.path)

        let new = work.appendingPathComponent("Card Backup.app")
        try run("/usr/bin/codesign", "--verify", "--strict", new.path)
        let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info?["CFBundleVersion"] as? String == String(release.build) else {
            throw BackupError("The update isn't the version that was expected. Nothing was changed.")
        }
        _ = try files.replaceItemAt(app, withItemAt: new)
    }

    private nonisolated static func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw BackupError("The update couldn't be unpacked. Nothing was changed.") }
    }

    /// Waits for this copy to quit, then opens the new one.
    private static func reopen(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec open \"$2\"",
                             "reopen", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try process.run()
    }
}
