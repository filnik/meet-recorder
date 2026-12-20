import AVFoundation
import AppKit
import ImageIO
import Observation
import SwiftUI

/// A speaker as the window shows it: "Tu" for the microphone, the name when there is evidence, else the label.
public struct SpeakerStyle: Sendable, Equatable {
    public var name: String
    public var color: Color
    public var talkS: Double

    public init(name: String, color: Color, talkS: Double) {
        self.name = name
        self.color = color
        self.talkS = talkS
    }
}

public struct Keyframe: Identifiable {
    public var id: Double { tS }
    public var tS: Double
    public var image: NSImage?

    public init(tS: Double, image: NSImage?) {
        self.tS = tS
        self.image = image
    }
}

/// Everything the "Note della call" window reads from one call folder, and its actions.
@MainActor @Observable
public final class NotesWindowModel {
    public enum Tab: Sendable { case notes, transcript }

    public let callFolder: URL
    public var notes: NotesDocument?
    public var request: NotesRequest?
    public var runRecord: NotesRunRecord?
    public var meta: CallMeta?
    public var keyframes: [Keyframe] = []
    public var markers: [CallMarkers.Marker] = []
    public var preparedTurns: [PreparedFile.Turn] = []
    public var cues: [TranscriptCue] = []
    public var videoURL: URL?
    public var runner: NotesRunner?

    public var tab: Tab = .notes
    public var search = ""
    public var player: AVPlayer?
    /// Where the playhead stands: the last moment clicked, then the player's time.
    public var playhead: Double?
    /// "Comando copiato", after "Continua in Claude" could not open iTerm.
    public var commandCopied = false

    @ObservationIgnored private var timeObserver: Any?

    public init(callFolder: URL, runner: NotesRunner? = nil) {
        self.callFolder = callFolder
        self.runner = runner
        reload()
    }

    /// For previews and renders: no files read.
    public init(
        preview callFolder: URL, notes: NotesDocument?, request: NotesRequest?, meta: CallMeta?,
        keyframes: [Keyframe] = [], markers: [CallMarkers.Marker] = [], preparedTurns: [PreparedFile.Turn] = [],
        cues: [TranscriptCue] = [], videoAvailable: Bool = true, runner: NotesRunner? = nil
    ) {
        self.callFolder = callFolder
        self.notes = notes
        self.request = request
        self.meta = meta
        self.keyframes = keyframes
        self.markers = markers
        self.preparedTurns = preparedTurns
        self.cues = cues
        self.runner = runner
        videoURL = videoAvailable ? callFolder.appendingPathComponent(CallFile.video) : nil
    }

    public func reload() {
        let file = { (name: String) in self.callFolder.appendingPathComponent(name) }
        notes = (try? Data(contentsOf: file(CallFile.notes))).flatMap { try? NotesDocument.decode($0) }
        request = CallFolderReader.decode(NotesRequest.self, file(CallFile.request))
        runRecord = NotesRunRecord.read(file(CallFile.run))
        meta = CallFolderReader.decode(CallMeta.self, file(CallFile.meta))
        markers = CallFolderReader.decode(CallMarkers.self, file(CallFile.markers))?.markers ?? []
        preparedTurns = CallFolderReader.decode(PreparedFile.self, file(CallFile.prepared))?.turns ?? []
        let srt = [file(CallFile.transcriptSrt).path] + (notes.flatMap { notes in
            request.map { ResolvedFiles(notes.files, projectRoot: $0.projectRoot).transcriptSrt }
        }.map { [$0] } ?? [])
        cues = srt.lazy.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }.first
            .map(TranscriptCue.parseSRT) ?? []
        videoURL = Self.video(meta: meta, folder: callFolder)
        let manifest = CallFolderReader.decode(FramesManifest.self, file(CallFile.framesManifest))
        keyframes = Self.pick(manifest?.frames ?? [], count: 12, duration: duration).map {
            Keyframe(tS: $0.tS, image: Self.thumbnail(callFolder.appendingPathComponent($0.file)))
        }
    }

    // MARK: - Derived data

    public var title: String {
        notes?.call.title ?? meta?.title ?? meta?.meetCode ?? callFolder.lastPathComponent
    }

    public var duration: Double { notes?.call.durationS ?? meta?.durationS ?? cues.last?.endS ?? 0 }

    public var start: Date? { notes.flatMap { NotesJSON.date($0.call.start) } ?? meta?.start }

    public func subtitle(now: Date) -> String {
        let lead = tab == .notes ? L10n.text("call_notes") : L10n.text("transcript")
        guard let start else { return lead }
        let range = NotesFormat.dayAndRange(start: start, end: start.addingTimeInterval(duration), now: now)
        return "\(lead) · \(range) · \(NotesFormat.duration(duration))"
    }

    public var sessionId: String? {
        let id = runner == nil ? runRecord?.sessionId : runner?.sessionId
        return id?.isEmpty == false ? id : nil
    }

    public var failure: NotesFailure? {
        if case .failed(let failure) = runner?.state { return failure }
        return nil
    }

    public var isRunning: Bool { runner?.isRunning ?? false }

    public var accountName: String { request?.accountName ?? "claude" }

    /// Speakers by label, in the colours of the canvas: blue for "Tu", then the palette in the order of `speakers`.
    public var speakerStyles: [String: SpeakerStyle] {
        if let notes {
            var styles: [String: SpeakerStyle] = [:]
            var index = 0
            for speaker in notes.speakers {
                if speaker.isMe {
                    styles[speaker.label] = SpeakerStyle(name: L10n.text("you"), color: NotesTheme.me, talkS: speaker.talkS)
                } else {
                    let color = NotesTheme.others[index % NotesTheme.others.count]
                    index += 1
                    styles[speaker.label] = SpeakerStyle(
                        name: speaker.name ?? speaker.label, color: color, talkS: speaker.talkS)
                }
            }
            return styles
        }
        var me = 0.0
        var others = 0.0
        for turn in preparedTurns {
            let length = turn.endS - turn.startS
            if turn.who != .others { me += length }
            if turn.who != .me { others += length }
        }
        guard !preparedTurns.isEmpty else { return [:] }
        return [
            "Tu": SpeakerStyle(name: L10n.text("you"), color: NotesTheme.me, talkS: me),
            "Chiamata": SpeakerStyle(name: L10n.text("call_audio"), color: NotesTheme.others[0], talkS: others),
        ]
    }

    /// Chips of "Chi ha parlato", most talk first.
    public var speakerChips: [SpeakerStyle] {
        speakerStyles.values.sorted { $0.talkS == $1.talkS ? $0.name < $1.name : $0.talkS > $1.talkS }
    }

    /// Bands of the timeline: the notes' turns, or before them who spoke from the microphone and the call track.
    public var turns: [(speaker: String, startS: Double, endS: Double)] {
        if let notes { return notes.turns.map { ($0.speaker, $0.startS, $0.endS) } }
        let othersFirst = preparedTurns.filter { $0.who == .others } + preparedTurns.filter { $0.who != .others }
        return othersFirst.map { ($0.who == .others ? "Chiamata" : "Tu", $0.startS, $0.endS) }
    }

    /// An owner as written in an action: a speaker label or a name.
    public func style(forOwner owner: String) -> SpeakerStyle? {
        let styles = speakerStyles
        if let style = styles[owner] { return style }
        return styles.values.first { $0.name.caseInsensitiveCompare(owner) == .orderedSame }
    }

    public var transcriptRows: [TranscriptRow] { TranscriptRow.build(cues: cues, turns: turns) }

    public var files: ResolvedFiles? {
        guard let notes, let request else { return nil }
        return ResolvedFiles(notes.files, projectRoot: request.projectRoot)
    }

    // MARK: - Actions

    public func play(at seconds: Double) {
        guard let videoURL else { return }
        if player == nil {
            let player = AVPlayer(url: videoURL)
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
            ) { [weak self] time in
                MainActor.assumeIsolated { self?.playhead = time.seconds }
            }
            self.player = player
        }
        playhead = seconds
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player?.play()
    }

    /// Stops the video where it is and keeps it there: nothing starts it again but a click.
    public func pausePlayer() {
        player?.pause()
    }

    public func closePlayer() {
        player?.pause()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player = nil
    }

    private var terminalRequest: NotesRequest? { runner == nil ? request : runner?.request }
    public var resumeTitle: String { L10n.format("continue_in", terminalRequest?.engine.name ?? "Claude") }

    var proposalsResumeText: String? {
        guard let request = terminalRequest else { return nil }
        return L10n.format("reopens_this_read_only_sessions_context", resumeTitle, request.projectName, request.accountName, request.engine.name)
    }

    public var resumeCommand: String? { resumeCommand(binary: runner?.resolvedCodex) }

    private func resumeCommand(binary: String?) -> String? {
        guard let request = terminalRequest, let sessionId, !isRunning else { return nil }
        if request.engine == .codex { return CodexCommands.resume(request: request, id: sessionId, binary: binary) }
        return ClaudeCommands.resume(
            projectRoot: request.projectRoot, accountConfigDir: request.accountConfigDir, sessionId: sessionId)
    }

    public var manualCommand: String? { manualCommand(binary: runner?.resolvedCodex) }

    private func manualCommand(binary: String?) -> String? {
        guard let request = terminalRequest, !isRunning else { return nil }
        if let runner, case .failed(let failure) = runner.state, failure.kind == .codexLogin {
            return CodexCommands.login(request: request, binary: binary)
        }
        return request.manualCommand(callFolder: callFolder.path, codexBinary: binary)
    }

    /// "Continua in Claude": the same session in a new iTerm tab; without iTerm the command goes to the clipboard.
    public func continueInTerminal() {
        openUsingResolvedBinary(resumeCommand(binary:))
    }

    /// "Apri in iTerm" of the error states: the manual run, where login or limits can be sorted out.
    public func openManualRun() {
        openUsingResolvedBinary(manualCommand(binary:))
    }

    private func openUsingResolvedBinary(_ command: @escaping (String?) -> String?) {
        Task {
            let binary = terminalRequest?.engine == .codex
                ? await NotesExecutables.codexForTerminal(resolved: runner?.resolvedCodex) : nil
            if let text = command(binary) { open(text) }
        }
    }

    private func open(_ command: String) {
        Task {
            do {
                try await ClaudeCommands.openInITerm(command)
            } catch {
                ClaudeCommands.copy(command)
                commandCopied = true
            }
        }
    }

    public func openMinute() {
        guard let files else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: files.minute))
    }

    public func copySummary() {
        guard let notes else { return }
        let date = start.map { NotesFormat.dayAndRange(start: $0, end: $0.addingTimeInterval(duration)) }
        ClaudeCommands.copy(notes.summaryText(title: title, date: date, speakers: speakerStyles))
    }

    public func showInFinder() {
        let minute = files.map { URL(fileURLWithPath: $0.minute) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        NSWorkspace.shared.activateFileViewerSelecting([minute ?? callFolder])
    }

    public func showLog() {
        let log = failure?.logURL ?? runRecord.map { URL(fileURLWithPath: $0.log) }
            ?? callFolder.appendingPathComponent(CallFile.log)
        NSWorkspace.shared.open(log)
    }

    /// Set by the app: a run that failed on the project or on Claude goes back to the project choice instead.
    @ObservationIgnored public var onRetry: (() -> Void)?

    public func retry() {
        if let onRetry { onRetry() } else { runner?.retry() }
    }

    /// "Riprova la minuta": the runner places the drafts already written when they pass, else writes them again.
    public func retryMinute() { runner?.retry() }

    // MARK: - Files

    nonisolated static func video(meta: CallMeta?, folder: URL) -> URL? {
        if meta?.videoState == .deleted { return nil }
        let candidates = [meta?.video, folder.appendingPathComponent(CallFile.video).path].compactMap { $0 }
        return candidates.first { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Up to `count` frames spread over the call: for each slot, the frame nearest to its middle.
    nonisolated static func pick(_ frames: [FramesManifest.Frame], count: Int, duration: Double) -> [FramesManifest.Frame] {
        let sorted = frames.sorted { $0.tS < $1.tS }
        guard sorted.count > count, duration > 0 else { return sorted }
        var picked: [FramesManifest.Frame] = []
        for slot in 0..<count {
            let target = (Double(slot) + 0.5) * duration / Double(count)
            if let nearest = sorted.min(by: { abs($0.tS - target) < abs($1.tS - target) }),
                picked.last != nearest
            {
                picked.append(nearest)
            }
        }
        return picked
    }

    nonisolated static func thumbnail(_ url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 240] as CFDictionary)
        else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

extension NotesDocument {
    /// "Copia riassunto": title and date, In breve, then decisions, actions and open questions with their moments.
    func summaryText(title: String, date: String?, speakers: [String: SpeakerStyle]) -> String {
        let clock = { (s: Double?) in s.map { " [\(NotesFormat.clock($0, callDuration: call.durationS))]" } ?? "" }
        var lines = [[title, date].compactMap { $0 }.joined(separator: " · ")]
        if !summary.isEmpty { lines += ["", L10n.text("summary"), summary.joined(separator: " ")] }
        if !decisions.isEmpty {
            lines += ["", L10n.text("decisions")] + decisions.enumerated().map { "\($0 + 1). \($1.text)\(clock($1.atS))" }
        }
        if !actions.isEmpty {
            lines += ["", L10n.text("actions")]
                + actions.map { action in
                    let owner = action.owner.map { speakers[$0]?.name ?? $0 } ?? L10n.text("unassigned")
                    return "- \(owner): \(action.text)\(clock(action.atS))"
                }
        }
        if !openQuestions.isEmpty {
            lines += ["", L10n.text("open_questions")] + openQuestions.map { "- \($0.text)\(clock($0.atS))" }
        }
        return lines.joined(separator: "\n")
    }
}
