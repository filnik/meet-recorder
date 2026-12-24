import Foundation
import MeetRecorderCore
import MeetRecorderNotes
import MeetRecorderUI

/// Reads the call folders under `~/Movies/Meet` into the UI's models.
public enum CallLibrary {
    /// What one call folder holds, read once.
    public struct Call: Sendable {
        public var folder: URL
        public var meta: MeetRecorderCore.CallMeta
        public var videoBytes: Int64
        public var audioBytes: Int64
        public var frames: Int
        public var preview: PreviewFrame

        public var header: CallHeader { CallLibrary.header(meta) }
        public var end: Date { meta.end ?? meta.start.addingTimeInterval(meta.durationS) }
    }

    public static func header(_ meta: MeetRecorderCore.CallMeta) -> CallHeader {
        CallHeader(title: meta.title, code: meta.meetCode)
    }

    public static func read(_ folder: URL) -> Call? {
        let callFolder = CallFolder(url: folder)
        guard let meta = try? callFolder.readMeta() else { return nil }
        let manifest = try? JSON.read(MeetRecorderCore.FramesManifest.self, from: callFolder.framesManifest)
        let videoPath = meta.videoState == .saved ? meta.video.map { URL(fileURLWithPath: $0) } : callFolder.video
        let frames = manifest?.frames ?? []
        // The first frame of the Meet window, else any.
        let previewFile = (frames.first { $0.source == nil } ?? frames.first).map { folder.appendingPathComponent($0.file) }
        return Call(
            folder: folder, meta: meta, videoBytes: videoPath.map(size) ?? 0, audioBytes: size(callFolder.whisperAudio),
            frames: manifest?.frameCount ?? frames.count,
            preview: previewFile.flatMap { exists($0) ? .image($0) : nil } ?? .none)
    }

    /// The recap row of a finished call.
    @MainActor
    public static func recap(_ call: Call, projects: [ProjectOption], selectedProject: String?) -> RecapModel {
        let project = projects.first { $0.path == selectedProject } ?? projects.first
        let recap = RecapModel(
            id: call.folder.path, header: call.header, start: call.meta.start, end: call.end,
            videoBytes: call.videoBytes, audioBytes: call.audioBytes, frames: call.frames, preview: call.preview,
            quarantineUntil: call.meta.deleteAfter,
            interruptedAt: call.meta.interruptedAtS.map { call.meta.start.addingTimeInterval($0) },
            video: videoState(call.meta), selectedProjectPath: project?.path)
        updateCommandPreview(in: recap, project: project)
        return recap
    }

    /// Where the MP4 is now: the saved path while `video_state` is saved, else the call folder's `call.mp4`.
    public static func videoLocation(_ folder: CallFolder) -> URL {
        guard let meta = try? folder.readMeta(), meta.videoState == .saved, let saved = meta.video else { return folder.video }
        return URL(fileURLWithPath: saved)
    }

    public static func videoState(_ meta: MeetRecorderCore.CallMeta) -> VideoState {
        switch meta.videoState {
        case .saved: meta.video.map { .saved(URL(fileURLWithPath: $0)) } ?? .notSaved
        // A video nobody saved is not saved, also in folders written before that was the default.
        case .deleted, .quarantine: .notSaved
        }
    }

    /// Update the menu without reading the skill or building the full command.
    @MainActor
    public static func updateCommandPreview(in recap: RecapModel, project: ProjectOption?, running: Bool = false) {
        guard let project else {
            recap.commandPreview = L10n.format("no_project_add_one_in_settings",
                                               Fmt.tildePath(MeetRecorderCore.Settings.projectsFile.path))
            recap.manualCommandAvailable = false
            return
        }
        if project.engine == .claude {
            recap.commandPreview = "cd \(ClaudeCommands.quote(expand(project.path))) && \(ClaudeCommands.claudeBinary) …"
            recap.manualCommandAvailable = true
        } else {
            let request = notesRequest(project: project, questions: [], now: .now)
            recap.manualCommandAvailable = !running && CodexCommands.canRunManually(request: request, callFolder: recap.id)
            recap.commandPreview = "codex exec …"
        }
    }

    /// "Copia comando" and "Apri in iTerm" share the complete command.
    public static func manualCommand(project: ProjectOption, callFolder: String, running: Bool = false,
                                     codexBinary: String? = nil, codexSkill: String = NotesPaths.codexSkill()) -> String? {
        let request = notesRequest(project: project, questions: [], now: .now)
        if request.engine == .codex {
            guard !running else { return nil }
            return CodexCommands.manual(request: request, callFolder: callFolder, binary: codexBinary, skill: codexSkill)
        }
        return request.manualCommand(callFolder: callFolder)
    }

    /// "Ultimi 7 giorni": the calls that started in the last `days` days, newest first, minus `excluding`.
    public static func recent(root: URL, now: Date, days: Double = 7, excluding: Set<String> = []) -> [RecentCall] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        // Ids keep the form of `root` (the listing may resolve /var into /private/var), like the recap rows' ids.
        return entries
            .map { root.appendingPathComponent($0.lastPathComponent, isDirectory: true) }
            .filter { url in
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return values?.isDirectory == true && values?.isSymbolicLink != true && !excluding.contains(url.path)
            }
            .compactMap { url -> RecentCall? in
                guard let call = read(url), now.timeIntervalSince(call.meta.start) < days * 86400 else { return nil }
                return RecentCall(
                    id: url.path, header: call.header, start: call.meta.start, deleteAfter: call.meta.deleteAfter,
                    preview: call.preview)
            }
            .sorted { $0.start > $1.start }
    }

    /// The `notes-request.json` of "Fai le note".
    public static func notesRequest(project: ProjectOption, questions: [String], now: Date) -> NotesRequest {
        let engine = NotesEngine(rawValue: project.engine.rawValue) ?? .claude
        let account = engine == .codex ? CodexCommands.account(project.accountConfigDir) : project.accountConfigDir.map(expand)
        let store: CodexCredentialStore? = account.flatMap { directory in
            engine == .codex ? .resolved(project.codexStore.flatMap(CodexCredentialStore.init(rawValue:)), account: directory) : nil
        }
        let model = project.codexModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return NotesRequest(
            questions: questions, projectRoot: expand(project.path), accountConfigDir: account,
            created: now, engine: engine, codexCredentialStore: store,
            codexModel: engine == .codex && !model.isEmpty ? model : nil,
            codexEffort: engine == .codex ? project.codexEffort : nil)
    }

    /// A failed "Salva…" in the words of the recap row.
    public static func moveFailure(_ error: Error, destination: URL) -> MoveFailure {
        let folder = destination.deletingLastPathComponent()
        if isDiskFull(error) { return .diskFull }
        if !FileManager.default.fileExists(atPath: folder.path) { return .folderGone(folder) }
        return .other((error as NSError).localizedDescription)
    }

    static func isDiskFull(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError { return true }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(isDiskFull) ?? false
    }

    public static func expand(_ path: String) -> String { (path as NSString).expandingTildeInPath }

    static func size(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Files in `frames/` while the call is recorded.
    public static func frameCount(_ folder: URL) -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("frames").path))?
            .filter { $0.hasSuffix(".jpg") }.count ?? 0
    }
}

/// Turns the core's recording state into the popover's session card.
public enum SessionMapper {
    public static func session(
        status: RecordingController.Status, header: CallHeader?, levels: LiveLevels, recordsDisplay: Bool,
        frames: Int, bytes: Int64, screenGranted: Bool, now: Date, question: CallPrompt? = nil,
        mode: RecordingModeChoice = .normal, remember: RememberInfo? = nil
    ) -> SessionState {
        let header = header ?? CallHeader(title: nil, code: nil)
        switch status {
        case .recording(let since):
            return .recording(RecordingInfo(
                header: header, elapsed: max(0, now.timeIntervalSince(since)), micDB: levels.mic, callDB: levels.call,
                frames: frames, bytes: bytes, recordsPresentedScreen: recordsDisplay, mode: mode, remember: remember))
        case .saving:
            return .saving(header)
        case .idle, .waiting:
            if let question { return .asking(question) }
            return screenGranted ? .idle : .permissionDenied
        }
    }
}
