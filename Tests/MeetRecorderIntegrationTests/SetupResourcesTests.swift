import Foundation
import MeetRecorderUI
import Testing
@testable import MeetRecorderIntegration

struct SetupResourcesTests {
    private func inTempDirectory<T>(_ body: (URL) async throws -> T) async throws -> T {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        return try await body(root)
    }

    private func writeModel(to file: URL, size: UInt64) throws {
        _ = FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: size)
    }

    @Test func downloadsBothModelsAndReportsMeasuredAndUnknownProgress() async throws {
        try await inTempDirectory { root in
            let (events, recorder) = AsyncStream<Double?>.makeStream()
            let cache = SetupModelCache(home: root, environment: [:]) { remote, local, progress in
                #expect(local.pathExtension == "part")
                progress(1, -1)
                progress(25, 100)
                try writeModel(to: local, size: remote.lastPathComponent.contains("silero") ? 100_000 : 100_000_000)
            }
            let vadReady = try await cache.download { _, fraction in recorder.yield(fraction) }
            #expect(vadReady)
            recorder.finish()
            var fractions: [Double?] = []
            for await fraction in events { fractions.append(fraction) }
            #expect(fractions == [nil, nil, 0.25, nil, nil, 0.25])
            #expect(cache.speechIsReady)
            let names = try FileManager.default.contentsOfDirectory(atPath: cache.folder.path)
            #expect(Set(names) == [cache.speech.name, cache.vad.name])
        }
    }

    @Test func cancellationDiscardsPartialFile() async throws {
        try await inTempDirectory { root in
            let (events, started) = AsyncStream<Void>.makeStream()
            let cache = SetupModelCache(home: root, environment: [:]) { _, local, _ in
                try writeModel(to: local, size: 100)
                started.yield(())
                try await Task.sleep(for: .seconds(15))
            }
            let download = Task { try await cache.download { _, _ in } }
            var iterator = events.makeAsyncIterator()
            _ = await iterator.next()
            download.cancel()
            await #expect(throws: CancellationError.self) { try await download.value }
            #expect(!cache.speechIsReady)
            let checked1 = try FileManager.default.contentsOfDirectory(atPath: cache.folder.path).isEmpty
            #expect(checked1)
            started.finish()
        }
    }

    @Test func offlineAndIncompleteDownloadsLeaveNoModel() async throws {
        try await inTempDirectory { root in
            let offline = SetupModelCache(home: root, environment: [:]) { _, _, _ in throw URLError(.notConnectedToInternet) }
            await #expect(throws: URLError(.notConnectedToInternet)) { try await offline.download { _, _ in } }
            let truncated = SetupModelCache(home: root, environment: [:]) { _, local, _ in try writeModel(to: local, size: 99) }
            await #expect(throws: URLError(.cannotDecodeContentData)) { try await truncated.download { _, _ in } }
            #expect(!truncated.speechIsReady)
            let checked2 = try FileManager.default.contentsOfDirectory(atPath: truncated.folder.path).isEmpty
            #expect(checked2)
        }
    }

    @Test func cachedModelsAvoidTransfers() async throws {
        try await inTempDirectory { root in
            let cache = SetupModelCache(home: root, environment: [:]) { _, _, _ in
                Issue.record("Unexpected download for a cached model")
            }
            try FileManager.default.createDirectory(at: cache.folder, withIntermediateDirectories: true)
            try writeModel(to: cache.folder.appendingPathComponent(cache.speech.name), size: 100_000_000)
            try writeModel(to: cache.folder.appendingPathComponent(cache.vad.name), size: 100_000)
            #expect(cache.speechIsReady)
            let vadReady = try await cache.download { _, _ in }
            #expect(vadReady)
        }
    }

    @Test func vadFailureLeavesSpeechReady() async throws {
        try await inTempDirectory { root in
            let cache = SetupModelCache(home: root, environment: [:]) { remote, local, _ in
                if remote.lastPathComponent.contains("silero") { throw URLError(.notConnectedToInternet) }
                try writeModel(to: local, size: 100_000_000)
            }
            let vadReady = try await cache.download { _, _ in }
            #expect(!vadReady)
            #expect(cache.speechIsReady)
        }
    }

    @Test func installsOnlyInSpecifiedAccountAndKeepsExistingContent() async throws {
        try await inTempDirectory { root in
            let source = try makeSkill(in: root)
            let skill = SetupSkill(source: source, home: root)
            let alternate = root.appendingPathComponent(".claude-work")
            let destination = skill.destination(account: alternate.path)
            #expect(destination.path == alternate.appendingPathComponent("skills/call-notes").path)
            #expect(skill.status(destination) == .missing)
            #expect(skill.install(destination) == .ready)
            let marker = destination.appendingPathComponent("SKILL.md")
            try Data("local edit".utf8).write(to: marker)
            #expect(skill.install(destination) == .ready)
            let checked3 = try String(contentsOf: marker, encoding: .utf8) == "local edit"
            #expect(checked3)
            #expect(skill.status(skill.destination(account: nil)) == .missing)
        }
    }

    @Test func validAndBrokenLinksArePreserved() async throws {
        try await inTempDirectory { root in
            let files = FileManager.default
            let source = try makeSkill(in: root)
            let skill = SetupSkill(source: source, home: root)
            let valid = skill.destination(account: nil)
            let broken = skill.destination(account: root.appendingPathComponent(".claude-work").path)
            try files.createDirectory(at: valid.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.createDirectory(at: broken.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.createSymbolicLink(at: valid, withDestinationURL: source)
            let missing = root.appendingPathComponent("missing")
            try files.createSymbolicLink(at: broken, withDestinationURL: missing)
            #expect(skill.install(valid) == .ready)
            #expect(skill.install(broken) == .failed)
            let checked4 = try files.destinationOfSymbolicLink(atPath: valid.path) == source.path
            #expect(checked4)
            let checked5 = try files.destinationOfSymbolicLink(atPath: broken.path) == missing.path
            #expect(checked5)
        }
    }

    @Test func invalidExistingFolderIsPreserved() async throws {
        try await inTempDirectory { root in
            let skill = SetupSkill(source: try makeSkill(in: root), home: root)
            let destination = skill.destination(account: nil)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let invalid = destination.appendingPathComponent("SKILL.md")
            try Data("existing".utf8).write(to: invalid)
            #expect(skill.install(destination) == .failed)
            let checked6 = try String(contentsOf: invalid, encoding: .utf8) == "existing"
            #expect(checked6)
            let checked7 = try FileManager.default.contentsOfDirectory(atPath: destination.path) == ["SKILL.md"]
            #expect(checked7)
        }
    }

    private func makeSkill(in root: URL) throws -> URL {
        let source = root.appendingPathComponent("shipped")
        let files = ["SKILL.md", "notes.schema.json", "run.json", "references/rules.md",
                     "scripts/prepare.py", "scripts/verify_quotes.py", "scripts/place_notes.py"]
        for file in files {
            let item = source.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: item)
        }
        return source
    }
}
