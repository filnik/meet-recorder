import AppKit
@_spi(Rendering) import MeetRecorderUI
import SwiftUI

// Renders light and dark PNGs. Set MEET_RECORDER_RENDER_LANGUAGE to en or it.

let language = ProcessInfo.processInfo.environment["MEET_RECORDER_RENDER_LANGUAGE"] ?? "en"
guard ["en", "it"].contains(language) else {
    FileHandle.standardError.write(Data("Use MEET_RECORDER_RENDER_LANGUAGE=en or it.\n".utf8))
    exit(2)
}
let outputDir = URL(
    fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "renders", isDirectory: true
)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
_ = NSApplication.shared
var written = 0

@MainActor func render<V: View>(_ name: String, commandMenuOpen: Bool = false, @ViewBuilder _ make: () -> V) {
    withUIRenderLanguage(language) {
        L10n.$bundle.withValue(L10n.resources(for: language)) {
            renderVariants(name, commandMenuOpen: commandMenuOpen, make)
        }
    }
}

@MainActor private func renderVariants<V: View>(_ name: String, commandMenuOpen: Bool, _ make: () -> V) {
    for dark in [false, true] {
        let view = make()
            .environment(\.renderOptions, RenderOptions(isStatic: true, commandMenuOpen: commandMenuOpen))
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.locale, L10n.locale)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let file = outputDir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            print("could not render \(file.lastPathComponent)")
            continue
        }
        do {
            try data.write(to: file)
            written += 1
        } catch {
            print("could not write \(file.path): \(error)")
        }
    }
}

// MARK: Scenery

func hex(_ value: UInt32, _ alpha: Double = 1) -> Color {
    Color(.sRGB, red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255, opacity: alpha)
}

struct Wallpaper: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(
            colors: scheme == .dark ? [hex(0x1C2333), hex(0x2A3448), hex(0x2F2A40)] : [hex(0xDBE4EF), hex(0xC3D0E2), hex(0xD6D1E6)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}

/// The menu bar with the item highlighted, and the popover hanging under it.
struct PopoverScene<Content: View>: View {
    var state: MenuBarState
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 0) {
                Spacer()
                MenuBarLabelView(state: state)
                    .background(dark ? Color.white.opacity(0.2) : Color.black.opacity(0.12), in: .rect(cornerRadius: 7))
                    .padding(.trailing, 150)
            }
            .frame(height: 24)
            .background(dark ? Color.black.opacity(0.25) : Color.white.opacity(0.35))
            content
                .background(dark ? hex(0x28282C, 0.96) : hex(0xF0F0F3, 0.96), in: .rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(dark ? Color.white.opacity(0.12) : Color.black.opacity(0.12), lineWidth: 0.5) }
                .compositingGroup()
                .shadow(color: .black.opacity(0.25), radius: 20, y: 14)
                .padding(.trailing, 60)
        }
        .padding(.bottom, 40)
        .frame(width: 560)
        .background(Wallpaper())
    }
}

/// A recap row alone, on the popover background.
struct RowScene<Content: View>: View {
    var width: CGFloat = 360
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content
            .frame(width: width)
            .padding(20)
            .background(scheme == .dark ? hex(0x28282C) : hex(0xECECF0))
    }
}

/// A window with traffic lights and a title, on the wallpaper.
struct WindowScene<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) {
            ZStack {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(dark ? hex(0xF5F5F7) : hex(0x1D1D1F))
                HStack(spacing: 8) {
                    Circle().fill(hex(0xFF5F57)).frame(width: 12, height: 12)
                    Circle().fill(dark ? hex(0x4A4A4E) : hex(0xD4D4D8)).frame(width: 12, height: 12)
                    Circle().fill(dark ? hex(0x4A4A4E) : hex(0xD4D4D8)).frame(width: 12, height: 12)
                    Spacer()
                }
                .padding(.leading, 16)
            }
            .frame(height: 40)
            content
        }
        .background(dark ? hex(0x2A2A2D) : hex(0xF2F2F4), in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.28), radius: 30, y: 22)
        .padding(50)
        .background(Wallpaper())
    }
}

/// The pill on the wallpaper, under a strip of menu bar.
struct PillScene<Content: View>: View {
    var width: CGFloat = 520
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(scheme == .dark ? Color.black.opacity(0.25) : Color.white.opacity(0.35)).frame(height: 24)
            content.padding(.leading, 40).padding(.top, 14)
            Spacer(minLength: 0)
        }
        .frame(width: width, alignment: .leading)
        .frame(minHeight: 120, alignment: .top)
        .padding(.bottom, 20)
        .background(Wallpaper())
    }
}

let ignore = ActionSink.ignore
let orbit = MockData.orbit

@MainActor func popover(_ model: MenuModel) -> some View {
    PopoverScene(state: model.menuBarState) { PopoverView(model: model, onAction: ignore) }
}

// MARK: Documentation walkthrough

let pilot = CallHeader(title: "Foldfin pilot review", code: nil)
let pilotProject = ProjectOption(name: "foldfin-pilot", path: "~/Projects/foldfin-pilot", accountConfigDir: nil)

render("docs-call-detected") {
    PillScene(width: 600) {
        PillView(model: PillModel(prompt: CallPrompt(id: "pilot", header: pilot)), onAction: ignore)
    }
}

render("docs-call-recap") {
    let start = MockData.date(7, 9, 45)
    let recap = RecapModel(
        id: "foldfin-pilot", header: pilot, start: start, end: start.addingTimeInterval(1_100),
        videoBytes: 146_000_000, audioBytes: 17_000_000, frames: 6, preview: .placeholder,
        quarantineUntil: MockData.date(14, 9, 45), selectedProjectPath: pilotProject.path,
        question: "How many racks are in the pilot?\nWhat has to pass before shipping?")
    RowScene(width: 410) {
        RecapRowView(recap: recap, projects: [pilotProject], now: MockData.now)
    }
}

// MARK: Menu bar item

render("menubar-states") {
    let states: [(String, MenuBarState)] = [
        (L10n.text("waiting_for_meet"), MenuBarState(activity: .idle)),
        (L10n.text("recording"), MenuBarState(activity: .recording(elapsed: 768))),
        (L10n.text("call_detected_record"), MenuBarState(activity: .asking)),
        (L10n.text("saving_final_files"), MenuBarState(activity: .saving)),
        (L10n.text("recording_9_59_59"), MenuBarState(activity: .recording(elapsed: 35999))),
        (L10n.text("discreet_waiting"), MenuBarState(activity: .idle, mode: .discreet)),
        (L10n.text("discreet_recording"), MenuBarState(activity: .recording(elapsed: 768), mode: .discreet)),
    ]
    VStack(alignment: .leading, spacing: 10) {
        ForEach(states, id: \.0) { caption, state in
            HStack {
                Text(caption).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 200, alignment: .leading)
                Spacer()
                MenuBarLabelView(state: state).frame(height: 24)
            }
            .padding(.horizontal, 10)
            .background { Wallpaper().clipShape(.rect(cornerRadius: 8)) }
        }
    }
    .padding(16)
    .frame(width: 420)
    .background(PaletteBackground())
}

/// The four marks, light on the left and dark on the right, in one image.
struct MenuBarMarks: View {
    var body: some View {
        let states: [(String, MenuBarState)] = [
            (L10n.text("waiting"), MenuBarState(activity: .idle)),
            (L10n.text("call_detected"), MenuBarState(activity: .asking)),
            (L10n.text("recording"), MenuBarState(activity: .recording(elapsed: 754))),
            (L10n.text("saving"), MenuBarState(activity: .saving)),
        ]
        HStack(spacing: 0) {
            ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(states, id: \.0) { caption, state in
                        HStack {
                            Text(caption).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                            Spacer()
                            MenuBarLabelView(state: state).frame(height: 24)
                        }
                        .padding(.horizontal, 10)
                        .background { Wallpaper().clipShape(.rect(cornerRadius: 8)) }
                    }
                }
                .padding(16)
                .frame(width: 260)
                .background(PaletteBackground())
                .environment(\.colorScheme, scheme)
            }
        }
    }
}

render("menubar-marks") { MenuBarMarks() }

/// Both modes in every state, in the scheme of the render: the board of "Modalità".
struct MenuBarModes: View {
    var body: some View {
        let states: [(String, MenuBarState.Activity)] = [
            (L10n.text("waiting"), .idle), (L10n.text("call_detected"), .asking), (L10n.text("recording"), .recording(elapsed: 768)), (L10n.text("saving"), .saving),
        ]
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                Text(L10n.text("normal")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text(L10n.text("discreet")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
            ForEach(states, id: \.0) { caption, activity in
                GridRow {
                    Text(caption).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                    ForEach(RecordingModeChoice.allCases, id: \.self) { mode in
                        MenuBarLabelView(state: MenuBarState(activity: activity, mode: mode))
                            .frame(width: 90, height: 24)
                            .background { Wallpaper().clipShape(.rect(cornerRadius: 8)) }
                    }
                }
            }
        }
        .padding(16)
        .background(PaletteBackground())
    }
}

render("menubar-modes") { MenuBarModes() }

struct PaletteBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { scheme == .dark ? hex(0x1E1E20) : hex(0xF5F5F7) }
}

// MARK: Popover

render("popover-idle") { popover(MockData.menu(session: .idle)) }
render("popover-first-idle") { popover(MockData.menu(session: .idle, older: [])) }
render("popover-recording") { popover(MockData.menu(session: .recording(MockData.recording()))) }
render("popover-recording-discreet") {
    popover(MockData.menu(
        session: .recording(MockData.recording(mode: .discreet, remember: RememberInfo(checked: true, label: "abc-defg-hij", isCode: true))),
        callMode: .discreet))
}
render("popover-remember-name") {
    popover(MockData.menu(
        session: .recording(MockData.recording(
            CallHeader(title: "Design review", code: nil), mode: .discreet,
            remember: RememberInfo(checked: true, label: "Design review", isCode: false))),
        callMode: .discreet))
}
render("popover-rec-max") {
    popover(MockData.menu(session: .recording(MockData.recording(elapsed: 35999))))
}
render("popover-saving") { popover(MockData.menu(session: .saving(orbit))) }
render("popover-recap") { popover(MockData.menu(session: .idle, last: MockData.recap())) }
render("popover-interrupted") { popover(MockData.menu(session: .idle, last: MockData.recap(interrupted: true))) }
render("popover-asking-pill-hidden") {
    popover(MockData.menu(session: .asking(CallPrompt(id: "q", header: orbit)), pillHidden: true))
}
render("popover-recording-pill-hidden") {
    popover(MockData.menu(session: .recording(MockData.recording()), pillHidden: true))
}
render("popover-denied") { popover(MockData.menu(session: .permissionDenied)) }
render("popover-asking") { popover(MockData.menu(session: .asking(CallPrompt(id: "q", header: orbit)))) }
render("popover-asking-declined") {
    popover(MockData.menu(session: .asking(CallPrompt(id: "q", header: orbit, declined: true))))
}
render("popover-back-to-back") {
    popover(MockData.menu(
        session: .recording(MockData.recording(MockData.longTitle, elapsed: 42, frames: 2, bytes: 3_000_000)),
        last: MockData.recap()
    ))
}
/// Newest first: notes ready, nothing to say, a failed move, no title.
@MainActor func recordings() -> [RecapModel] {
    [
        MockData.call(orbit, start: MockData.date(7, 9, 45), minutes: 46, notesRun: .done, seen: false),
        MockData.call(CallHeader(title: "Design review", code: "kmn-pqrs-tuv"), start: MockData.date(6, 16, 30), minutes: 52),
        MockData.call(MockData.longTitle, start: MockData.date(4, 15, 0), minutes: 178, video: .moveFailed(.diskFull)),
        MockData.call(MockData.codeOnly, start: MockData.date(3, 17, 0), minutes: 25),
    ]
}
@MainActor func recordingsTab(_ calls: [RecapModel], open: CallID? = nil, updates: UpdateCheck = .ready) -> MenuModel {
    let model = MockData.menu(session: .idle, older: calls)
    model.tab = .recordings
    model.openRecording = open
    model.updates = updates
    return model
}
render("popover-recording-old-calls") {
    popover(MockData.menu(session: .recording(MockData.recording()), older: Array(recordings().prefix(3))))
}
render("popover-recordings") { popover(recordingsTab(recordings())) }
render("popover-recordings-open") {
    let calls = recordings()
    return popover(recordingsTab(calls, open: calls[1].id))
}
render("popover-recordings-states") {
    let title = MockData.longTitle
    return popover(recordingsTab([
        MockData.call(orbit, start: MockData.date(7, 9, 45), minutes: 46, video: .moving(progress: 0.63)),
        MockData.call(title, start: MockData.date(6, 18, 0), minutes: 30, video: .restoreFailed(.diskFull)),
        MockData.call(title, start: MockData.date(6, 16, 0), minutes: 30, notesRun: .running),
        MockData.call(title, start: MockData.date(5, 16, 0), minutes: 30, notesRun: .failed, seen: false),
        MockData.call(title, start: MockData.date(4, 16, 0), minutes: 30, interrupted: true, seen: false),
        MockData.call(title, start: MockData.date(3, 16, 0), minutes: 30, question: "Which racks go first?"),
        MockData.call(title, start: MockData.date(3, 9, 0), minutes: 30),
    ]))
}
render("popover-local-build") {
    let model = MockData.menu(session: .idle)
    model.updates = .unavailable
    return popover(model)
}
render("popover-rec-long") {
    popover(MockData.menu(session: .recording(MockData.recording(MockData.longTitle, elapsed: 10693, frames: 1024, bytes: 1_400_000_000))))
}
render("popover-rec-notitle") {
    popover(MockData.menu(session: .recording(MockData.recording(MockData.codeOnly, elapsed: 42, frames: 2, bytes: 3_000_000))))
}
render("popover-notes-slot") {
    popover(MockData.menu(session: .idle, last: MockData.recap(video: .saved(MockData.savedVideo), notes: .started)))
        .environment(\.notesSlots, NotesSlots(
            row: { _ in AnyView(Text(L10n.text("notes_package_progress_and_stop")).font(.system(size: 12)).foregroundStyle(.secondary)) },
            status: { AnyView(Text(L10n.text("notes_package_status")).font(.system(size: 12)).foregroundStyle(.secondary)) }
        ))
}

// MARK: Recap row

let rowStates: [(String, @MainActor () -> RecapModel)] = [
    ("recap-ready", { MockData.recap() }),
    ("recap-moving", { MockData.recap(video: .moving(progress: 0.63)) }),
    ("recap-saved", { MockData.recap(video: .saved(MockData.savedVideo), question: "Abbiamo fissato la data del rilascio?") }),
    ("recap-copied", { MockData.recap(video: .saved(MockData.savedVideo), feedback: .commandCopied) }),
    ("recap-not-saved", { MockData.recap(video: .notSaved) }),
    ("recap-err-disk", { MockData.recap(video: .moveFailed(.diskFull)) }),
    ("recap-err-gone", {
        MockData.recap(video: .moveFailed(.folderGone(URL(fileURLWithPath: "/demo-home/recorder/Documents/Call"))))
    }),
    ("recap-err-restore", { MockData.recap(video: .restoreFailed(.diskFull)) }),
    ("recap-err-resave", { MockData.recap(video: .saved(MockData.savedVideo), saveError: .diskFull) }),
    ("recap-err-iterm", { MockData.recap(feedback: .itermUnavailable) }),
    ("recap-interrupted", { MockData.recap(interrupted: true) }),
    ("recap-notitle", { MockData.recap(MockData.codeOnly) }),
    ("recap-nopreview", { MockData.recap(preview: .none) }),
]
for (name, make) in rowStates {
    render(name) { RowScene { RecapRowView(recap: make(), projects: MockData.projects, now: MockData.now) } }
}
render("recap-menu", commandMenuOpen: true) {
    RowScene { RecapRowView(recap: MockData.recap(), projects: MockData.projects, now: MockData.now) }
}
render("recap-long", commandMenuOpen: true) {
    RowScene { RecapRowView(recap: MockData.recap(MockData.longTitle), projects: MockData.projects, now: MockData.now) }
}

// MARK: Pill

render("pill-default") { PillScene { PillView(model: PillModel(elapsed: 768, micDB: -42, callDB: -21), onAction: ignore) } }
render("pill-collapsed") { PillScene { PillView(model: PillModel(elapsed: 768, isCollapsed: true), onAction: ignore) } }
render("pill-long") { PillScene { PillView(model: PillModel(elapsed: 10693, micDB: -30, callDB: -12), onAction: ignore) } }
render("pill-prompt") { PillScene { PillView(model: PillModel(prompt: CallPrompt(id: "q", header: orbit)), onAction: ignore) } }
render("pill-prompt-discreet") {
    PillScene { PillView(model: PillModel(prompt: CallPrompt(id: "q", header: orbit, mode: .discreet)), onAction: ignore) }
}
render("pill-prompt-long-discreet") {
    PillScene { PillView(model: PillModel(prompt: CallPrompt(id: "q", header: MockData.longTitle, mode: .discreet)), onAction: ignore) }
}
render("pill-prompt-long") {
    PillScene { PillView(model: PillModel(prompt: CallPrompt(id: "q", header: MockData.longTitle)), onAction: ignore) }
}
render("pill-end") {
    PillScene(width: 640) { PillView(model: PillModel(elapsed: 2760, endPrompt: EndPrompt(id: "e", closesAt: Date().addingTimeInterval(7.4))), onAction: ignore) }
}
render("pill-end-waiting") {
    PillScene(width: 640) { PillView(model: PillModel(elapsed: 2760, endPrompt: EndPrompt(id: "e", closesAt: nil)), onAction: ignore) }
}
render("pill-end-discreet") {
    PillScene(width: 640) {
        PillView(model: PillModel(elapsed: 2760, endPrompt: EndPrompt(id: "e", closesAt: Date().addingTimeInterval(3.6)), mode: .discreet), onAction: ignore)
    }
}
render("pill-end-waiting-discreet") {
    PillScene(width: 640) { PillView(model: PillModel(elapsed: 2760, endPrompt: EndPrompt(id: "e", closesAt: nil), mode: .discreet), onAction: ignore) }
}
render("pill-marker") {
    PillScene {
        PillView(model: PillModel(elapsed: 750, micDB: -42, callDB: -21, marker: MarkerDraft(at: 750, note: "data rilascio")), onAction: ignore)
    }
}

// MARK: Windows

render("settings") { WindowScene(title: L10n.text("settings")) { SettingsView(model: MockData.settings(), onAction: ignore) } }
render("settings-narrow") {
    WindowScene(title: L10n.text("settings")) {
        let settings = MockData.settings()
        settings.projects = [ProjectSetting(name: "orbit-app", path: "~/Documents/projects/orbit-app",
                                            accountConfigDir: "~/.codex/helios", engine: .codex)]
        return SettingsView(model: settings, onAction: ignore)
            .environment(\.dynamicTypeSize, .accessibility3)
            .frame(width: 400)
    }
}
render("setup-projects-narrow") {
    WindowScene(title: "Meet Recorder") {
        let settings = MockData.settings()
        settings.projects = [ProjectSetting(name: "orbit-app", path: "~/Documents/projects/orbit-app",
                                            accountConfigDir: "~/.claude-demo")]
        let model = SetupModel(state: SetupState(step: .projects))
        model.accountChecks["~/.claude-demo"] = .ready
        return SetupView(model: model, settings: settings, onAction: ignore)
            .environment(\.dynamicTypeSize, .accessibility3)
            .frame(width: 400, height: 600)
    }
}
render("settings-discreet") {
    WindowScene(title: L10n.text("settings")) {
        SettingsView(model: MockData.settings(recordingMode: .discreet, autoClose: false, rememberedMeetings: []), onAction: ignore)
    }
}
render("settings-13-inch") {
    WindowScene(title: L10n.text("settings")) {
        SettingsView(model: MockData.settings(), loginItem: LoginItemModel(service: RenderLoginItem(.enabled)), onAction: ignore)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: SettingsView.idealSize.width, height: 740, alignment: .top)
            .clipped()
    }
}
render("settings-remembered-many") {
    WindowScene(title: L10n.text("settings")) {
        let meetings = (1...15).map { index in
            RememberedMeetingRow(id: "example-\(index)", name: L10n.format("sample_meeting", index), code: nil,
                                 mode: index.isMultiple(of: 2) ? .normal : .discreet)
        }
        let model = SettingsModel(projects: [], accountChoices: [], defaultSaveFolder: "/tmp/video-di-prova",
                                  quarantineDays: 7, rememberedMeetings: meetings)
        SettingsView(model: model, loginItem: LoginItemModel(service: RenderLoginItem(.enabled)), onAction: ignore)
    }
}
@MainActor private final class RenderLoginItem: LoginItemService {
    var status: LoginItemStatus
    let fails: Bool

    init(_ status: LoginItemStatus, fails: Bool = false) {
        self.status = status
        self.fails = fails
    }

    func register() throws {
        if fails { throw CocoaError(.featureUnsupported) }
        status = .enabled
    }

    func unregister() { status = .disabled }
    func openApprovalSettings() {}
}

@MainActor private func setupFrame(
    _ name: String, _ step: SetupStep, notes: Bool = true, large: Bool = false,
    login: LoginItemStatus = .enabled, loginError: Bool = false,
    loginItemChoice: Bool? = nil, hasUpdater: Bool = true, size: CGSize? = nil,
    configure: (SetupModel, SettingsModel) -> Void = { _, _ in }
) {
    render("setup-\(name)") {
        WindowScene(title: "Meet Recorder") {
            let model = SetupModel(state: SetupState(step: step, includesNotes: notes, loginItemChoice: loginItemChoice))
            let settings = MockData.settings()
            let loginItem = LoginItemModel(service: RenderLoginItem(login, fails: loginError))
            if loginError { loginItem.setEnabled(true) }
            let projectName = L10n.text("sample_project_slug")
            settings.projects = [ProjectSetting(name: projectName, path: "~/Documents/projects/\(projectName)",
                                                accountConfigDir: "~/.claude-demo")]
            settings.accountChoices = [nil, "~/.claude-demo"]
            settings.hasUpdater = hasUpdater
            model.permissions = Dictionary(uniqueKeysWithValues: PermissionKind.allCases.map { ($0, .granted) })
            if let kind = step.permission { model.permissions[kind] = .notDetermined }
            model.tools = [.claude: .ready, .account: .ready, .codex: .ready, .codexAccount: .ready,
                           .whisper: .ready, .python: .ready]
            model.toolDetails = [.claude: "~/.local/bin/claude", .codex: "/opt/homebrew/bin/codex",
                                 .whisper: "/opt/homebrew/bin/whisper-cli", .python: "/opt/homebrew/bin/python3"]
            model.accountChecks = ["": .ready, "~/.claude-demo": .ready]
            model.codexAccountChecks = ["": .ready]
            model.claudeLoginCommands = ["": "claude", "~/.claude-demo": "CLAUDE_CONFIG_DIR=~/.claude-demo claude"]
            model.codexLoginCommands = ["": "env -u CODEX_API_KEY -u OPENAI_API_KEY CODEX_HOME=~/.codex codex login"]
            model.download = .cached(vadUnavailable: false)
            model.skills = [SetupSkillLocation(path: "~/.claude/skills/call-notes", check: .ready)]
            configure(model, settings)
            return SetupView(model: model, settings: settings, loginItem: loginItem, onAction: ignore)
                .environment(\.dynamicTypeSize, large ? .accessibility3 : .large)
                .frame(width: size?.width, height: size?.height)
        }
    }
}

for (step, key, kind) in [(SetupStep.screen, "screen", PermissionKind.screenRecording),
                          (.microphone, "mic", .microphone), (.notifications, "notif", .notifications)] {
    setupFrame("\(key)-ready", step)
    setupFrame("\(key)-waiting", step) { model, _ in model.requesting = kind }
    setupFrame("\(key)-denied", step) { model, _ in model.permissions[kind] = .denied }
    setupFrame("\(key)-granted", step) { model, _ in
        model.permissions[kind] = .granted
    }
}
for (step, key) in [(SetupStep.screen, "screen"), (.microphone, "mic"), (.notifications, "notif"),
                    (.tools, "tools"), (.projects, "projects"), (.preferences, "preferences")] {
    setupFrame("minimum-width-\(key)", step, size: CGSize(width: SetupView.minimumSize.width, height: 800))
}
setupFrame("minimum-projects", .projects, size: SetupView.minimumSize)

setupFrame("screen-relaunch", .screen) { model, _ in
    model.permissions[.screenRecording] = .denied
    model.state.requireRestart(true)
}
setupFrame("screen-large", .screen, large: true)

setupFrame("tools-ready", .tools)
setupFrame("tools", .tools) { model, _ in
    model.tools[.whisper] = .missing
    model.toolDetails[.whisper] = nil
}
setupFrame("tools-missing", .tools) { model, _ in
    for tool in SetupTool.allCases { model.tools[tool] = .missing }
    model.toolDetails = [:]
    model.accountChecks = ["": .missing, "~/.claude-demo": .missing]
    model.codexAccountChecks = ["": .missing]
}
setupFrame("tools-checking", .tools) { model, _ in
    for tool in SetupTool.allCases { model.tools[tool] = .checking }
    model.toolDetails = [:]
}
setupFrame("tools-login", .tools) { model, _ in
    model.tools[.account] = .missing
    model.accountChecks[""] = .missing
}
setupFrame("tools-failed", .tools) { model, _ in model.tools[.whisper] = .failed }
setupFrame("tools-codex", .tools) { model, _ in
    model.tools[.account] = .missing
    model.accountChecks = ["": .missing, "~/.claude-demo": .missing]
}

for (name, state) in [
    ("ready", SetupDownloadState.missing),
    ("download", .downloading(.init(name: SetupDownloadState.speechFile, written: 339_000_000, total: 547_000_000))),
    ("indeterminate", .downloading(.init(name: SetupDownloadState.speechFile, written: 339_000_000))),
    ("cancelling", .cancelling), ("cancelled", .cancelled(written: 339_000_000)),
    ("cached", .cached(vadUnavailable: false)), ("done", .ready(vadUnavailable: false)),
    ("without-vad", .ready(vadUnavailable: true)), ("offline", .offline), ("failed", .failed)
] {
    setupFrame("tools-model-\(name)", .tools) { model, _ in model.download = state }
}

for (name, check) in [("missing", SetupCheck.missing), ("copying", .missing), ("invalid", .failed)] {
    setupFrame("projects-skill-\(name)", .projects) { model, _ in
        model.skills[0].check = check
        model.copyingSkill = name == "copying"
    }
}

setupFrame("projects-empty", .projects) { _, settings in settings.projects = [] }
setupFrame("projects-ready", .projects) { model, settings in
    settings.projects.append(ProjectSetting(name: "orbit-app", path: "~/Documents/projects/orbit-app",
                                            accountConfigDir: nil, engine: .codex))
    model.skills.append(SetupSkillLocation(
        path: "~/Library/Application Support/MeetRecorder/skills/call-notes", check: .ready))
}
setupFrame("projects-notfound", .projects) { model, settings in
    model.unavailableProjects = Set(settings.projects.map(\.id))
}
for (name, check) in [("shared-signed-out", SetupCheck.missing), ("shared-ready", .ready)] {
    setupFrame("projects-\(name)", .projects) { model, settings in
        settings.projects.append(ProjectSetting(name: "orbit-app", path: "~/Documents/projects/orbit-app",
                                                accountConfigDir: "~/.claude-demo"))
        model.accountChecks["~/.claude-demo"] = check
    }
}
setupFrame("projects-long", .projects) { _, settings in
    let names = ["progetto-esempio", "progetto-esempio", "跨语言项目资料", "trascrizionechiamatecommercialieuropa2026", "onboarding", "orbit-app"]
    settings.projects = (0..<14).map { index in
        let name = names[index % names.count]
        return ProjectSetting(name: name, path: "~/Documents/projects/area-\(index)/materiali/fase-2026/\(name)",
                       accountConfigDir: index.isMultiple(of: 2) ? "~/.claude-demo" : nil)
    }
}

setupFrame("preferences", .preferences)
for (label, hasUpdater) in [("local", false), ("release", true)] {
    setupFrame("prefs-first-\(label)", .preferences, login: .disabled, loginItemChoice: true, hasUpdater: hasUpdater)
    render("settings-\(label)") {
        WindowScene(title: L10n.text("settings")) {
            let settings = MockData.settings()
            settings.hasUpdater = hasUpdater
            return SettingsView(model: settings, loginItem: LoginItemModel(service: RenderLoginItem(.enabled)), onAction: ignore)
        }
    }
}
setupFrame("prefs-new", .preferences, login: .disabled) { _, settings in settings.automaticallyChecksForUpdates = false }
setupFrame("prefs-discreta", .preferences) { _, settings in settings.recordingMode = .discreet }
setupFrame("prefs-autoclose-off", .preferences) { _, settings in settings.autoClose = false }
setupFrame("prefs-login-approval", .preferences, login: .requiresApproval)
setupFrame("prefs-login-error", .preferences, login: .disabled, loginError: true)
setupFrame("prefs-large", .preferences, large: true) { _, settings in settings.recordingMode = .discreet }
setupFrame("short-preferences", .preferences, notes: false)

setupFrame("prefs-automatico", .preferences) { _, settings in
    settings.recordingStart = .automatic
}
render("setup-settings-reopen") {
    WindowScene(title: L10n.text("settings")) {
        SettingsView(model: MockData.settings(), loginItem: LoginItemModel(service: RenderLoginItem(.enabled)), onAction: ignore)
    }
}

print("wrote \(written) PNG files to \(outputDir.path)")
