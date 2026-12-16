import Foundation
import os

/// One JSON line per event in `~/Library/Logs/MeetRecorder/<yyyy-MM-dd>.jsonl`, so the open questions (titles, Chrome's
/// audio state, frame status, MB per hour, CPU) are answered by reading the log after a real call.
public final class EventLog: @unchecked Sendable {
    public static let shared = EventLog(directory: Settings.logDirectory)

    private let directory: URL
    private let lock = NSLock()
    private var handle: FileHandle?
    private var day = ""
    private var lastByKind: [String: String] = [:]
    private let logger = Logger(subsystem: "dev.neednerd.meetrecorder", category: "events")

    public init(directory: URL) {
        self.directory = directory
    }

    public func emit(_ event: String, _ payload: [String: Any] = [:]) {
        let now = Date()
        var line = payload
        line["ev"] = event
        line["ts"] = JSON.iso(now)
        let text = JSON.line(line)
        lock.lock()
        defer { lock.unlock() }
        write(text, now: now)
        logger.log("\(text, privacy: .public)")
    }

    /// Writes only when the payload differs from the last one of the same kind. Returns whether it wrote.
    @discardableResult
    public func emitIfChanged(_ event: String, _ payload: [String: Any]) -> Bool {
        let key = JSON.line(payload)
        lock.lock()
        let same = lastByKind[event] == key
        if !same { lastByKind[event] = key }
        lock.unlock()
        if !same { emit(event, payload) }
        return !same
    }

    private func write(_ text: String, now: Date) {
        let today = CallFolder.dayString(now)
        if today != day || handle == nil {
            try? handle?.close()
            handle = nil
            day = today
            let url = directory.appendingPathComponent("\(today).jsonl")
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            handle = try? FileHandle(forWritingTo: url)
            _ = try? handle?.seekToEnd()
        }
        try? handle?.write(contentsOf: Data((text + "\n").utf8))
    }
}

extension Error {
    public var logInfo: [String: Any] {
        let error = self as NSError
        return ["domain": error.domain, "code": error.code, "desc": error.localizedDescription]
    }
}
