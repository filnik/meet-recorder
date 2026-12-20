import AppKit
import SwiftUI

/// What the buttons of the progress, done and error states do.
@MainActor
public struct NotesRunActions {
    public var cancel: () -> Void
    public var retry: () -> Void
    public var retryMinute: () -> Void
    public var showLog: () -> Void
    public var openInITerm: () -> Void
    public var openTranscript: () -> Void
    /// "Apri le note" once they are done, next to "Trascrizione"; nil where the notes are already on screen.
    public var openNotes: (() -> Void)?

    public init(
        cancel: @escaping () -> Void, retry: @escaping () -> Void, retryMinute: @escaping () -> Void,
        showLog: @escaping () -> Void, openInITerm: @escaping () -> Void, openTranscript: @escaping () -> Void,
        openNotes: (() -> Void)? = nil
    ) {
        self.cancel = cancel
        self.retry = retry
        self.retryMinute = retryMinute
        self.showLog = showLog
        self.openInITerm = openInITerm
        self.openTranscript = openTranscript
        self.openNotes = openNotes
    }

    /// The runner's own actions; "Apri in iTerm" opens the manual run, or copies it when iTerm does not answer.
    public static func runner(
        _ runner: NotesRunner, openNotes: (() -> Void)? = nil, openTranscript: @escaping () -> Void
    ) -> NotesRunActions {
        NotesRunActions(
            cancel: { runner.cancel() }, retry: { runner.retry() }, retryMinute: { runner.retry() },
            showLog: { NSWorkspace.shared.open(runner.logURL) },
            openInITerm: {
                Task {
                    guard let request = runner.request else { return }
                    let binary = request.engine == .codex
                        ? await NotesExecutables.codexForTerminal(resolved: runner.resolvedCodex) : nil
                    guard !runner.isRunning, runner.request == request else { return }
                    let command: String?
                    if case .failed(let failure) = runner.state, failure.kind == .codexLogin {
                        command = CodexCommands.login(request: request, binary: binary)
                    } else {
                        command = request.manualCommand(callFolder: runner.callFolder.path, codexBinary: binary)
                    }
                    guard let command else { return }
                    do { try await ClaudeCommands.openInITerm(command) } catch { ClaudeCommands.copy(command) }
                }
            }, openTranscript: openTranscript, openNotes: openNotes)
    }
}

/// The "Note" section of the recap row while the notes run, once they are done, and its error states.
public struct NotesRunSection: View {
    var runner: NotesRunner
    var actions: NotesRunActions
    @Environment(\.colorScheme) private var scheme
    @Environment(\.notesNow) private var fixedNow

    public init(runner: NotesRunner, actions: NotesRunActions) {
        self.runner = runner
        self.actions = actions
    }

    public init(runner: NotesRunner, onOpenNotes: (() -> Void)? = nil, onOpenTranscript: @escaping () -> Void) {
        self.init(runner: runner, actions: .runner(runner, openNotes: onOpenNotes, openTranscript: onOpenTranscript))
    }

    public var body: some View {
        let theme = NotesTheme(scheme)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(L10n.text("notes")).font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.fg)
                Spacer(minLength: 0)
                if let request = runner.request {
                    Text("\(request.projectName) · \(request.accountName)").font(.mono(11))
                        .foregroundStyle(theme.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            NotesRunBody(
                state: runner.state, accountName: runner.request?.accountName ?? "claude", actions: actions,
                manualAvailable: runner.canOfferManualCommand, fixedNow: fixedNow)
        }
    }
}

/// Phase list plus the running footer or the error box; shared by the row and the window.
struct NotesRunBody: View {
    var state: NotesRunState
    var accountName: String
    var actions: NotesRunActions
    var manualAvailable = true
    var fixedNow: Date?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = NotesTheme(scheme)
        VStack(alignment: .leading, spacing: 8) {
            switch state {
            case .idle:
                EmptyView()
            case .running(let progress):
                PhaseList(current: progress.phase, failed: false)
                HStack(spacing: 10) {
                    Elapsed(since: progress.startedAt, fixedNow: fixedNow) { elapsed in
                        L10n.format("usually_10_20_min_for_an", elapsed)
                    }
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.secondary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    Button(L10n.text("stop"), action: actions.cancel).buttonStyle(PillButtonStyle(height: 24))
                }
                Text(L10n.text("you_can_close_the_popover_youll"))
                    .font(.system(size: 11)).foregroundStyle(theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .done:
                PhaseList(current: nil, failed: false)
                if let openNotes = actions.openNotes {
                    DoneButtons(openNotes: openNotes, openTranscript: actions.openTranscript)
                }
            case .failed(let failure):
                switch failure.kind {
                case .claudeNotFound, .alreadyWriting: EmptyView()
                default: PhaseList(current: failure.phase, failed: true)
                }
                FailureBox(failure: failure, accountName: accountName, actions: actions, manualAvailable: manualAvailable, now: fixedNow ?? Date())
            }
        }
    }
}

/// "Trascrizione" and "Apri le note" under the steps, on one line; stacked when the row is too narrow, never cut.
struct DoneButtons: View {
    var openNotes: () -> Void
    var openTranscript: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                buttons
            }
            VStack(alignment: .trailing, spacing: 6) { buttons }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder private var buttons: some View {
        Button(L10n.text("transcript"), action: openTranscript).buttonStyle(PillButtonStyle(height: 24))
        Button(L10n.text("open_notes"), action: openNotes).buttonStyle(PillButtonStyle(primary: true, height: 24))
    }
}

struct FailureBox: View {
    var failure: NotesFailure
    var accountName: String
    var actions: NotesRunActions
    var manualAvailable = true
    var now: Date

    var body: some View {
        let showLog: (() -> Void)? = if case .alreadyWriting = failure.kind { nil } else { actions.showLog }
        ErrorBox(
            message: failure.message(accountName: accountName, now: now), detail: failure.detail(accountName: accountName),
            onShowLog: showLog
        ) {
            switch failure.kind {
            case .usageLimit:
                if manualAvailable {
                    Button(L10n.text("open_in_iterm"), action: actions.openInITerm).buttonStyle(PillButtonStyle(height: 24))
                }
                Button(L10n.text("retry"), action: actions.retry).buttonStyle(PillButtonStyle(primary: true, height: 24))
            case .codexLogin:
                Button(L10n.text("sign_in_in_iterm"), action: actions.openInITerm).buttonStyle(PillButtonStyle(height: 24))
                Button(L10n.text("retry"), action: actions.retryMinute).buttonStyle(PillButtonStyle(primary: true, height: 24))
            case .codexIsolation, .codexNotFound, .alreadyWriting:
                Button(L10n.text("retry"), action: actions.retry).buttonStyle(PillButtonStyle(primary: true, height: 24))
            case .claudeNotFound:
                Button(L10n.text("open_in_iterm"), action: actions.openInITerm).buttonStyle(PillButtonStyle(height: 24))
                Button(L10n.text("make_notes_again"), action: actions.retry).buttonStyle(PillButtonStyle(primary: true, height: 24))
            case .minuteFailed, .quotesFailed:
                Button(L10n.text("open_transcript"), action: actions.openTranscript).buttonStyle(PillButtonStyle(height: 24))
                Button(L10n.text("retry_minutes"), action: actions.retryMinute)
                    .buttonStyle(PillButtonStyle(primary: true, height: 24))
            case .placementFailed:
                Button(L10n.text("open_transcript"), action: actions.openTranscript).buttonStyle(PillButtonStyle(height: 24))
                Button(L10n.text("retry"), action: actions.retry).buttonStyle(PillButtonStyle(primary: true, height: 24))
            case .interrupted, .projectFolderMissing:
                Button(L10n.text("make_notes_again"), action: actions.retry).buttonStyle(PillButtonStyle(primary: true, height: 24))
            case .transcriptionFailed:
                Button(L10n.text("retry"), action: actions.retry).buttonStyle(PillButtonStyle(primary: true, height: 24))
            }
        }
    }
}

/// The steps: done, running (or failed), still to do. `current == nil` means all done.
struct PhaseList: View {
    var current: NotesPhase?
    var failed: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = NotesTheme(scheme)
        VStack(alignment: .leading, spacing: 7) {
            ForEach(NotesPhase.allCases, id: \.self) { phase in
                let kind = kind(of: phase)
                HStack(spacing: 9) {
                    PhaseIcon(kind: kind)
                    Text(phase.title)
                        .font(.system(size: 12, weight: kind == .running || kind == .failed ? .semibold : .regular))
                        .foregroundStyle(kind == .failed ? theme.error : kind == .running ? theme.fg : theme.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.text("notes_progress"))
    }

    private func kind(of phase: NotesPhase) -> PhaseIcon.Kind {
        guard let current else { return .done }
        if phase < current { return .done }
        if phase == current { return failed ? .failed : .running }
        return .pending
    }
}

/// `6:12`, ticking every second; fixed in renders.
struct Elapsed: View {
    var since: Date
    var fixedNow: Date?
    var text: (String) -> String

    var body: some View {
        if let fixedNow {
            Text(text(Self.format(fixedNow.timeIntervalSince(since))))
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(text(Self.format(context.date.timeIntervalSince(since))))
            }
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        NotesFormat.clock(max(0, seconds), callDuration: seconds)
    }
}

/// "Note di Orbit Daily · Scrivo la minuta · 6:12", the small status in the popover while the notes run.
public struct NotesStatusStrip: View {
    var runner: NotesRunner
    var title: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.notesNow) private var fixedNow

    public init(runner: NotesRunner, title: String) {
        self.runner = runner
        self.title = title
    }

    public var body: some View {
        let theme = NotesTheme(scheme)
        if case .running(let progress) = runner.state {
            HStack(spacing: 8) {
                Spinner(size: 13)
                Elapsed(since: progress.startedAt, fixedNow: fixedNow) { L10n.format("notes_for", title, progress.phase.title, $0) }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.fg)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.card))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.edge, lineWidth: 0.5))
        }
    }
}
