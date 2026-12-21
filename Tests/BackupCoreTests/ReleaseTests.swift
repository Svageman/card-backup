import XCTest
@testable import BackupCore

final class ReleaseTests: XCTestCase {
    private func json(tag: String = "build-12", digest: String = "\"sha256:BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD\"") -> Data {
        Data("""
        {"tag_name": "\(tag)", "other": 1, "assets": [
          {"name": "notes.txt", "browser_download_url": "https://example.com/n", "digest": null},
          {"name": "Card-Backup.zip", "browser_download_url": "https://example.com/a.zip", "digest": \(digest)}]}
        """.utf8)
    }

    func testReadsAReleaseAndChecksTheDownload() throws {
        let release = try Release(json: json())
        XCTAssertEqual(release.build, 12)
        XCTAssertEqual(release.download.absoluteString, "https://example.com/a.zip")
        XCTAssertNoThrow(try release.check(Data("abc".utf8)))
        XCTAssertThrowsError(try release.check(Data("abd".utf8)))
    }

    func testRefusesUnexpectedReleases() {
        XCTAssertThrowsError(try Release(json: json(tag: "test-pictures")))
        XCTAssertThrowsError(try Release(json: json(digest: "null")))
        XCTAssertThrowsError(try Release(json: Data("{}".utf8)))
    }
}
