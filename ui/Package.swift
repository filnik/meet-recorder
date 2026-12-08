// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetRecorderUI",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "MeetRecorderUI", targets: ["MeetRecorderUI"]),
        .executable(name: "render", targets: ["render"]),
    ],
    targets: [
        .target(name: "MeetRecorderUI"),
        .executableTarget(name: "render", dependencies: ["MeetRecorderUI"]),
        .testTarget(name: "MeetRecorderUITests", dependencies: ["MeetRecorderUI"]),
    ]
)
