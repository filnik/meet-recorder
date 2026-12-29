import Foundation

/// The canvas data (fake names), for renders and for running the UI before the core drives it.
@MainActor
public enum MockData {
    public static let calendar = Calendar.current

    public static func date(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    public static let now = date(7, 10, 31)
    public static let orbit = CallHeader(title: "Orbit Daily", code: "abc-defg-hij")
    public static let longTitle = CallHeader(
        title: "Weekly Sync – Winter garden exhibit (Fern Lantern / Seed library) – Q1 planning",
        code: "abc-defg-hij"
    )
    public static let codeOnly = CallHeader(title: nil, code: "abc-defg-hij")

    public static let projects = [
        ProjectOption(name: "helios-product", path: "~/Documents/projects/helios/helios-product", accountConfigDir: "~/.claude-work"),
        ProjectOption(name: "fieldnote-crm", path: "~/Documents/projects/fieldnote-crm", accountConfigDir: nil),
    ]

    /// Two calls of last week, both seen.
    public static func older() -> [RecapModel] {
        [call(codeOnly, start: date(3, 17, 0), minutes: 25), call(longTitle, start: date(3, 15, 0), minutes: 178)]
    }

    public static func call(
        _ header: CallHeader, start: Date, minutes: Double, video: VideoState = .notSaved, notesRun: NotesRunStatus = .none,
        interrupted: Bool = false, seen: Bool = true, question: String = ""
    ) -> RecapModel {
        let end = start.addingTimeInterval(minutes * 60)
        return RecapModel(
            id: "~/Movies/Meet/" + Fmt.callName(start: start, header: header, calendar: calendar),
            header: header, start: start, end: end, videoBytes: Int64(minutes * 8_000_000),
            audioBytes: Int64(minutes * 920_000), frames: Int(minutes * 2), preview: .placeholder,
            quarantineUntil: start.addingTimeInterval(7 * 86400), interruptedAt: interrupted ? end : nil, video: video,
            selectedProjectPath: projects[0].path, question: question, commandPreview: command(for: header, start: start),
            notes: notesRun == .none ? .choosing : .started, notesRun: notesRun, seen: seen)
    }

    public static func recording(
        _ header: CallHeader = orbit, elapsed: TimeInterval = 12 * 60 + 48, frames: Int = 23,
        bytes: Int64 = 148_000_000, mode: RecordingModeChoice = .normal,
        remember: RememberInfo? = RememberInfo(checked: false, label: "abc-defg-hij", isCode: true)
    ) -> RecordingInfo {
        RecordingInfo(
            header: header, elapsed: elapsed, micDB: -42, callDB: -21, frames: frames, bytes: bytes,
            recordsPresentedScreen: true, mode: mode, remember: remember)
    }

    public static func command(for header: CallHeader, start: Date) -> String {
        "cd '~/Documents/projects/helios/helios-product' && CLAUDE_CONFIG_DIR='~/.claude-work' ~/.local/bin/claude '/call-notes ~/Movies/Meet/\(Fmt.callName(start: start, header: header, calendar: calendar))'"
    }

    public static func recap(
        _ header: CallHeader = orbit, video: VideoState = .notSaved,
        interrupted: Bool = false, preview: PreviewFrame = .placeholder, question: String = "",
        feedback: NotesFeedback? = nil, notes: NotesState = .choosing, saveError: MoveFailure? = nil
    ) -> RecapModel {
        let start: Date
        let end: Date
        let sizes: (Int64, Int64, Int)
        if header == longTitle {
            start = date(7, 7, 2); end = date(7, 10, 0, 13); sizes = (1_400_000_000, 163_000_000, 1024)
        } else if header == codeOnly {
            start = date(7, 11, 2, 18); end = date(7, 11, 3); sizes = (3_000_000, 1_000_000, 2)
        } else if interrupted {
            start = date(7, 9, 45); end = date(7, 10, 12); sizes = (223_000_000, 25_000_000, 51)
        } else {
            start = date(7, 9, 45); end = date(7, 10, 31); sizes = (380_000_000, 42_000_000, 87)
        }
        return RecapModel(
            id: "~/Movies/Meet/" + Fmt.callName(start: start, header: header, calendar: calendar),
            header: header, start: start, end: end, videoBytes: sizes.0, audioBytes: sizes.1, frames: sizes.2,
            preview: preview, quarantineUntil: date(14, 9, 45),
            interruptedAt: interrupted ? end : nil, video: video, saveError: saveError,
            selectedProjectPath: projects[0].path, question: question, commandPreview: command(for: header, start: start),
            notes: notes, notesFeedback: feedback
        )
    }

    public static func menu(
        session: SessionState, last: RecapModel? = nil, older: [RecapModel] = older(), pillHidden: Bool = false,
        callMode: RecordingModeChoice? = nil
    ) -> MenuModel {
        let menu = MenuModel(
            session: session, calls: [last].compactMap(\.self) + older, lastCall: last.map { LastCall(id: $0.id) },
            projects: projects, now: now, pillHidden: pillHidden, callMode: callMode)
        menu.updates = .ready
        return menu
    }

    public static let remembered = [
        RememberedMeetingRow(id: "code:abc-defg-hij", name: "Orbit Daily", code: "abc-defg-hij", mode: .discreet),
        RememberedMeetingRow(id: "name:design review", name: "Design review", code: nil, mode: .discreet),
    ]

    public static func settings(
        recordingMode: RecordingModeChoice = .normal, autoClose: Bool = true,
        rememberedMeetings: [RememberedMeetingRow] = remembered
    ) -> SettingsModel {
        SettingsModel(
            projects: projects.map { ProjectSetting(name: $0.name, path: $0.path, accountConfigDir: $0.accountConfigDir) },
            accountChoices: [nil, "~/.claude-work"],
            defaultSaveFolder: "~/Documents/Call",
            quarantineDays: 7, autoClose: autoClose, recordingMode: recordingMode, rememberedMeetings: rememberedMeetings
        )
    }

    public static let savedVideo = URL(fileURLWithPath: "/demo-home/recorder/Documents/Call/2026-12-07 0945 Orbit Daily.mp4")
}
