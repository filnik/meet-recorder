// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetRecorderUI",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "MeetRecorderUI", targets: ["MeetRecorderUI"]),
        .executable(name: "render", targets: ["render"]),
    ],
    targets: [
        .target(name: "MeetRecorderUI", resources: [.process("Resources")]),
        .executableTarget(name: "render", dependencies: ["MeetRecorderUI"], resources: [.process("Resources")]),
        .testTarget(name: "MeetRecorderUITests", dependencies: ["MeetRecorderUI"]),
    ]
)
