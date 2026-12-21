import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

/// Works out when a photo or video was shot.
///
/// Photos store the camera's clock time with no time zone. Memory cards store file dates
/// the same way, so both are read as local time, which keeps them in the right order.
enum CaptureDate {
    static func find(for url: URL, kind: FileKind, modified: Date) -> Date {
        switch kind {
        case .photo:
            return exifDate(url) ?? modified
        case .video:
            guard let stored = movieDate(url) else { return modified }
            return resolveMovieDate(stored, modified: modified)
        case .audio, .other:
            return modified
        }
    }

    // MARK: Photos

    static func exifDate(_ url: URL) -> Date? {
        if let source = ByteSource(url), let date = exifDate(source) { return date }
        #if canImport(ImageIO)
        // Formats with their own layout, such as HEIC, CR3 and RAF.
        guard let image = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        return parseExif(text, fraction: exif[kCGImagePropertyExifSubsecTimeOriginal] as? String)
        #else
        return nil
        #endif
    }

    private static func exifDate(_ source: ByteSource) -> Date? {
        guard let start = source.bytes(0, 4) else { return nil }
        if start[0] == 0xFF, start[1] == 0xD8 {
            var offset: UInt64 = 2
            while let head = source.bytes(offset, 4), head[0] == 0xFF, head[1] != 0xDA {
                let length = UInt64(head[2]) << 8 | UInt64(head[3])
                guard length >= 2 else { return nil }
                if head[1] == 0xE1, source.bytes(offset + 4, 6) == Array("Exif\0\0".utf8) {
                    return tiffDate(source, base: offset + 10)
                }
                offset += 2 + length
            }
            return nil
        }
        // Most RAW formats (ARW, CR2, NEF, DNG, ORF, RW2) are TIFF files inside.
        let mark = Array(start[0..<2])
        return mark == Array("II".utf8) || mark == Array("MM".utf8) ? tiffDate(source, base: 0) : nil
    }

    private static func tiffDate(_ source: ByteSource, base: UInt64) -> Date? {
        guard let head = source.bytes(base, 8) else { return nil }
        let little = head[0] == 0x49

        func number(_ bytes: [UInt8]) -> UInt64 {
            (little ? bytes.reversed() : bytes).reduce(0) { $0 << 8 | UInt64($1) }
        }
        func directory(_ offset: UInt64) -> [UInt64: [UInt8]] {
            guard let count = source.bytes(base + offset, 2).map(number), count < 1000,
                  let raw = source.bytes(base + offset + 2, Int(count) * 12) else { return [:] }
            var entries: [UInt64: [UInt8]] = [:]
            for start in stride(from: 0, to: raw.count, by: 12) {
                entries[number(Array(raw[start..<start + 2]))] = Array(raw[start..<start + 12])
            }
            return entries
        }
        func text(_ entry: [UInt8]?) -> String? {
            guard let entry else { return nil }
            let count = number(Array(entry[4..<8]))
            guard count > 0, count < 200 else { return nil }
            let bytes = count <= 4 ? Array(entry[8..<8 + Int(count)])
                                   : source.bytes(base + number(Array(entry[8..<12])), Int(count))
            return bytes.map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }

        let main = directory(number(Array(head[4..<8])))
        if let pointer = main[0x8769] {
            let exif = directory(number(Array(pointer[8..<12])))
            if let original = text(exif[0x9003]), let date = parseExif(original, fraction: text(exif[0x9291])) {
                return date
            }
        }
        return text(main[0x0132]).flatMap { parseExif($0, fraction: nil) }
    }

    static func parseExif(_ text: String, fraction: String?) -> Date? {
        let parts = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard parts.count >= 6, parts[0] >= 1990, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                            hour: parts[3], minute: parts[4], second: parts[5])) else { return nil }
        let digits = (fraction ?? "").filter(\.isNumber)
        return date.addingTimeInterval(Double("0." + digits) ?? 0)
    }

    // MARK: Videos

    /// Reads the creation time from an MP4 or MOV file, taken as UTC.
    static func movieDate(_ url: URL) -> Date? {
        guard let source = ByteSource(url), let moov = box("moov", in: source, from: 0, to: source.size),
              let mvhd = box("mvhd", in: source, from: moov.lowerBound, to: moov.upperBound),
              let version = source.bytes(mvhd.lowerBound, 1)?.first,
              let raw = source.bytes(mvhd.lowerBound + 4, version == 1 ? 8 : 4) else { return nil }
        let seconds = raw.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let date = Date(timeIntervalSince1970: Double(seconds) - 2_082_844_800) // counts from 1904
        return date.timeIntervalSince1970 > 631_152_000 ? date : nil // ignore unset clocks (before 1990)
    }

    private static func box(_ name: String, in source: ByteSource, from start: UInt64, to end: UInt64) -> Range<UInt64>? {
        var offset = start
        while offset < end, end - offset >= 8, let head = source.bytes(offset, 8) {
            var size = head[0..<4].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            var headerSize: UInt64 = 8
            if size == 1 {
                guard let long = source.bytes(offset + 8, 8) else { return nil }
                size = long.reduce(0) { $0 << 8 | UInt64($1) }
                headerSize = 16
            } else if size == 0 {
                size = end - offset
            }
            guard size >= headerSize, size <= end - offset else { return nil }
            if Array(head[4..<8]) == Array(name.utf8) { return offset + headerSize..<offset + size }
            offset += size
        }
        return nil
    }

    /// Some cameras store video times in UTC as they should, others store local time.
    /// The file's own date shows which one this camera did.
    static func resolveMovieDate(_ stored: Date, modified: Date, timeZone: TimeZone = .current) -> Date {
        let asLocal = stored.addingTimeInterval(-Double(timeZone.secondsFromGMT(for: stored)))
        let localIsCloser = abs(asLocal.timeIntervalSince(modified)) < abs(stored.timeIntervalSince(modified))
        return localIsCloser ? asLocal : stored
    }
}

/// Reads small pieces of a large file without loading all of it.
private final class ByteSource {
    private let descriptor: Int32
    let size: UInt64

    init?(_ url: URL) {
        descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { return nil }
        size = UInt64(max(0, lseek(descriptor, 0, SEEK_END)))
    }

    deinit { if descriptor >= 0 { close(descriptor) } }

    func bytes(_ offset: UInt64, _ count: Int) -> [UInt8]? {
        guard count > 0, offset <= size, UInt64(count) <= size - offset else { return nil }
        var result = [UInt8](repeating: 0, count: count)
        return pread(descriptor, &result, count, off_t(offset)) == count ? result : nil
    }
}
