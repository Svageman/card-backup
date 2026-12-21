import XCTest
@testable import BackupCore

final class BackupTests: XCTestCase {
    private var root: URL!, card: URL!, drive: URL!
    private let fm = FileManager.default
    private let day = Date(timeIntervalSince1970: 1_780_000_000)

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        card = root.appendingPathComponent("CARD"); drive = root.appendingPathComponent("DRIVE")
        for url in [card!, drive!] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
    }
    override func tearDown() { try? fm.removeItem(at: root) }

    private func put(_ path: String, _ text: String, at seconds: Double) throws {
        try put(path, Data(text.utf8), at: seconds)
    }
    private func put(_ path: String, _ data: Data, at seconds: Double) throws {
        let url = card.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        try fm.setAttributes([.modificationDate: day.addingTimeInterval(seconds)], ofItemAtPath: url.path)
    }
    @discardableResult
    private func backup(_ name: String = "Wedding", cancel: CancelFlag = CancelFlag(), free: Int64 = .max / 2,
                        progress: @escaping (BackupProgress) -> Void = { _ in }) throws -> BackupResult {
        let engine = try BackupEngine(card: card, destination: drive, projectName: name, cancel: cancel,
                                      freeSpace: { _ in free }, onProgress: progress)
        engine.updateInterval = 0
        return try engine.run()
    }
    private func stored(_ name: String = "Wedding") -> [String] {
        ((try? fm.contentsOfDirectory(atPath: drive.appendingPathComponent(name).path)) ?? [])
            .filter { $0.first?.isNumber == true }.sorted()
    }
    private func text(_ path: String) throws -> String {
        try String(contentsOf: drive.appendingPathComponent("Wedding/" + path), encoding: .utf8)
    }
    private func cardSnapshot() throws -> [String] {
        try fm.subpathsOfDirectory(atPath: card.path).sorted().map {
            let url = card.appendingPathComponent($0)
            let info = try fm.attributesOfItem(atPath: url.path)
            return "\($0) \(info[.modificationDate]!) \((try? Data(contentsOf: url))?.base64EncodedString() ?? "folder")"
        }
    }

    func testSortsByShotTimeAndNumbersFromOne() throws {
        try put("DCIM/100/DSC3.JPG", "c", at: 10)
        try put("DCIM/100/DSC1.JPG", "a", at: 30)
        try put("DCIM/101/C0001.MP4", "b", at: 20)
        let before = try cardSnapshot()
        let result = try backup()
        XCTAssertTrue(result.everythingMatches)
        XCTAssertEqual(stored(), ["0001_DSC3.JPG", "0002_C0001.MP4", "0003_DSC1.JPG"])
        XCTAssertEqual(try text("0003_DSC1.JPG"), "a")
        XCTAssertEqual(try cardSnapshot(), before, "the card must not change")
        XCTAssertTrue(try String(contentsOf: XCTUnwrap(result.report), encoding: .utf8).contains("ALL FILES MATCH"))
    }

    func testSameSecondUsesCameraOrder() throws {
        for n in [10, 9, 2] { try put("DCIM/100/IMG\(n).JPG", "\(n)", at: 0) }
        try backup()
        XCTAssertEqual(stored(), ["0001_IMG2.JPG", "0002_IMG9.JPG", "0003_IMG10.JPG"])
    }

    func testRawAndJpegShareNumber() throws {
        try put("DCIM/100/DSC1.ARW", "raw", at: 1); try put("DCIM/100/DSC1.JPG", "jpg", at: 2)
        try put("DCIM/100/DSC2.JPG", "next", at: 3)
        try backup()
        XCTAssertEqual(stored(), ["0001_DSC1.ARW", "0001_DSC1.JPG", "0002_DSC2.JPG"])
    }

    func testSecondRunSkipsAndCarriesOn() throws {
        try put("DCIM/100/DSC1.JPG", "one", at: 1)
        try backup()
        try put("DCIM/100/DSC2.JPG", "two", at: 2)
        let result = try backup()
        XCTAssertEqual([result.copied, result.alreadyBackedUp], [1, 1])
        XCTAssertTrue(result.everythingMatches)
        XCTAssertEqual(stored(), ["0001_DSC1.JPG", "0002_DSC2.JPG"])
    }

    func testDifferentCardWithSameNamesAndSizesIsNotSkipped() throws {
        try put("DCIM/100/DSC1.JPG", "aaa", at: 1); try backup()
        try put("DCIM/100/DSC1.JPG", "bbb", at: 1)
        XCTAssertEqual(try backup().copied, 1)
        XCTAssertEqual(try text("0001_DSC1.JPG"), "aaa")
        XCTAssertEqual(try text("0002_DSC1.JPG"), "bbb")
    }

    func testLateJpegJoinsItsRaw() throws {
        try put("DCIM/100/DSC1.ARW", "raw", at: 1); try put("DCIM/100/DSC2.ARW", "raw2", at: 2); try backup()
        try put("DCIM/100/DSC1.JPG", "jpg", at: 1); try backup()
        XCTAssertEqual(stored(), ["0001_DSC1.ARW", "0001_DSC1.JPG", "0002_DSC2.ARW"])
    }

    func testDeletedCopyComesBackAndEditedCopyIsKept() throws {
        try put("DCIM/100/DSC1.JPG", "one", at: 1); try put("DCIM/100/DSC2.JPG", "two", at: 2); try backup()
        try fm.removeItem(at: drive.appendingPathComponent("Wedding/0001_DSC1.JPG"))
        try "TWO".write(to: drive.appendingPathComponent("Wedding/0002_DSC2.JPG"), atomically: true, encoding: .utf8)
        XCTAssertTrue(try backup().everythingMatches)
        XCTAssertEqual(stored(), ["0001_DSC1.JPG", "0002_DSC2 (2).JPG", "0002_DSC2.JPG"])
        XCTAssertEqual(try text("0002_DSC2.JPG"), "TWO")
        XCTAssertEqual(try text("0002_DSC2 (2).JPG"), "two")
        XCTAssertEqual(try backup().copied, 0)
    }

    func testLostRecordIsRebuiltFromFiles() throws {
        try put("DCIM/100/DSC1.JPG", "one", at: 1); try backup()
        try fm.removeItem(at: drive.appendingPathComponent("Wedding/.cardbackup.json"))
        try put("DCIM/100/DSC2.JPG", "two", at: 2)
        let result = try backup()
        XCTAssertEqual([result.copied, result.alreadyBackedUp], [1, 1])
        XCTAssertEqual(stored(), ["0001_DSC1.JPG", "0002_DSC2.JPG"])
    }

    func testDamagedRecordStopsWithoutCopying() throws {
        try put("DCIM/100/DSC1.JPG", "one", at: 1); try backup()
        try "junk".write(to: drive.appendingPathComponent("Wedding/.cardbackup.json"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try backup())
        XCTAssertEqual(stored(), ["0001_DSC1.JPG"])
    }

    func testFullDriveStopsBeforeCopying() throws {
        try put("DCIM/100/DSC1.JPG", "one", at: 1)
        XCTAssertThrowsError(try backup(free: 50)) { XCTAssertTrue($0.localizedDescription.contains("enough space")) }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: drive.path), [])
    }

    func testCancelThenResumeKeepsNumbers() throws {
        for n in 1...4 { try put("DCIM/100/DSC\(n).JPG", Data(repeating: UInt8(n), count: 9_000_000), at: Double(n)) }
        let cancel = CancelFlag()
        let first = try backup(cancel: cancel) { if $0.stage == .copying && $0.filesDone == 1 { cancel.cancel() } }
        XCTAssertTrue(first.wasCancelled); XCTAssertFalse(first.everythingMatches)
        XCTAssertLessThan(stored().count, 4)
        XCTAssertFalse(fm.fileExists(atPath: drive.appendingPathComponent("Wedding/.cardbackup-partial").path))
        XCTAssertTrue(try backup().everythingMatches)
        XCTAssertEqual(stored(), (1...4).map { "000\($0)_DSC\($0).JPG" })
    }

    func testCardPulledOutIsReported() throws {
        for n in 1...3 { try put("DCIM/100/DSC\(n).JPG", Data(repeating: UInt8(n), count: 9_000_000), at: Double(n)) }
        let away = root.appendingPathComponent("AWAY")
        let result = try backup { if $0.stage == .copying && $0.filesDone == 1 { try? self.fm.moveItem(at: self.card, to: away) } }
        XCTAssertFalse(result.everythingMatches)
        XCTAssertTrue(result.problems.contains { $0.reason == "The card was disconnected" })
        try fm.moveItem(at: away, to: card)
        XCTAssertTrue(try backup().everythingMatches)
        XCTAssertEqual(stored().count, 3)
    }

    func testCameraSupportFilesAreKeptAndSystemFilesIgnored() throws {
        try put("PRIVATE/M4ROOT/MEDIAPRO.XML", "index", at: 1); try put("DCIM/100/DSC1.JPG", "one", at: 1)
        try put(".Trashes/x.JPG", "no", at: 1); try put("DCIM/100/._DSC1.JPG", "no", at: 1)
        XCTAssertEqual(try backup().copied, 2)
        XCTAssertEqual(try text("Other card files/PRIVATE/M4ROOT/MEDIAPRO.XML"), "index")
        XCTAssertEqual(try backup().alreadyBackedUp, 2)
    }

    func testEmptyCardIsNotCalledSafe() throws { XCTAssertFalse(try backup().everythingMatches) }

    func testRefusesToWriteToTheCard() throws {
        XCTAssertThrowsError(try BackupEngine(card: card, destination: card.appendingPathComponent(""), projectName: "x",
                                              cancel: CancelFlag(), onProgress: { _ in }))
    }

    func testProjectNames() throws {
        XCTAssertEqual(try BackupEngine.folderName(for: " Sam / Jo: 12.12 "), "Sam - Jo- 12.12")
        XCTAssertThrowsError(try BackupEngine.folderName(for: " .. "))
    }

    func testRealPhotoAndVideoDates() throws {
        let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Samples")
        let expected = try XCTUnwrap(CaptureDate.parseExif("2026:03:04 05:06:07", fraction: "25"))
        for name in ["a.jpg", "le.tif", "be.tif"] {
            XCTAssertEqual(CaptureDate.exifDate(samples.appendingPathComponent(name)), expected, name)
        }
        let movie = ISO8601DateFormatter().date(from: "2026-03-04T05:06:07Z")
        XCTAssertEqual(CaptureDate.movieDate(samples.appendingPathComponent("v.mp4")), movie)
        XCTAssertEqual(CaptureDate.movieDate(samples.appendingPathComponent("v.mov")), movie)
    }

    func testVideoClockInLocalTimeOrUTC() {
        let zone = TimeZone(secondsFromGMT: 11 * 3600)!
        let real = day, wrong = day.addingTimeInterval(11 * 3600)
        XCTAssertEqual(CaptureDate.resolveMovieDate(real, modified: day.addingTimeInterval(60), timeZone: zone), real)
        XCTAssertEqual(CaptureDate.resolveMovieDate(wrong, modified: day.addingTimeInterval(60), timeZone: zone), real)
    }

    func testBrokenMediaFallsBackToFileDate() throws {
        for (i, head) in [[0xFF, 0xD8, 0xFF, 0xE1, 0, 0], [0x49, 0x49, 42, 0, 255, 255, 255, 255], [0x4D]].enumerated() {
            try put("DCIM/100/X\(i).JPG", Data(head.map { UInt8($0) }), at: Double(i))
        }
        try put("DCIM/100/V.MP4", Data([0, 0, 0, 1] + Array("moov".utf8) + [UInt8](repeating: 255, count: 12)), at: 9)
        XCTAssertTrue(try backup().everythingMatches)
        XCTAssertEqual(stored().last, "0004_V.MP4")
    }
}
