// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "RecAnalytiX",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "RecAnalytiX", targets: ["RecAnalytiX"])
    ],
    targets: [
        .executableTarget(
            name: "RecAnalytiX",
            path: "app",
            linkerSettings: [
                .unsafeFlags([
                    "-L", "core/target/release",
                    "-lrecanalyx",
                    "-framework", "AppKit",
                    "-framework", "AVFoundation",
                    "-framework", "CoreMedia",
                    "-framework", "Security",
                    "-framework", "UniformTypeIdentifiers",
                ])
            ]
        ),
        .testTarget(
            name: "RecAnalytiXTests",
            dependencies: ["RecAnalytiX"],
            path: "tests/swift",
            linkerSettings: [
                .unsafeFlags([
                    "-L", "core/target/release",
                    "-lrecanalyx"
                ])
            ]
        )
    ]
)
