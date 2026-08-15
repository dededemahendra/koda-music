// swift-tools-version: 6.1
import PackageDescription

// Swift 5 language mode is deliberate for now. AVFoundation's metadata types and
// AVAudioEngine's node graph are non-Sendable, and strict concurrency turns every
// cross-actor touch of them into a hard error. The probes showed each one is
// solvable; doing all of them at once across eight modules is not worth it yet.
// Revisit once the module boundaries have settled.
let mode: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "KodaMusic",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Koda", targets: ["Koda"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0")
    ],
    targets: [
        .target(name: "KodaCore", swiftSettings: mode),

        .target(name: "KodaMetadata", dependencies: ["KodaCore"], swiftSettings: mode),

        .target(
            name: "KodaLibrary",
            dependencies: ["KodaCore", .product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: mode
        ),

        .target(name: "KodaArtwork", dependencies: ["KodaCore"], swiftSettings: mode),

        .target(
            name: "KodaScanner",
            dependencies: ["KodaCore", "KodaMetadata", "KodaLibrary", "KodaArtwork"],
            swiftSettings: mode
        ),

        .target(name: "KodaAudio", dependencies: ["KodaCore"], swiftSettings: mode),

        .target(name: "KodaSystem", dependencies: ["KodaCore"], swiftSettings: mode),

        .target(
            name: "KodaUI",
            dependencies: ["KodaCore", "KodaLibrary", "KodaArtwork", "KodaAudio", "KodaScanner", "KodaSystem"],
            swiftSettings: mode
        ),

        .executableTarget(name: "Koda", dependencies: ["KodaUI"], swiftSettings: mode),

        .testTarget(
            name: "KodaTests",
            // GRDB is here (not just transitively via KodaLibrary) so migration tests can
            // drive DatabaseQueue directly: simulating "a database created by the previous
            // schema version" means migrating only partway with the real migrator.
            dependencies: ["KodaCore", "KodaMetadata", "KodaLibrary", "KodaAudio", "KodaUI",
                           .product(name: "GRDB", package: "GRDB.swift")],
            // Read with #filePath rather than Bundle.module, so they are excluded from the
            // build rather than declared as resources. Without this SwiftPM warns about
            // eight unhandled files and the build is no longer warning-free.
            exclude: ["Fixtures/gapless"],
            swiftSettings: mode
        ),
    ]
)
