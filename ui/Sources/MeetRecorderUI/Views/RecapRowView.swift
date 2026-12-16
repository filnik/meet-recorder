import AppKit
import SwiftUI

/// One call's recap inside the popover: keep the video or not, and start the notes or not.
public struct RecapRowView: View {
    @Bindable var recap: RecapModel
    let projects: [ProjectOption]
    let now: Date
    @Environment(\.actionSink) private var send
    @Environment(\.notesSlots) private var slots
    @Environment(\.colorScheme) private var scheme

    public init(recap: RecapModel, projects: [ProjectOption], now: Date) {
        self.recap = recap
        self.projects = projects
        self.now = now
    }

    public var body: some View {
        let p = Palette.of(scheme)
        VStack(alignment: .leading, spacing: 10) {
            if recap.isPending && recap.video == .undecided {
                Text("Da decidere")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.tagText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(p.tagBg, in: .capsule)
            }
            if let interruptedAt = recap.interruptedAt {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(hex: 0x1D1D1F), Color.warnOrange)
                        .font(.system(size: 12))
                    Text(Fmt.interrupted(at: interruptedAt)).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 12))
                .foregroundStyle(p.warnText)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(p.warnBg, in: .rect(cornerRadius: 8))
            }
            header(p)
            VStack(alignment: .leading, spacing: 6) { video(p) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
                .overlay(alignment: .top) { Hairline(color: p.sep) }
            VStack(alignment: .leading, spacing: 8) { notes(p) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
                .overlay(alignment: .top) { Hairline(color: p.sep) }
            HStack {
                Button("Mostra nel Finder") { send(.showInFinder(recap.id)) }
                    .buttonStyle(TextButtonStyle(color: p.link))
                Spacer()
                Button("Chiudi") { send(.closeRecap(recap.id)) }
                    .buttonStyle(TextButtonStyle(color: p.ter))
            }
            .padding(.top, 10)
            .overlay(alignment: .top) { Hairline(color: p.sep) }
        }
        .font(.system(size: 13))
        .foregroundStyle(p.fg)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.card, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(p.cardEdge, lineWidth: 0.5) }
    }

    // MARK: Header

    /// The keyframe; when the MP4 still exists it is a button that opens its preview.
    @ViewBuilder
    private var thumbnail: some View {
        let thumb = FrameThumb(preview: recap.preview, width: 96, height: 54)
        if recap.videoAvailable {
            Button { send(.previewVideo(recap.id)) } label: { thumb }
                .buttonStyle(ThumbButtonStyle())
                .pointerStyle(.link)
                .accessibilityLabel("Guarda il video")
                .help("Guarda il video")
        } else {
            thumb
        }
    }

    private func header(_ p: Palette) -> some View {
        HStack(alignment: .top, spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                if recap.header.hasTitle {
                    Text(recap.header.title ?? "").fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(recap.header.code ?? "Meet").font(.mono(12, weight: .semibold))
                }
                Text(Fmt.callSpan(start: recap.start, end: recap.end, now: now))
                    .font(.system(size: 11)).foregroundStyle(p.ter).monospacedDigit()
                Text(Fmt.recapSizes(video: recap.videoBytes, audio: recap.audioBytes, frames: recap.frames))
                    .font(.system(size: 11)).foregroundStyle(p.sec).monospacedDigit()
            }
        }
    }

    // MARK: Video

    @ViewBuilder
    private func video(_ p: Palette) -> some View {
        switch recap.video {
        case .undecided:
            HStack(spacing: 12) {
                Text("Video").font(.system(size: 12, weight: .semibold))
                Spacer()
                HStack(spacing: 5) {
                    Button("Non salvare") { send(.dontSaveVideo(recap.id)) }
                        .buttonStyle(SmallButtonStyle(horizontalPadding: 8))
                    saveButton(horizontalPadding: 8)
                }
            }
            Text(Fmt.quarantine(until: recap.quarantineUntil, pending: recap.isPending))
                .font(.system(size: 11)).foregroundStyle(p.sec)
                .fixedSize(horizontal: false, vertical: true)
        case .notSaved:
            // The choice is never final: "Salva…" stays until retention deletes the folder.
            HStack(spacing: 7) {
                Image(systemName: "trash").font(.system(size: 11, weight: .semibold)).foregroundStyle(p.sec)
                Text(Fmt.notSaved(until: recap.quarantineUntil)).font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                saveButton()
            }
        case .moving(let progress):
            Text("Video").font(.system(size: 12, weight: .semibold))
            Text(Fmt.moving(progress)).font(.system(size: 12)).monospacedDigit()
            Bar(fraction: progress, fill: .accentBlue, track: p.track, height: 5)
                .accessibilityElement()
                .accessibilityLabel("Sposto il video")
                .accessibilityValue("\(Int(progress * 100))%")
        case .saved(let url):
            HStack(spacing: 7) {
                StatusIcon(kind: .ok)
                Text("Salvato in \(Text(Fmt.tildePath(url.deletingLastPathComponent().path)).font(.mono(11)))")
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let failure = recap.saveError {
                HStack(alignment: .top, spacing: 8) {
                    StatusIcon(kind: .error).padding(.top, 1)
                    Text(Fmt.moveFailure(failure).replacingOccurrences(of: "/", with: "/\u{2060}"))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 12))
                .foregroundStyle(p.errText)
            }
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Button("Mostra") { send(.revealSavedVideo(recap.id)) }
                    .buttonStyle(SmallButtonStyle())
                Button("Salva…") { send(.saveVideo(recap.id)) }
                    .buttonStyle(SmallButtonStyle())
                Button("Non salvare") { send(.dontSaveVideo(recap.id)) }
                    .buttonStyle(SmallButtonStyle())
            }
        case .moveFailed(let failure):
            Text("Video").font(.system(size: 12, weight: .semibold))
            HStack(alignment: .top, spacing: 8) {
                StatusIcon(kind: .error).padding(.top, 1)
                Text(Fmt.moveFailure(failure).replacingOccurrences(of: "/", with: "/\u{2060}")).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12))
            .foregroundStyle(p.errText)
            Text(Fmt.quarantineAfterError(until: recap.quarantineUntil))
                .font(.system(size: 11)).foregroundStyle(p.sec)
            HStack(spacing: 6) {
                Spacer()
                Button("Scegli un'altra cartella…") { send(.chooseAnotherFolder(recap.id)) }
                    .buttonStyle(SmallButtonStyle())
                Button("Riprova") { send(.retryMove(recap.id)) }
                    .buttonStyle(SmallButtonStyle(kind: .primary))
            }
        case .restoreFailed(let failure):
            Text("Video").font(.system(size: 12, weight: .semibold))
            HStack(alignment: .top, spacing: 8) {
                StatusIcon(kind: .error).padding(.top, 1)
                Text(Fmt.restoreFailure(failure).replacingOccurrences(of: "/", with: "/\u{2060}"))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12))
            .foregroundStyle(p.errText)
            HStack(spacing: 6) {
                Spacer()
                Button("Riprova") { send(.retryMove(recap.id)) }
                    .buttonStyle(SmallButtonStyle(kind: .primary))
            }
        }
    }

    /// "Salva…": the save dialog.
    private func saveButton(horizontalPadding: CGFloat = 12) -> some View {
        Button("Salva…") { send(.saveVideo(recap.id)) }
            .buttonStyle(SmallButtonStyle(horizontalPadding: horizontalPadding))
    }

    // MARK: Notes

    @ViewBuilder
    private func notes(_ p: Palette) -> some View {
        let project = projects.first { $0.path == recap.selectedProjectPath } ?? projects.first
        if recap.notes == .started, let slot = slots.row?(recap.id) {
            slot
        } else {
            HStack(spacing: 12) {
                Text("Note").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                if recap.notes == .started {
                    if let project {
                        Text("\(project.name) · \(project.accountLabel)").font(.mono(11)).foregroundStyle(p.sec)
                    }
                } else {
                    projectPicker(project, p)
                }
            }
            if recap.notes == .choosing {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Cosa vuoi sapere da questa call?").font(.system(size: 11)).foregroundStyle(p.sec)
                    FieldBox(
                        placeholder: "Es. abbiamo fissato la data del rilascio?", text: $recap.question,
                        multiline: true, minHeight: 44
                    )
                    .accessibilityLabel("Cosa vuoi sapere da questa call?")
                }
                if recap.notesFeedback == .itermUnavailable {
                    HStack(alignment: .top, spacing: 8) {
                        StatusIcon(kind: .error).padding(.top, 1)
                        Text("iTerm non è disponibile. Copia il comando e incollalo in un terminale.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(p.errText)
                    Button("Copia comando") { copyCommand() }
                        .buttonStyle(SmallButtonStyle())
                }
                HStack(spacing: 8) {
                    Button {
                        guard let project else { return }
                        send(.makeNotes(recap.id, projectPath: project.path, questions: recap.questions))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "text.badge.star").font(.system(size: 12, weight: .semibold))
                            Text("Fai le note")
                        }
                    }
                    .buttonStyle(WideButtonStyle())
                    .disabled(project == nil)
                    commandMenu(p)
                }
                .overlay(alignment: .bottomTrailing) {
                    if renderMenuOpen { CommandMenuLook(command: recap.command).offset(y: -34) }
                }
                .zIndex(1)
                if recap.notesFeedback == .commandCopied {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                        Text("Comando copiato")
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(p.okText)
                }
            }
        }
    }

    @Environment(\.renderOptions) private var render
    private var renderMenuOpen: Bool { render.isStatic && render.commandMenuOpen }

    private func projectPicker(_ project: ProjectOption?, _ p: Palette) -> some View {
        NativeMenuButton(
            items: {
                projects.map { option in
                    NativeMenuItem.action(
                        .monoPair(option.name, option.accountLabel), checked: option.path == project?.path
                    ) {
                        recap.selectedProjectPath = option.path
                        send(.selectProject(recap.id, projectPath: option.path))
                    }
                }
            },
            style: SmallButtonStyle(horizontalPadding: 0)
        ) {
            HStack(spacing: 7) {
                Text(project?.name ?? "—").font(.mono(11))
                if let project { Text(project.accountLabel).font(.mono(11)).foregroundStyle(p.sec) }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(p.ter)
            }
            .padding(.leading, 10)
            .padding(.trailing, 7)
        }
        .accessibilityLabel("Progetto: \(project?.name ?? ""), account \(project?.accountLabel ?? "")")
    }

    private func commandMenu(_ p: Palette) -> some View {
        NativeMenuButton(
            items: {
                [
                    .action("Copia comando") { copyCommand() },
                    .action("Apri in iTerm") { send(.openInITerm(recap.id)) },
                    .separator,
                    .view(AnyView(
                        Text(recap.command).font(.mono(10.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 14).padding(.vertical, 4)
                    ), width: 296),
                ]
            },
            style: SmallButtonStyle(kind: renderMenuOpen ? .selected : .normal, height: 28, radius: 8, fontSize: 15, horizontalPadding: 0)
        ) {
            Text("…").fontWeight(.semibold).frame(width: 34)
        }
        .accessibilityLabel("Altre azioni")
    }

    /// Without a project the command line is only the hint where to add one: nothing to copy.
    private func copyCommand() {
        guard !projects.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(recap.command, forType: .string)
        recap.notesFeedback = .commandCopied
    }
}

/// The "…" menu drawn open, for renders only (the live app shows a real NSMenu).
private struct CommandMenuLook: View {
    let command: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        VStack(alignment: .leading, spacing: 0) {
            Text("Copia comando").foregroundStyle(.white)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .background(Color.accentBlue, in: .rect(cornerRadius: 6))
            Text("Apri in iTerm").foregroundStyle(p.fg)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            Hairline(color: p.sep).padding(.horizontal, 10).padding(.vertical, 5)
            Text(command).font(.mono(10.5)).foregroundStyle(p.sec).lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 6)
        }
        .font(.system(size: 13))
        .padding(5)
        .frame(width: 296)
        .background(p.menuBg, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(p.cardEdge, lineWidth: 0.5) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 15, y: 10)
        .fixedSize(horizontal: false, vertical: true)
        .alignmentGuide(.bottom) { $0[.bottom] }
    }
}
