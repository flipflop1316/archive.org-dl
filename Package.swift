// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ArchiveDL",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "ArchiveDL", targets: ["ArchiveDL"]),
    ],
    targets: [
        .executableTarget(
            name: "ArchiveDL",
            path: "Sources/ArchiveDL"
        ),
        .testTarget(
            name: "ArchiveDLTests",
            dependencies: ["ArchiveDL"],
            path: "Tests/ArchiveDLTests"
        ),
    ]
)
