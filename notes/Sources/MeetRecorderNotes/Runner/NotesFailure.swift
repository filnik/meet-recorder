import Foundation

/// Why a run stopped. Every failure carries the raw log for "Mostra log".
public struct NotesFailure: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case usageLimit(resetsAt: Date?)
        /// The binary is missing or the account is not logged in.
        case claudeNotFound
        case codexNotFound, codexLogin, codexIsolation
        case alreadyWriting(NotesRunMode)
        /// The transcript is ready, the minute failed: "Riprova la minuta" re-runs phase 2 only.
        case minuteFailed
        /// The app's own check found quotes of the drafts that are not in the transcript (how many; 0 when unknown).
        case quotesFailed(Int)
        /// The drafts passed the check but place_notes.py did not put them in the project, with its reason.
        case placementFailed(String)
        case interrupted
        case transcriptionFailed(String)
        /// The project folder was moved or deleted since "Fai le note".
        case projectFolderMissing(String)
    }

    public var kind: Kind
    /// The phase that was running when it stopped.
    public var phase: NotesPhase
    public var transcriptReady: Bool
    public var logURL: URL
    public var engine: NotesEngine

    public init(kind: Kind, phase: NotesPhase, transcriptReady: Bool, logURL: URL, engine: NotesEngine = .claude) {
        self.kind = kind
        self.phase = phase
        self.transcriptReady = transcriptReady
        self.logURL = logURL
        self.engine = engine
    }

    public func message(accountName: String, now: Date = Date()) -> String {
        switch kind {
        case .usageLimit(let resetsAt):
            guard let resetsAt else { return L10n.format("limit_reached", engine.name) }
            return L10n.format("retry_after_limit", engine.name, NotesFormat.resetTime(resetsAt, now: now))
        case .claudeNotFound:
            return L10n.text("claude_code_not_found")
        case .codexNotFound:
            return L10n.text("codex_cli_not_found")
        case .codexLogin:
            return L10n.text("codex_sign_in_required")
        case .codexIsolation:
            return L10n.text("codex_isolation_unavailable")
        case .alreadyWriting:
            return L10n.text("notes_already_being_written")
        case .minuteFailed:
            return L10n.text("minutes_failed")
        case .quotesFailed:
            return L10n.text("quotes_failed")
        case .placementFailed:
            return L10n.text("placement_failed")
        case .interrupted:
            let saved = transcriptReady ? L10n.text("the_transcript_is_saved") : ""
            return L10n.format("notes_interrupted_during", phase.title, saved)
        case .transcriptionFailed:
            return L10n.text("transcription_failed")
        case .projectFolderMissing:
            return L10n.text("project_folder_not_found")
        }
    }

    public func detail(accountName: String) -> String? {
        switch kind {
        case .claudeNotFound:
            L10n.format("the_claude_command_is_missing_or", accountName)
        case .codexNotFound:
            L10n.text("install_codex_cli_for_this_project")
        case .codexLogin:
            L10n.format("sign_in_to_in_iterm_then", accountName)
        case .alreadyWriting:
            L10n.text("wait_for_the_other_notes_run")
        case .transcriptionFailed(let reason):
            if reason == "Manca \(CallFile.request)" { L10n.format("missing_request", CallFile.request) }
            else { reason.isEmpty ? nil : reason }
        case .projectFolderMissing(let path):
            L10n.format("is_missing_update_the_project_in", path)
        case .quotesFailed(let count):
            count > 0 ? L10n.format("quote_mismatch", count) : nil
        case .placementFailed(let reason):
            reason.isEmpty ? nil : PlaceOutput.displayReason(reason)
        default:
            nil
        }
    }
}

extension NotesFailure.Kind {
    static let quotesFailedMessage = "Minuta scritta, ma le citazioni non tornano."
    static let placementFailedMessage = "Minuta scritta, non ancora nel progetto."
    /// What a placement failure was called before the app placed the drafts itself, still read back after a relaunch.
    static let oldPlacementMessage = "Le note non sono state copiate nel progetto."
}

/// Decides how a `claude -p` run ended, from what it streamed, its exit status and its stderr.
public enum ErrorClassifier {
    public static func classify(
        cancelled: Bool, binaryFound: Bool, exitStatus: Int32, summary: StreamSummary, stderr: String
    ) -> NotesFailure.Kind? {
        if cancelled { return .interrupted }
        if !binaryFound { return .claudeNotFound }
        let final = summary.finalResult
        let succeeded = exitStatus == 0 && final?.isError == false && summary.structuredOutput != nil
        if succeeded { return nil }
        let text = [final?.text ?? "", stderr].joined(separator: "\n").lowercased()
        if let rejected = summary.rejectedRateLimit {
            return .usageLimit(resetsAt: rejected.resetsAt)
        }
        if final?.apiErrorStatus == 429 || limitPhrases.contains(where: text.contains) {
            return .usageLimit(resetsAt: resetTime(in: final?.text ?? "") ?? summary.lastRateLimit?.resetsAt)
        }
        if final?.apiErrorStatus == 401 || authPhrases.contains(where: text.contains) || exitStatus == 127 {
            return .claudeNotFound
        }
        return .minuteFailed
    }

    static let limitPhrases = ["usage limit", "hit your limit", "limit reached"]
    static let authPhrases = [
        "not logged in", "please run /login", "invalid api key", "oauth token has expired", "authentication_error",
    ]

    /// The older CLI wrote "Claude AI usage limit reached|<epoch>".
    static func resetTime(in text: String) -> Date? {
        guard let bar = text.lastIndex(of: "|"), let seconds = Double(text[text.index(after: bar)...]) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
