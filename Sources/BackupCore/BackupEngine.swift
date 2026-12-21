import Foundation

public struct BackupProgress: Sendable {
    public enum Stage: Sendable { case reading, comparing, copying }
    public var stage: Stage
    public var fileName = ""
    public var filesDone = 0
    public var filesTotal = 0
    public var fraction = 0.0

    public init(stage: Stage, fileName: String = "", filesDone: Int = 0, filesTotal: Int = 0, fraction: Double = 0) {
        self.stage = stage
        self.fileName = fileName
        self.filesDone = filesDone
        self.filesTotal = filesTotal
        self.fraction = fraction
    }
}

public struct BackupResult: Sendable {
    public var copied = 0
    public var alreadyBackedUp = 0
    public var problems: [FileProblem] = []
    public var wasCancelled = false
    public var projectFolder: URL
    public var report: URL?

    /// True only when every file on the card has a copy that was read back and matched.
    public var everythingMatches: Bool {
        problems.isEmpty && !wasCancelled && copied + alreadyBackedUp > 0
    }
}

/// Copies a card into a project folder. The card is only ever read.
public final class BackupEngine {
    static let othersFolder = "Other card files"
    static let reportsFolder = "Backup reports"

    private let card: URL
    private let folder: URL
    private let cancel: CancelFlag
    private let onProgress: (BackupProgress) -> Void
    private let freeSpace: (URL) throws -> Int64
    private var lastUpdate = Date.distantPast
    var updateInterval = 0.1

    public convenience init(card: URL, destination: URL, projectName: String, cancel: CancelFlag,
                            onProgress: @escaping (BackupProgress) -> Void) throws {
        try self.init(card: card, destination: destination, projectName: projectName, cancel: cancel,
                      freeSpace: Self.freeSpace, onProgress: onProgress)
    }

    init(card: URL, destination: URL, projectName: String, cancel: CancelFlag,
         freeSpace: @escaping (URL) throws -> Int64, onProgress: @escaping (BackupProgress) -> Void) throws {
        let name = try Self.folderName(for: projectName)
        self.card = card.resolvingSymlinksInPath()
        let destination = destination.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: self.card.path) else { throw BackupError("The card isn't connected.") }
        guard FileManager.default.fileExists(atPath: destination.path) else { throw BackupError("The backup drive isn't connected.") }
        guard !(destination.path + "/").hasPrefix(self.card.path + "/") else {
            throw BackupError("The backup folder is on the card itself. Choose a folder on your hard drive.")
        }
        folder = destination.appendingPathComponent(name)
        self.cancel = cancel
        self.freeSpace = freeSpace
        self.onProgress = onProgress
    }

    public static func folderName(for projectName: String) throws -> String {
        let cleaned = projectName.components(separatedBy: CharacterSet(charactersIn: "/:\\?*\"<>|").union(.controlCharacters))
            .joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        guard !cleaned.isEmpty else { throw BackupError("Give the project a name first.") }
        return String(cleaned.prefix(80))
    }

    private struct Job {
        let file: CardFile
        let recordIndex: Int
    }

    public func run() throws -> BackupResult {
        var result = BackupResult(projectFolder: folder)
        let started = Date()
        var project: ProjectRecord?
        var jobs: [Job] = []
        do {
            report(BackupProgress(stage: .reading), force: true)
            let scan = try CardScanner.scan(card, cancel: cancel)
            result.problems = scan.problems
            var record = try ProjectRecord(folder: folder)
            jobs = try plan(scan.files, record: &record, result: &result)
            try checkSpace(for: jobs)
            if !jobs.isEmpty || result.alreadyBackedUp > 0 {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try record.save()
                project = record
            }
        } catch is CancellationError {
            result.wasCancelled = true
            return result
        }
        guard var project else { return result }

        copy(jobs, project: &project, result: &result)
        do {
            try project.save()
        } catch {
            result.problems.append(FileProblem(path: "Project record", reason: "Couldn't save it: \(error.localizedDescription)"))
        }
        result.report = writeReport(result, project: project, started: started)
        return result
    }

    // MARK: Deciding what to copy

    /// Finds files that are already safely in the project and gives the rest their numbers.
    private func plan(_ files: [CardFile], record: inout ProjectRecord, result: inout BackupResult) throws -> [Job] {
        let known = Dictionary(grouping: record.records.indices) { index -> String in
            let item = record.records[index]
            return Self.key(item.originalName, item.size)
        }
        // `match` is the record this file belongs to; `safe` means its copy was just checked.
        var matches: [String: (index: Int, safe: Bool)] = [:]
        var usedReservations: Set<Int> = []
        for (position, file) in files.enumerated() {
            try cancel.check()
            let candidates = known[Self.key(file.name, file.size)] ?? []
            guard !candidates.isEmpty else { continue }
            report(BackupProgress(stage: .comparing, fileName: file.name, filesDone: position, filesTotal: files.count,
                                  fraction: Double(position) / Double(files.count)))
            do {
                matches[file.path] = try match(file, candidates, record: &record, used: &usedReservations)
            } catch let error as CancellationError {
                throw error
            } catch {
                // Unreadable now: treat it as new, so copying retries it and reports any failure.
                continue
            }
        }

        var jobs: [Job] = []
        var takenPaths = Set(record.records.map { $0.storedPath.lowercased() })

        func add(_ file: CardFile, number: Int?) {
            if let match = matches[file.path] {
                if match.safe { result.alreadyBackedUp += 1; return }
                let old = record.records[match.index]
                if !exists(old.storedPath) {
                    record.records[match.index].hash = nil
                    jobs.append(Job(file: file, recordIndex: match.index))
                    return
                }
                // The stored copy was edited or damaged. Leave it alone and add a fresh one.
            }
            let base = number.map { String(format: "%04d_", $0) + file.name } ?? Self.othersFolder + "/" + file.path
            let path = unusedPath(base, taken: takenPaths)
            takenPaths.insert(path.lowercased())
            record.records.append(Record(cardPath: file.path, size: file.size, captured: file.captured,
                                         number: number, storedPath: path))
            jobs.append(Job(file: file, recordIndex: record.records.count - 1))
        }

        let (shots, others) = CardScanner.shots(in: files)
        var next = record.nextNumber
        for shot in shots {
            let existing = shot.compactMap { file in matches[file.path].flatMap { record.records[$0.index].number } }.first
            let number = existing ?? next
            if existing == nil { next += 1 }
            shot.forEach { add($0, number: number) }
        }
        others.forEach { add($0, number: nil) }
        return jobs
    }

    private func match(_ file: CardFile, _ candidates: [Int], record: inout ProjectRecord,
                       used: inout Set<Int>) throws -> (index: Int, safe: Bool)? {
        var cardHash: String?
        var damaged: (index: Int, safe: Bool)?
        for index in candidates {
            let item = record.records[index]
            let stored = folder.appendingPathComponent(item.storedPath)
            let isStored = exists(item.storedPath)
            if item.hash == nil && !isStored { continue }
            if cardHash == nil { cardHash = try FileIO.hash(file.url, cancel: cancel) }
            if let hash = item.hash, hash != cardHash { continue }
            if isStored, try FileIO.hash(stored, cancel: cancel) == cardHash {
                record.records[index].hash = cardHash
                return (index, true)
            }
            if item.hash != nil { damaged = (index, false) }
        }
        if let damaged { return damaged }
        // A number set aside for this file by a backup that didn't finish.
        for index in candidates where !used.contains(index) {
            let item = record.records[index]
            if item.hash == nil, item.cardPath == file.path, !exists(item.storedPath),
               abs(item.captured.timeIntervalSince(file.captured)) < 1 {
                used.insert(index)
                return (index, false)
            }
        }
        return nil
    }

    private static func key(_ name: String, _ size: Int64) -> String { "\(size)/\(name.lowercased())" }

    private func exists(_ storedPath: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(storedPath).path)
    }

    private func unusedPath(_ path: String, taken: Set<String>) -> String {
        let ext = (path as NSString).pathExtension
        let stem = (path as NSString).deletingPathExtension
        var candidate = path
        var copy = 2
        while taken.contains(candidate.lowercased()) || exists(candidate) {
            candidate = "\(stem) (\(copy))" + (ext.isEmpty ? "" : "." + ext)
            copy += 1
        }
        return candidate
    }

    // MARK: Free space

    private static func freeSpace(at url: URL) throws -> Int64 {
        let info = try FileManager.default.attributesOfFileSystem(forPath: url.path)
        guard let free = info[.systemFreeSize] as? NSNumber else { throw BackupError("Couldn't check the free space on the drive.") }
        return free.int64Value
    }

    private func checkSpace(for jobs: [Job]) throws {
        let needed = jobs.reduce(Int64(0)) { $0 + $1.file.size }
        guard needed > 0 else { return }
        let free = try freeSpace(folder.deletingLastPathComponent())
        guard free >= needed + 100_000_000 else { // a little spare room for the drive itself
            let format = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
            throw BackupError("There isn't enough space on the drive. This backup needs \(format(needed)) and only \(format(free)) is free. Nothing was copied.")
        }
    }

    // MARK: Copying

    private func copy(_ jobs: [Job], project: inout ProjectRecord, result: inout BackupResult) {
        // Every byte is handled twice: once to copy it, once to read it back.
        let totalBytes = max(1, jobs.reduce(Int64(0)) { $0 + $1.file.size } * 2)
        var finishedBytes: Int64 = 0
        var lastSave = Date()

        for (position, job) in jobs.enumerated() {
            let file = job.file
            let target = folder.appendingPathComponent(project.records[job.recordIndex].storedPath)

            func attempt() throws -> String {
                var fileBytes: Int64 = 0
                return try FileIO.copyAndVerify(from: file.url, to: target, expectedSize: file.size, modified: file.modified,
                                                cancel: cancel) { count in
                    fileBytes += count
                    self.report(BackupProgress(stage: .copying, fileName: file.name, filesDone: position, filesTotal: jobs.count,
                                               fraction: min(1, Double(finishedBytes + fileBytes) / Double(totalBytes))))
                }
            }

            do {
                let hash: String
                do { hash = try attempt() } catch is BackupError where lostConnection() == nil { hash = try attempt() }
                project.records[job.recordIndex].hash = hash
                result.copied += 1
            } catch is CancellationError {
                result.wasCancelled = true
                return
            } catch {
                if let lost = lostConnection() {
                    result.problems += jobs[position...].map { FileProblem(path: $0.file.path, reason: lost) }
                    return
                }
                result.problems.append(FileProblem(path: file.path, reason: error.localizedDescription))
            }
            finishedBytes += file.size * 2
            if Date().timeIntervalSince(lastSave) > 5 {
                // Only a safeguard: a missed save is repaired from the files themselves.
                try? project.save()
                lastSave = Date()
            }
        }
    }

    private func lostConnection() -> String? {
        if (try? FileManager.default.contentsOfDirectory(atPath: card.path)) == nil { return "The card was disconnected" }
        if !FileManager.default.fileExists(atPath: folder.path) { return "The backup drive was disconnected" }
        return nil
    }

    private func report(_ progress: BackupProgress, force: Bool = false) {
        guard force || Date().timeIntervalSince(lastUpdate) >= updateInterval else { return }
        lastUpdate = Date()
        onProgress(progress)
    }

    // MARK: Report

    private func writeReport(_ result: BackupResult, project: ProjectRecord, started: Date) -> URL? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        var lines = [
            "Project: \(folder.lastPathComponent)",
            "Card: \(card.lastPathComponent)",
            "Date: \(format.string(from: started))",
            "",
            result.everythingMatches ? "ALL FILES MATCH" : "NOT EVERYTHING IS BACKED UP. Keep the card as it is.",
            "Copied and checked: \(result.copied)",
            "Already backed up and checked again: \(result.alreadyBackedUp)",
            "Problems: \(result.problems.count)",
        ]
        if result.wasCancelled { lines.append("The backup was cancelled before it finished.") }
        if !result.problems.isEmpty {
            lines += ["", "PROBLEMS"] + result.problems.map { "\($0.path): \($0.reason)" }
        }
        lines += ["", "FILES IN THIS PROJECT (name, name on card, SHA-256 fingerprint)"]
        lines += project.records.filter { $0.hash != nil }.sorted { $0.storedPath < $1.storedPath }
            .map { "\($0.storedPath)\t\($0.cardPath)\t\($0.hash!)" }

        let reports = folder.appendingPathComponent(Self.reportsFolder)
        let url = reports.appendingPathComponent("Backup \(format.string(from: started)).txt")
        do {
            try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
