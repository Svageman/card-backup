import Foundation

public enum FileKind: Sendable {
    case photo, video, audio, other

    init(extension ext: String) {
        switch ext.lowercased() {
        case "jpg", "jpeg", "heic", "heif", "hif", "png", "tif", "tiff", "dng", "arw", "sr2", "srf", "cr2", "cr3", "crw",
             "nef", "nrw", "raf", "orf", "rw2", "raw", "rwl", "pef", "srw", "3fr", "fff", "iiq", "x3f", "gpr", "insp":
            self = .photo
        case "mp4", "mov", "m4v", "mts", "m2ts", "avi", "mxf", "3gp", "mpg", "mpeg", "braw", "r3d", "crm", "nev", "insv", "360":
            self = .video
        case "wav", "mp3", "m4a", "aac", "aif", "aiff":
            self = .audio
        default:
            self = .other
        }
    }
}

struct CardFile {
    let url: URL
    /// Path from the top of the card, such as `DCIM/100MSDCF/DSC04512.JPG`.
    let path: String
    let size: Int64
    let modified: Date
    let captured: Date
    let kind: FileKind
    var name: String { url.lastPathComponent }
}

public struct FileProblem: Sendable, Equatable {
    public let path: String
    public let reason: String
}

enum CardScanner {
    /// Folders that computers, not cameras, put on cards.
    private static let ignored: Set<String> = ["system volume information", "$recycle.bin"]

    static func scan(_ card: URL, cancel: CancelFlag) throws -> (files: [CardFile], problems: [FileProblem]) {
        var files: [CardFile] = []
        var problems: [FileProblem] = []

        func visit(_ folder: URL, _ prefix: String) throws {
            let names: [String]
            do {
                names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            } catch {
                problems.append(FileProblem(path: prefix.isEmpty ? "The card" : prefix,
                                            reason: "Couldn't open this folder: \(error.localizedDescription)"))
                return
            }
            for name in names where !name.hasPrefix(".") && !ignored.contains(name.lowercased()) {
                try cancel.check()
                let url = folder.appendingPathComponent(name)
                let path = prefix.isEmpty ? name : prefix + "/" + name
                do {
                    let info = try FileManager.default.attributesOfItem(atPath: url.path)
                    let type = info[.type] as? FileAttributeType
                    if type == .typeDirectory {
                        try visit(url, path)
                    } else if type == .typeRegular {
                        let kind = FileKind(extension: url.pathExtension)
                        let modified = info[.modificationDate] as? Date ?? Date(timeIntervalSince1970: 0)
                        files.append(CardFile(url: url, path: path, size: (info[.size] as? NSNumber)?.int64Value ?? 0,
                                              modified: modified,
                                              captured: CaptureDate.find(for: url, kind: kind, modified: modified),
                                              kind: kind))
                    }
                } catch let error as CancellationError {
                    throw error
                } catch {
                    problems.append(FileProblem(path: path, reason: error.localizedDescription))
                }
            }
        }
        try visit(card, "")
        return (files, problems)
    }

    /// One shot: a photo or video, plus any files with the same name beside it
    /// (such as the RAW and JPEG versions). Shots are returned in the order they were taken.
    static func shots(in files: [CardFile]) -> (shots: [[CardFile]], others: [CardFile]) {
        let groups = Dictionary(grouping: files) { ($0.path as NSString).deletingPathExtension.lowercased() }
        var shots: [(date: Date, path: String, files: [CardFile])] = []
        var others: [CardFile] = []
        for group in groups.values {
            let media = group.filter { $0.kind != .other }
            if let date = (media.filter { $0.kind != .audio }.map(\.captured).min() ?? media.map(\.captured).min()) {
                let sorted = group.sorted { $0.path < $1.path }
                shots.append((date, sorted[0].path, sorted))
            } else {
                others += group
            }
        }
        // Shots from the same instant fall back to the camera's own file order.
        shots.sort {
            $0.date != $1.date ? $0.date < $1.date
                : $0.path.compare($1.path, options: [.numeric, .caseInsensitive]) == .orderedAscending
        }
        return (shots.map(\.files), others.sorted { $0.path < $1.path })
    }
}
