import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

public struct BackupError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Lets the window's Cancel button stop work that is running in the background.
public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func check() throws { if isCancelled { throw CancellationError() } }
}

enum FileIO {
    private static let chunkSize = 4 * 1024 * 1024

    private static func systemError(_ action: String) -> BackupError {
        BackupError("\(action): \(String(cString: strerror(errno)))")
    }

    /// Asks macOS to skip its memory cache, so checks read what is really on the disk.
    private static func bypassCache(_ descriptor: Int32) {
        #if os(macOS)
        _ = fcntl(descriptor, F_NOCACHE, 1)
        #endif
    }

    /// Reads a file from start to end and returns its fingerprint and length.
    /// The file is opened for reading only.
    private static func read(_ url: URL, cancel: CancelFlag, progress: (Int64) -> Void,
                             each: (UnsafeRawBufferPointer) throws -> Void) throws -> (hash: String, size: Int64) {
        let input = open(url.path, O_RDONLY)
        guard input >= 0 else { throw systemError("Couldn't open the file") }
        defer { close(input) }
        bypassCache(input)

        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunkSize, alignment: 16384)
        defer { buffer.deallocate() }
        var hasher = SHA256()
        var total: Int64 = 0
        while true {
            try cancel.check()
            #if canImport(Darwin)
            let count = Darwin.read(input, buffer.baseAddress!, chunkSize)
            #else
            let count = Glibc.read(input, buffer.baseAddress!, chunkSize)
            #endif
            if count < 0 {
                if errno == EINTR { continue }
                throw systemError("Couldn't read the file")
            }
            if count == 0 { break }
            let chunk = UnsafeRawBufferPointer(rebasing: buffer[0..<count])
            hasher.update(bufferPointer: chunk)
            try each(chunk)
            total += Int64(count)
            progress(Int64(count))
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), total)
    }

    static func hash(_ url: URL, cancel: CancelFlag, progress: (Int64) -> Void = { _ in }) throws -> String {
        try read(url, cancel: cancel, progress: progress) { _ in }.hash
    }

    /// Copies to a temporary file, reads that copy back, and only gives it its real
    /// name once it matches. An existing file is never replaced.
    static func copyAndVerify(from source: URL, to target: URL, expectedSize: Int64, modified: Date,
                              cancel: CancelFlag, progress: (Int64) -> Void) throws -> String {
        let folder = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = folder.appendingPathComponent(".cardbackup-partial")
        defer { unlink(partial.path) }

        let output = open(partial.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard output >= 0 else { throw systemError("Couldn't write to the drive") }
        var isOpen = true
        defer { if isOpen { close(output) } }

        let original = try read(source, cancel: cancel, progress: progress) { chunk in
            var written = 0
            while written < chunk.count {
                let count = write(output, chunk.baseAddress! + written, chunk.count - written)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw systemError("Couldn't write to the drive")
                }
                written += count
            }
        }
        guard original.size == expectedSize else {
            throw BackupError("The file on the card changed size while it was being read")
        }
        guard fsync(output) == 0 else { throw systemError("Couldn't finish writing to the drive") }
        isOpen = false
        guard close(output) == 0 else { throw systemError("Couldn't finish writing to the drive") }

        let copy = try read(partial, cancel: cancel, progress: progress) { _ in }
        guard copy.hash == original.hash else { throw BackupError("The copy did not match the card") }

        try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: partial.path)
        try FileManager.default.moveItem(at: partial, to: target)
        return original.hash
    }
}
