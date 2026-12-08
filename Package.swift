// swift-tools-version: 6.0
import PackageDescription

let ui = Target.Dependency.product(name: "MeetRecorderUI", package: "ui")
let notes = Target.Dependency.product(name: "MeetRecorderNotes", package: "notes")

let package = Package(
    name: "MeetRecorder",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "MeetRecorder", targets: ["MeetRecorder"])
    ],
    dependencies: [
        .package(path: "ui"),
        .package(path: "notes"),
    ],
    targets: [
        .target(name: "MeetRecorderCore"),
        .target(name: "MeetRecorderIntegration", dependencies: ["MeetRecorderCore", ui, notes]),
        .executableTarget(name: "MeetRecorder", dependencies: ["MeetRecorderCore", "MeetRecorderIntegration", ui, notes]),
        .testTarget(name: "MeetRecorderCoreTests", dependencies: ["MeetRecorderCore"]),
        .testTarget(name: "MeetRecorderIntegrationTests", dependencies: ["MeetRecorderIntegration", "MeetRecorderCore", ui, notes]),
    ]
)
