import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// A published version of the app, as GitHub describes it.
public struct Release: Equatable, Sendable {
    public let build: Int
    public let download: URL
    let sha256: String

    static let assetName = "Card-Backup.zip"

    /// Reads GitHub's "latest release" answer. Tags look like `build-12`.
    public init(json: Data) throws {
        struct Answer: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL; let digest: String? }
            let tag_name: String
            let assets: [Asset]
        }
        let answer = try JSONDecoder().decode(Answer.self, from: json)
        guard answer.tag_name.hasPrefix("build-"), let build = Int(answer.tag_name.dropFirst(6)),
              let asset = answer.assets.first(where: { $0.name == Self.assetName }),
              let digest = asset.digest, digest.hasPrefix("sha256:") else {
            throw BackupError("The latest version isn't ready to download yet. Try again later.")
        }
        self.build = build
        download = asset.browser_download_url
        sha256 = String(digest.dropFirst(7)).lowercased()
    }

    /// Refuses a download that was cut short or changed on the way.
    public func check(_ file: Data) throws {
        let actual = SHA256.hash(data: file).map { String(format: "%02x", $0) }.joined()
        guard actual == sha256 else { throw BackupError("The update didn't download correctly. Nothing was changed.") }
    }
}
