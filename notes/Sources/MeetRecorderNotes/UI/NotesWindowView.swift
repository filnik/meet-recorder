import SwiftUI

/// "Note della call", version "Documento": header, timeline, then the notes as one calm column, or the transcript.
public struct NotesWindowView: View {
    @Bindable var model: NotesWindowModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.notesSnapshot) private var snapshot
    @Environment(\.notesNow) private var fixedNow

    public init(model: NotesWindowModel) {
        self.model = model
    }

    public var body: some View {
        let theme = NotesTheme(scheme)
        VStack(spacing: 0) {
            header(theme)
            if model.duration > 0 { TimelineBlock(model: model) }
            switch model.tab {
            case .notes:
                scrolling { NotesDocumentBody(model: model) }
                if model.notes != nil { footer(theme) }
            case .transcript:
                TranscriptView(model: model)
            }
        }
        .frame(minWidth: 620, idealWidth: 760)
        .background(theme.window)
        .foregroundStyle(theme.fg)
        .font(.system(size: 13))
        .onChange(of: model.runner?.state) { _, state in
            if case .done = state { model.reload() }
        }
    }

    @ViewBuilder
    private func scrolling<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if snapshot {
            content()
        } else {
            ScrollView { content() }
        }
    }

    private func header(_ theme: NotesTheme) -> some View {
        HStack(spacing: 14) {
            if snapshot { TrafficLights() } else { Color.clear.frame(width: 56, height: 1) }
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                Text(model.subtitle(now: fixedNow ?? Date())).font(.system(size: 11)).foregroundStyle(theme.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SegmentedTabs(selection: $model.tab)
            if model.sessionId != nil || model.notes != nil {
                if model.commandCopied {
                    Text(L10n.text("command_copied")).font(.system(size: 11)).foregroundStyle(theme.secondary)
                }
                Button(model.resumeTitle, action: model.continueInTerminal)
                    .buttonStyle(PillButtonStyle(primary: (model.notes?.proposalCount ?? 0) > 0))
                    .disabled(model.sessionId == nil)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.separator).frame(height: 0.5) }
    }

    private func footer(_ theme: NotesTheme) -> some View {
        HStack(spacing: 8) {
            Spacer()
            Button(L10n.text("show_in_finder"), action: model.showInFinder).buttonStyle(PillButtonStyle())
            Button(L10n.text("copy_summary"), action: model.copySummary).buttonStyle(PillButtonStyle())
            Button(L10n.text("open_minutes"), action: model.openMinute).buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(theme.separator).frame(height: 0.5) }
    }
}

struct SegmentedTabs: View {
    @Binding var selection: NotesWindowModel.Tab
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = NotesTheme(scheme)
        HStack(spacing: 0) {
            item(L10n.text("notes"), .notes, theme)
            item(L10n.text("transcript"), .transcript, theme)
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.track))
        .fixedSize()
    }

    private func item(_ title: String, _ tab: NotesWindowModel.Tab, _ theme: NotesTheme) -> some View {
        let on = selection == tab
        return Button {
            selection = tab
        } label: {
            Text(title)
                .font(.system(size: 12, weight: on ? .semibold : .regular))
                .foregroundStyle(theme.fg)
                .padding(.horizontal, 12)
                .frame(height: 22)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 6).fill(theme.buttonBackground)
                            .shadow(color: .black.opacity(theme.dark ? 0 : 0.08), radius: 1, y: 1)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.buttonEdge, lineWidth: 0.5))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The notes as sections, or, before they exist, the progress or the error of the run.
struct NotesDocumentBody: View {
    @Bindable var model: NotesWindowModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.notesNow) private var fixedNow

    var body: some View {
        let theme = NotesTheme(scheme)
        VStack(alignment: .leading, spacing: 20) {
            if let notes = model.notes {
                content(notes, theme)
            } else {
                pending(theme)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: NotesRunActions {
        NotesRunActions(
            cancel: { model.runner?.cancel() }, retry: model.retry, retryMinute: model.retryMinute,
            showLog: model.showLog, openInITerm: model.openManualRun, openTranscript: { model.tab = .transcript })
    }

    @ViewBuilder
    private func pending(_ theme: NotesTheme) -> some View {
        if let failure = model.failure {
            FailureBox(failure: failure, accountName: model.accountName, actions: actions, manualAvailable: model.runner?.canOfferManualCommand == true, now: fixedNow ?? Date())
        } else if let runner = model.runner, runner.state != .idle {
            NotesRunBody(state: runner.state, accountName: model.accountName, actions: actions, manualAvailable: runner.canOfferManualCommand, fixedNow: fixedNow)
                .frame(maxWidth: 380, alignment: .leading)
        } else if let record = model.runRecord, record.state == .partial || record.state == .failed {
            let message = if let error = record.error {
                L10n.language == "it" ? error : NotesRunner.restoredFailure(record, in: model.callFolder)
                    .message(accountName: model.accountName, now: fixedNow ?? Date())
            } else {
                L10n.text("minutes_failed")
            }
            ErrorBox(message: message, detail: nil, onShowLog: model.showLog) {
                Button(L10n.text("open_transcript")) { model.tab = .transcript }.buttonStyle(PillButtonStyle(height: 24))
            }
        }
        if !model.speakerChips.isEmpty { speakers(theme, unnamedNote: false) }
    }

    @ViewBuilder
    private func content(_ notes: NotesDocument, _ theme: NotesTheme) -> some View {
        let playable = model.videoURL != nil
        let duration = notes.call.durationS
        let play = model.play(at:)
        let styles = model.speakerStyles

        if !notes.answers.isEmpty {
            SectionBlock(title: L10n.text("your_questions")) {
                ForEach(Array(notes.answers.enumerated()), id: \.offset) { _, answer in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(answer.question).font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.secondary)
                        Text(answer.answer).font(.system(size: 14, weight: .medium)).lineSpacing(3)
                            .foregroundStyle([.notSaid, .unclear].contains(answer.kind) ? theme.secondary : theme.fg)
                        ForEach(Array(answer.quotes.enumerated()), id: \.offset) { _, quote in
                            let style = styles[quote.speaker]
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(L10n.format("quotation", quote.text)).italic()
                                HStack(spacing: 6) {
                                    Dot(color: style?.color ?? theme.secondary, size: 7)
                                    Text(style?.name ?? quote.speaker)
                                    TimeChip(seconds: quote.atS, duration: duration, enabled: playable, action: play)
                                }
                                .fixedSize()
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(theme.tertiary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(theme.paper))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.edge, lineWidth: 0.5))
                }
            }
        }

        if !notes.summary.isEmpty {
            SectionBlock(title: L10n.text("summary")) {
                Text(notes.summary.joined(separator: " ")).font(.system(size: 14)).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        SectionBlock(title: L10n.text("decisions"), count: notes.decisions.isEmpty ? nil : notes.decisions.count) {
            if notes.decisions.isEmpty {
                Text(L10n.text("no_decisions_made")).foregroundStyle(theme.secondary)
            }
            ForEach(Array(notes.decisions.enumerated()), id: \.offset) { index, decision in
                row(decision.text, at: decision.atS, duration: duration, playable: playable) {
                    Text("\(index + 1).").monospacedDigit().foregroundStyle(theme.secondary).frame(width: 14, alignment: .leading)
                }
            }
        }

        if !notes.actions.isEmpty {
            SectionBlock(title: L10n.text("actions"), count: notes.actions.count) {
                ForEach(Array(notes.actions.enumerated()), id: \.offset) { _, action in
                    row(action.text, at: action.atS, duration: duration, playable: playable) {
                        if let owner = action.owner {
                            let style = model.style(forOwner: owner)
                            HStack(spacing: 5) {
                                Dot(color: style?.color ?? theme.secondary, size: 7)
                                Text(style?.name ?? owner).font(.system(size: 11, weight: .semibold))
                            }
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Capsule().fill(theme.chip))
                            .fixedSize()
                        } else {
                            Text(L10n.text("unassigned")).font(.system(size: 11)).italic().foregroundStyle(theme.secondary)
                                .fixedSize()
                        }
                    }
                }
            }
        }

        if !notes.openQuestions.isEmpty {
            SectionBlock(title: L10n.text("open_questions"), count: notes.openQuestions.count) {
                ForEach(Array(notes.openQuestions.enumerated()), id: \.offset) { _, question in
                    row(question.text, at: question.atS, duration: duration, playable: playable) {
                        Text("?").fontWeight(.bold).foregroundStyle(theme.secondary)
                    }
                }
            }
        }

        speakers(theme, unnamedNote: notes.speakers.contains { !$0.isMe && $0.name == nil })
        proposals(notes, theme)
        files(notes, theme)
    }

    private func row<Lead: View>(
        _ text: String, at seconds: Double?, duration: Double, playable: Bool, @ViewBuilder lead: () -> Lead
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            lead()
            Text(text).lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let seconds {
                TimeChip(seconds: seconds, duration: duration, enabled: playable, action: model.play(at:))
            }
        }
    }

    private func speakers(_ theme: NotesTheme, unnamedNote: Bool) -> some View {
        let chips = model.speakerChips
        return SectionBlock(title: L10n.text("speakers"), count: chips.count > 4 ? chips.count : nil) {
            FlowLayout {
                ForEach(chips, id: \.name) { style in
                    SpeakerChip(name: style.name, color: style.color, time: NotesFormat.talk(style.talkS))
                }
            }
            if unnamedNote {
                Text(L10n.text("you_is_your_microphone_other_speakers"))
                    .font(.system(size: 11)).foregroundStyle(theme.secondary)
            }
        }
    }

    private func proposals(_ notes: NotesDocument, _ theme: NotesTheme) -> some View {
        SectionBlock(title: L10n.text("proposals"), count: notes.proposalCount > 0 ? notes.proposalCount : nil) {
            if notes.proposalCount == 0 {
                Text(L10n.text("no_proposals")).foregroundStyle(theme.secondary)
            } else {
                ForEach(Array(notes.kbProposals.enumerated()), id: \.offset) { _, proposal in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Dot(color: NotesTheme.impact(proposal.impact), size: 9)
                        Text(Self.proposalText(proposal)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if notes.tickets.total > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 2).strokeBorder(theme.tertiary, lineWidth: 1)
                            Image(systemName: "plus").font(.system(size: 6, weight: .bold)).foregroundStyle(theme.tertiary)
                        }
                        .frame(width: 10, height: 10)
                        Text(Self.ticketText(notes.tickets)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let text = model.proposalsResumeText {
                    Text(text)
                        .font(.system(size: 11)).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    static func proposalText(_ proposal: NotesDocument.KBProposal) -> AttributedString {
        let name: String =
            switch proposal.impact {
            case .contradicts: L10n.text("contradicts")
            case .new: L10n.text("new")
            case .enriches: L10n.text("adds_to")
            }
        var label = AttributedString(name)
        label.font = Font.system(size: 13, weight: .semibold)
        var target = AttributedString(proposal.target)
        target.font = .mono(11)
        return label + AttributedString(" ") + target + AttributedString(": \(proposal.change)")
    }

    static func ticketText(_ tickets: NotesDocument.Tickets) -> AttributedString {
        var label = AttributedString(L10n.text("tickets"))
        label.font = .system(size: 13, weight: .semibold)
        let counts = [
            (tickets.create, "ticket_create"), (tickets.update, "ticket_update"), (tickets.comment, "ticket_comment"),
        ].filter { $0.0 > 0 }.map { L10n.format($0.1, $0.0) }
        let titles = tickets.items.map { L10n.format("quotation", $0.title) }
        return label + AttributedString(": " + (counts + titles).joined(separator: " · "))
    }

    private func files(_ notes: NotesDocument, _ theme: NotesTheme) -> some View {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let tilde = { (path: String) in path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path }
        var rows: [(String, String, String?)] = []
        if let request = model.request { rows.append((L10n.text("project"), tilde(request.projectRoot), nil)) }
        rows.append((L10n.text("minutes"), notes.files.minute, nil))
        rows.append(
            (L10n.text("transcript"), notes.files.transcriptSrt, " · " + (notes.files.transcriptTxt as NSString).lastPathComponent))
        rows.append((L10n.text("provenance"), notes.files.provenance, nil))
        if let proposals = notes.files.proposals { rows.append((L10n.text("proposals"), proposals, nil)) }
        if let tickets = notes.files.tickets { rows.append((L10n.text("tickets"), tickets, nil)) }
        return SectionBlock(title: L10n.text("files")) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows, id: \.0) { label, path, extra in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(label).font(.system(size: 12)).foregroundStyle(theme.secondary).frame(width: 92, alignment: .leading)
                        (Text(path) + Text(extra ?? "").foregroundStyle(theme.secondary))
                            .font(.mono(11)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
