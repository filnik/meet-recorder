// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetRecorderNotes",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "MeetRecorderNotes", targets: ["MeetRecorderNotes"])
    ],
    targets: [
        .target(name: "MeetRecorderNotes"),
        .executableTarget(name: "render", dependencies: ["MeetRecorderNotes"]),
        .testTarget(
            name: "MeetRecorderNotesTests", dependencies: ["MeetRecorderNotes"], resources: [.copy("Fixtures")]),
    ]
)
