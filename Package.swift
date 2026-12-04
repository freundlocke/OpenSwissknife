// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenSwissknife",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "OpenSwissknife",
            path: "Sources/OpenSwissknife",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("EventKit"),
            ]
        ),
    ]
)
