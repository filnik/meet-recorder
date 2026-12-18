import Foundation

/// Why a run stopped. Every failure carries the raw log for "Mostra log".
public struct NotesFailure: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case usageLimit(resetsAt: Date?)
        /// The binary is missing or the account is not logged in.
        case claudeNotFound
        case codexNotFound, codexLogin, codexIsolation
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
            guard let resetsAt else { return "Limite di \(engine.name) raggiunto" }
            return "Limite di \(engine.name) raggiunto, riprova " + NotesFormat.resetTime(resetsAt, now: now)
        case .claudeNotFound:
            return "Claude Code non trovato"
        case .codexNotFound:
            return "Codex CLI non trovato"
        case .codexLogin:
            return "Accesso a Codex richiesto"
        case .codexIsolation:
            return "Isolamento di Codex non disponibile"
        case .minuteFailed:
            return Kind.minuteFailedMessage
        case .quotesFailed:
            return Kind.quotesFailedMessage
        case .placementFailed:
            return Kind.placementFailedMessage
        case .interrupted:
            let saved = transcriptReady ? " La trascrizione è salvata." : ""
            return "Note interrotte durante «\(phase.title)».\(saved)"
        case .transcriptionFailed:
            return "La trascrizione non è riuscita."
        case .projectFolderMissing:
            return "Cartella del progetto non trovata"
        }
    }

    public func detail(accountName: String) -> String? {
        switch kind {
        case .claudeNotFound:
            "Manca il comando claude, oppure \(accountName) non ha fatto l'accesso. In iTerm lo sistemi, poi rifai le note."
        case .codexNotFound:
            "Installa Codex CLI per questo progetto."
        case .codexLogin:
            "Accedi all’account \(accountName) in iTerm, poi riprova."
        case .transcriptionFailed(let reason):
            reason.isEmpty ? nil : reason
        case .projectFolderMissing(let path):
            "\(path) non c'è più. Sistema il progetto in Impostazioni, poi rifai le note."
        case .quotesFailed(let count):
            count > 0 ? NotesFormat.count(count, "citazione non trovata", "citazioni non trovate") + " nella trascrizione." : nil
        case .placementFailed(let reason):
            reason.isEmpty ? nil : reason
        default:
            nil
        }
    }
}

extension NotesFailure.Kind {
    static let minuteFailedMessage = "Trascrizione pronta, la minuta non è riuscita."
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
