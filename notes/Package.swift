// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetRecorderNotes",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "MeetRecorderNotes", targets: ["MeetRecorderNotes"])
    ],
    targets: [
        .target(name: "MeetRecorderNotes", resources: [.process("Resources")]),
        .executableTarget(name: "render", dependencies: ["MeetRecorderNotes"]),
        .executableTarget(name: "CallNotesEval", dependencies: ["MeetRecorderNotes"]),
        .testTarget(
            name: "MeetRecorderNotesTests", dependencies: ["MeetRecorderNotes"], resources: [.copy("Fixtures")]),
    ]
)
