import Darwin
import Foundation
import MeetRecorderNotes
import MeetRecorderUI

struct SetupSkill: Sendable {
    let source: URL?
    let home: URL

    func destination(account: String?) -> URL {
        let config = account.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? home.appendingPathComponent(".claude", isDirectory: true)
        return config.appendingPathComponent("skills/call-notes", isDirectory: true)
    }

    private func exists(_ url: URL) -> Bool {
        let files = FileManager.default
        return files.fileExists(atPath: url.path) || (try? files.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    func status(_ url: URL) -> SetupCheck {
        guard exists(url) else { return .missing }
        let required = ["SKILL.md", "notes.schema.json", "run.json", "references/rules.md",
                        "scripts/prepare.py", "scripts/verify_quotes.py", "scripts/place_notes.py"]
        let valid = required.allSatisfy { name in
            let file = url.appendingPathComponent(name).resolvingSymlinksInPath()
            let metadata = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            return metadata?.isRegularFile == true && (metadata?.fileSize ?? 0) > 0
                && FileManager.default.isReadableFile(atPath: file.path)
        }
        return valid ? .ready : .failed
    }

    func install(_ destination: URL) throws -> SetupCheck {
        let initial = status(destination)
        guard initial == .missing else { return initial }
        guard let source else { throw CocoaError(.fileNoSuchFile) }
        let files = FileManager.default
        let parent = destination.deletingLastPathComponent()
        let stage = parent.appendingPathComponent(".call-notes-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: stage) }
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        try files.copyItem(at: source, to: stage)
        guard status(stage) == .ready else { throw CocoaError(.fileReadCorruptFile) }
        // Exclusive rename preserves even a dangling link created between checking and copying.
        if renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL)) != 0 {
            let error = errno
            if exists(destination) { return status(destination) }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(error))
        }
        return status(destination)
    }
}

struct SetupModelCache: Sendable {
    struct Model: Sendable {
        let name: String
        let url: URL
        let minimumSize: Int
    }

    typealias Progress = @Sendable (Int64, Int64) -> Void
    typealias Transfer = @Sendable (URL, URL, @escaping Progress) async throws -> Void

    let folder: URL
    let speech: Model
    let vad: Model
    let transfer: Transfer

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        transfer: @escaping Transfer = SetupModelCache.urlSessionTransfer
    ) {
        folder = environment["CALL_NOTES_MODELS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".cache/whisper.cpp/models", isDirectory: true)
        speech = Model(name: SetupDownloadState.speechFile,
                       url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin")!,
                       minimumSize: 100_000_000)
        let defaultVAD = URL(string: "https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin")!
        vad = Model(name: SetupDownloadState.vadFile,
                    url: environment["CALL_NOTES_VAD_URL"].flatMap(URL.init(string:)) ?? defaultVAD,
                    minimumSize: 100_000)
        self.transfer = transfer
    }

    var speechIsReady: Bool { valid(folder.appendingPathComponent(speech.name), for: speech) }
    var vadIsReady: Bool { valid(folder.appendingPathComponent(vad.name), for: vad) }

    /// Keep new files staged until the download finishes so cancellation can discard the whole transfer.
    @MainActor func download(progress: @escaping @Sendable (SetupDownloadProgress) -> Void) async throws -> Bool {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lock = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard lock >= 0 else { throw Self.posixError() }
        defer { close(lock) }
        // The directory lock survives suspension and is released even if this process exits.
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            if errno == EINTR { continue }
            guard errno == EWOULDBLOCK else { throw Self.posixError() }
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        removeStalePartFiles()
        let speechPartial = try await fetch(speech, progress: progress)
        defer { if let speechPartial { try? FileManager.default.removeItem(at: speechPartial) } }
        let vadPartial = try? await fetch(vad, progress: progress)
        defer { if let vadPartial { try? FileManager.default.removeItem(at: vadPartial) } }
        try Task.checkCancellation()
        try publish(speechPartial, for: speech)
        try? publish(vadPartial, for: vad)
        return vadIsReady
    }

    private func removeStalePartFiles() {
        let files = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let entries = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        for entry in entries where entry.pathExtension == "part" {
            let name = entry.deletingPathExtension().lastPathComponent
            guard let prefix = [".\(speech.name).", ".\(vad.name)."].first(where: { name.hasPrefix($0) }),
                  UUID(uuidString: String(name.dropFirst(prefix.count))) != nil,
                  let values = try? entry.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink == false else { continue }
            try? files.removeItem(at: entry)
        }
    }

    private func valid(_ file: URL, for model: Model) -> Bool {
        let values = try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        return values?.isRegularFile == true && (values?.fileSize ?? 0) >= model.minimumSize
    }

    private func fetch(
        _ model: Model, progress: @escaping @Sendable (SetupDownloadProgress) -> Void
    ) async throws -> URL? {
        try Task.checkCancellation()
        let destination = folder.appendingPathComponent(model.name)
        guard !valid(destination, for: model) else { return nil }
        let files = FileManager.default
        let partial = folder.appendingPathComponent(".\(model.name).\(UUID().uuidString).part")
        do {
            progress(SetupDownloadProgress(name: model.name))
            try await transfer(model.url, partial) { written, total in
                progress(SetupDownloadProgress(name: model.name, written: written, total: total))
            }
            try Task.checkCancellation()
            guard valid(partial, for: model) else { throw URLError(.cannotDecodeContentData) }
            return partial
        } catch {
            try? files.removeItem(at: partial)
            throw error
        }
    }

    private func publish(_ partial: URL?, for model: Model) throws {
        let destination = folder.appendingPathComponent(model.name)
        if let partial, !valid(destination, for: model), rename(partial.path, destination.path) != 0 {
            throw Self.posixError()
        }
        guard valid(destination, for: model) else { throw URLError(.cannotDecodeContentData) }
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    static func urlSessionTransfer(_ remote: URL, _ local: URL, _ progress: @escaping Progress) async throws {
        let (events, continuation) = AsyncThrowingStream<Void, Error>.makeStream()
        let delegate = ModelTransfer(local: local, progress: progress, continuation: continuation)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try Task.checkCancellation()
        // Keep listening after the caller cancels until URLSession has finished touching the staging file.
        let completion = Task { for try await _ in events {} }
        session.downloadTask(with: remote).resume()
        try await withTaskCancellationHandler {
            try await completion.value
            try Task.checkCancellation()
        } onCancel: { session.invalidateAndCancel() }
    }
}

private final class ModelTransfer: NSObject, URLSessionDownloadDelegate {
    let local: URL
    let progress: SetupModelCache.Progress
    let continuation: AsyncThrowingStream<Void, Error>.Continuation

    init(local: URL, progress: @escaping SetupModelCache.Progress, continuation: AsyncThrowingStream<Void, Error>.Continuation) {
        self.local = local
        self.progress = progress
        self.continuation = continuation
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let response = downloadTask.response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            continuation.finish(throwing: URLError(.badServerResponse))
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: local)
        } catch { continuation.finish(throwing: error) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        continuation.finish(throwing: error)
    }
}
