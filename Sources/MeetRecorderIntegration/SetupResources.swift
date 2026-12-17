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

    func install(_ destination: URL) -> SetupCheck {
        let initial = status(destination)
        guard initial == .missing else { return initial }
        guard let source else { return .failed }
        let files = FileManager.default
        let parent = destination.deletingLastPathComponent()
        let stage = parent.appendingPathComponent(".call-notes-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: stage) }
        do {
            try files.createDirectory(at: parent, withIntermediateDirectories: true)
            try files.copyItem(at: source, to: stage)
            guard status(stage) == .ready else { return .failed }
            // Exclusive rename preserves even a dangling link created between checking and copying.
            let result = renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL))
            if result != 0 { return exists(destination) ? status(destination) : .failed }
            return status(destination)
        } catch { return .failed }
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
        speech = Model(name: "ggml-large-v3-turbo-q5_0.bin",
                       url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin")!,
                       minimumSize: 100_000_000)
        let defaultVAD = URL(string: "https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin")!
        vad = Model(name: "ggml-silero-v6.2.0.bin",
                    url: environment["CALL_NOTES_VAD_URL"].flatMap(URL.init(string:)) ?? defaultVAD,
                    minimumSize: 100_000)
        self.transfer = transfer
    }

    var speechIsReady: Bool { valid(folder.appendingPathComponent(speech.name), for: speech) }

    /// The speech model determines readiness. prepare.py can transcribe without the VAD model.
    func download(progress: @escaping @Sendable (String, Double?) -> Void) async throws -> Bool {
        try await fetch(speech, label: "Modello di trascrizione", progress: progress)
        do {
            try await fetch(vad, label: "Rilevamento della voce", progress: progress)
            return true
        } catch {
            try Task.checkCancellation()
            return false
        }
    }

    private func valid(_ file: URL, for model: Model) -> Bool {
        let values = try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        return values?.isRegularFile == true && (values?.fileSize ?? 0) >= model.minimumSize
    }

    private func fetch(_ model: Model, label: String, progress: @escaping @Sendable (String, Double?) -> Void) async throws {
        try Task.checkCancellation()
        let destination = folder.appendingPathComponent(model.name)
        guard !valid(destination, for: model) else { return }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = folder.appendingPathComponent(".\(model.name).\(UUID().uuidString).part")
        defer { try? files.removeItem(at: partial) }
        progress(label, nil)
        try await transfer(model.url, partial) { written, total in
            progress(label, total > 0 ? min(Double(written) / Double(total), 1) : nil)
        }
        try Task.checkCancellation()
        guard valid(partial, for: model) else { throw URLError(.cannotDecodeContentData) }
        // Both paths are in the cache directory, so readers only see the complete file.
        if !valid(destination, for: model), rename(partial.path, destination.path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard valid(destination, for: model) else { throw URLError(.cannotDecodeContentData) }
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
