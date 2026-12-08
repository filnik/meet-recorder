// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetRecorder",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "MeetRecorder", targets: ["MeetRecorder"])
    ],
    targets: [
        .target(name: "MeetRecorderCore"),
        .executableTarget(name: "MeetRecorder", dependencies: ["MeetRecorderCore"]),
        .testTarget(name: "MeetRecorderCoreTests", dependencies: ["MeetRecorderCore"]),
    ]
)
