import Foundation

/// The steps the UI shows, in order. `place` is the app's own copy of the drafts into the project.
public enum NotesPhase: Int, CaseIterable, Comparable, Sendable {
    case transcribe, speakers, write, verify, place

    public var title: String {
        switch self {
        case .transcribe: L10n.text("transcribing_audio")
        case .speakers: L10n.text("identifying_speakers")
        case .write: L10n.text("writing_minutes")
        case .verify: L10n.text("checking_quotes")
        case .place: L10n.text("saving_minutes_to_the_project")
        }
    }

    public static func < (a: NotesPhase, b: NotesPhase) -> Bool { a.rawValue < b.rawValue }
}

/// One progress line of `prepare.py`: `{"phase":…,"progress":0..1,"message":…}`, or `{"error":…}` as the last line.
public struct PrepareLine: Decodable, Sendable, Equatable {
    public var phase: String?
    public var progress: Double?
    public var message: String?
    public var error: String?

    public init(phase: String? = nil, progress: Double? = nil, message: String? = nil, error: String? = nil) {
        self.phase = phase
        self.progress = progress
        self.message = message
        self.error = error
    }

    public static func parse(_ line: String) -> PrepareLine? {
        guard let data = line.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PrepareLine.self, from: data)
    }
}

/// Maps the real events of the run to UI phases.
public enum PhaseMapper {
    public static func phase(forPrepare line: PrepareLine) -> NotesPhase? {
        switch line.phase {
        case "transcribe": .transcribe
        case "speakers", "done": .speakers
        default: nil
        }
    }

    /// The phase a tool call belongs to, or nil when it says nothing about progress (reading files, searching).
    public static func phase(for tool: ToolUse) -> NotesPhase? {
        let text = [tool.command, tool.filePath, tool.description].compactMap { $0 }.joined(separator: " ")
        if text.contains("verify_quotes") { return .verify }
        if text.contains("prepare.py") || text.contains("whisper") { return .transcribe }
        if ["Write", "Edit", "MultiEdit"].contains(tool.name) || text.contains("codex") { return .write }
        return nil
    }
}

/// Moves only forward: a late `Read` or a no-op re-run of an earlier step never moves the UI back.
public struct PhaseTracker: Sendable, Equatable {
    public private(set) var current: NotesPhase

    public init(_ start: NotesPhase) { current = start }

    @discardableResult
    public mutating func advance(to phase: NotesPhase?) -> Bool {
        guard let phase, phase > current else { return false }
        current = phase
        return true
    }
}
