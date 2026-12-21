import AppKit
import BackupCore
import SwiftUI

struct Volume: Identifiable, Hashable {
    let url: URL
    let name: String
    let looksLikeCard: Bool
    var id: URL { url }
}

@MainActor
final class BackupModel: ObservableObject {
    static let shared = BackupModel()

    enum Phase {
        case setup
        case running(BackupProgress)
        case finished(BackupResult)
    }

    @Published var volumes: [Volume] = []
    @Published var card: URL?
    @Published var destination: URL?
    @Published var projectName = ""
    @Published var phase = Phase.setup
    @Published var errorMessage: String?
    @Published var ejected = false

    /// Drops the panel down from the top bar icon.
    var showPanel: () -> Void = {}

    private var cancelFlag = CancelFlag()
    private static let destinationKey = "destination"
    private static let cameraFolders: Set<String> = ["DCIM", "PRIVATE", "AVF_INFO", "XDROOT", "CONTENTS", "CLIPS001"]

    var isRunning: Bool { if case .running = phase { return true } else { return false } }

    var canStart: Bool {
        card != nil && destination != nil && !projectName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: Top bar

    var menuBarIcon: String {
        switch phase {
        case .setup: return "sdcard"
        case .running: return "sdcard.fill"
        case .finished(let result): return result.everythingMatches ? "checkmark.circle" : "exclamationmark.triangle"
        }
    }

    var percentDone: String? {
        guard case .running(let progress) = phase, progress.stage == .copying else { return nil }
        return "\(Int(progress.fraction * 100))%"
    }

    var statusText: String {
        switch phase {
        case .setup:
            return card == nil ? "Waiting for a card" : "Card ready to back up"
        case .running(let progress):
            guard progress.stage == .copying else { return "Checking the card…" }
            return "Copying file \(progress.filesDone + 1) of \(progress.filesTotal)"
        case .finished(let result):
            if ejected { return "Card ejected" }
            return result.everythingMatches ? "Every file matches" : "Not everything was backed up"
        }
    }

    var canEject: Bool {
        guard case .finished(let result) = phase else { return false }
        return result.everythingMatches && !ejected
    }

    private init() {
        if let path = UserDefaults.standard.string(forKey: Self.destinationKey) {
            destination = URL(fileURLWithPath: path)
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { note in
            let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            Task { @MainActor in BackupModel.shared.volumeAppeared(url) }
        }
        center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in BackupModel.shared.refreshVolumes() }
        }
        refreshVolumes()
    }

    // MARK: Cards and drives

    private func volumeAppeared(_ url: URL?) {
        refreshVolumes()
        guard !isRunning, let url, let volume = volumes.first(where: { $0.url.path == url.path }), volume.looksLikeCard else { return }
        startOver()
        card = volume.url
        showPanel()
    }

    func refreshVolumes() {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey]
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys),
                                                            options: [.skipHiddenVolumes]) ?? []
        volumes = mounted.compactMap { url in
            guard url.path != "/", let info = try? url.resourceValues(forKeys: keys) else { return nil }
            let removable = info.volumeIsRemovable == true || info.volumeIsEjectable == true || info.volumeIsInternal == false
            guard removable else { return nil }
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            return Volume(url: url, name: info.volumeName ?? url.lastPathComponent,
                          looksLikeCard: contents.contains { Self.cameraFolders.contains($0.uppercased()) })
        }
        guard !isRunning else { return }
        if !volumes.contains(where: { $0.url == card }) {
            card = volumes.first(where: \.looksLikeCard)?.url
        }
    }

    func chooseDestination() {
        defer { showPanel() } // choosing a folder closes the panel
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose your hard drive, or a folder on it."
        panel.directoryURL = destination ?? URL(fileURLWithPath: "/Volumes")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        destination = url
        UserDefaults.standard.set(url.path, forKey: Self.destinationKey)
    }

    // MARK: Backing up

    func start() {
        guard let card, let destination, !isRunning else { return }
        let name = projectName
        let flag = CancelFlag()
        cancelFlag = flag
        errorMessage = nil
        ejected = false
        phase = .running(BackupProgress(stage: .reading))

        // Stops the Mac going to sleep halfway through.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Backing up a card")
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result {
                try BackupEngine(card: card, destination: destination, projectName: name, cancel: flag) { progress in
                    DispatchQueue.main.async {
                        if self.isRunning { self.phase = .running(progress) }
                    }
                }.run()
            }
            DispatchQueue.main.async {
                ProcessInfo.processInfo.endActivity(activity)
                switch outcome {
                case .success(let result):
                    self.phase = .finished(result)
                case .failure(let error):
                    self.phase = .setup
                    self.errorMessage = error.localizedDescription
                }
                self.refreshVolumes()
            }
        }
    }

    func cancel() { cancelFlag.cancel() }

    func startOver() {
        phase = .setup
        errorMessage = nil
        ejected = false
        refreshVolumes()
    }

    func ejectCard() {
        guard let card else { return }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: card)
            ejected = true
            errorMessage = nil
        } catch {
            errorMessage = "The card couldn't be ejected: \(error.localizedDescription)"
        }
    }

    func show(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
}
