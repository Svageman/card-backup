// swift-tools-version:5.9
import PackageDescription

// The Mac app uses Apple's built-in CryptoKit. Linux is only used for running the
// tests, and needs the open-source version of the same library.
#if os(Linux)
let packages: [Package.Dependency] = [.package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0")]
let coreDependencies: [Target.Dependency] = [.product(name: "Crypto", package: "swift-crypto")]
#else
let packages: [Package.Dependency] = []
let coreDependencies: [Target.Dependency] = []
#endif

var targets: [Target] = [
    .target(name: "BackupCore", dependencies: coreDependencies),
    .testTarget(name: "BackupCoreTests", dependencies: ["BackupCore"], exclude: ["Samples"]),
]
#if os(macOS)
targets.append(.executableTarget(name: "CardBackup", dependencies: ["BackupCore"]))
#endif

let package = Package(
    name: "CardBackup",
    platforms: [.macOS(.v14)],
    dependencies: packages,
    targets: targets
)
