import Foundation

/// One line of the project's memory of what has been backed up.
struct Record: Codable {
    var cardPath: String
    var size: Int64
    var captured: Date
    var number: Int?
    /// Path inside the project folder.
    var storedPath: String
    /// The file's fingerprint. Empty until the copy has been checked.
    var hash: String?

    var originalName: String { (cardPath as NSString).lastPathComponent }
}

/// Saved as a hidden file in the project folder, so numbering can carry on later.
struct ProjectRecord {
    static let fileName = ".cardbackup.json"
    let folder: URL
    var records: [Record]

    init(folder: URL) throws {
        self.folder = folder
        let file = folder.appendingPathComponent(Self.fileName)
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                records = try JSONDecoder().decode([Record].self, from: Data(contentsOf: file))
            } catch {
                throw BackupError("This project's backup record can't be read, so nothing was copied. Use a new project name, or remove the hidden file \(Self.fileName) from the project folder to rebuild it.")
            }
        } else {
            records = []
        }
        try addUnrecordedFiles()
    }

    /// Picks up numbered files the record doesn't mention, for example after a crash.
    private mutating func addUnrecordedFiles() throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        let known = Set(records.map { $0.storedPath.lowercased() })
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !known.contains(name.lowercased()) {
            let parts = name.split(separator: "_", maxSplits: 1)
            guard parts.count == 2, parts[0].count >= 4, parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(parts[0]),
                  let info = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path),
                  info[.type] as? FileAttributeType == .typeRegular else { continue }
            records.append(Record(cardPath: String(parts[1]), size: (info[.size] as? NSNumber)?.int64Value ?? 0,
                                  captured: info[.modificationDate] as? Date ?? Date(), number: number, storedPath: name))
        }
    }

    var nextNumber: Int { (records.compactMap(\.number).max() ?? 0) + 1 }

    func save() throws {
        try JSONEncoder().encode(records).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }
}
