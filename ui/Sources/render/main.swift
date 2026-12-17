import AppKit
import MeetRecorderUI
import SwiftUI

// Renders every screen and state of MeetRecorderUI to PNG, light and dark: `swift run render [output dir]`.

let outputDir = URL(
    fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "renders", isDirectory: true
)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
_ = NSApplication.shared
var written = 0

@MainActor func render<V: View>(_ name: String, commandMenuOpen: Bool = false, @ViewBuilder _ make: () -> V) {
    for dark in [false, true] {
        let view = make()
            .environment(\.renderOptions, RenderOptions(isStatic: true, commandMenuOpen: commandMenuOpen))
            .environment(\.colorScheme, dark ? .dark : .light)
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
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content
            .frame(width: 360)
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

// MARK: Menu bar item

render("menubar-states") {
    let states: [(String, MenuBarState)] = [
        ("In attesa di Meet", MenuBarState(activity: .idle)),
        ("Registrazione", MenuBarState(activity: .recording(elapsed: 768))),
        ("Call rilevata, registrare?", MenuBarState(activity: .asking)),
        ("Salvo gli ultimi file…", MenuBarState(activity: .saving)),
        ("Registrazione 9:59:59", MenuBarState(activity: .recording(elapsed: 35999))),
        ("Discreta, in attesa", MenuBarState(activity: .idle, mode: .discreet)),
        ("Discreta, registrazione", MenuBarState(activity: .recording(elapsed: 768), mode: .discreet)),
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
            ("In attesa", MenuBarState(activity: .idle)),
            ("Call rilevata", MenuBarState(activity: .asking)),
            ("Registrazione", MenuBarState(activity: .recording(elapsed: 754))),
            ("Salvataggio", MenuBarState(activity: .saving)),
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
            ("In attesa", .idle), ("Call rilevata", .asking), ("Registrazione", .recording(elapsed: 768)), ("Salvataggio", .saving),
        ]
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                Text("Normale").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text("Discreta").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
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
render("popover-first-idle") { popover(MockData.menu(session: .idle, recent: [])) }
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
render("popover-recap") { popover(MockData.menu(session: .idle, recaps: [MockData.recap()])) }
render("popover-interrupted") { popover(MockData.menu(session: .idle, recaps: [MockData.recap(interrupted: true)])) }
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
        recaps: [MockData.recap()]
    ))
}
render("popover-rec-long") {
    popover(MockData.menu(session: .recording(MockData.recording(MockData.longTitle, elapsed: 10693, frames: 1024, bytes: 1_400_000_000))))
}
render("popover-rec-notitle") {
    popover(MockData.menu(session: .recording(MockData.recording(MockData.codeOnly, elapsed: 42, frames: 2, bytes: 3_000_000))))
}
render("popover-notes-slot") {
    popover(MockData.menu(session: .idle, recaps: [MockData.recap(video: .saved(MockData.savedVideo), notes: .started)]))
        .environment(\.notesSlots, NotesSlots(
            row: { _ in AnyView(Text("[slot del pacchetto notes: fasi e Interrompi]").font(.system(size: 12)).foregroundStyle(.secondary)) },
            status: { AnyView(Text("[slot di stato del pacchetto notes]").font(.system(size: 12)).foregroundStyle(.secondary)) }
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
        MockData.recap(video: .moveFailed(.folderGone(URL(fileURLWithPath: NSHomeDirectory() + "/Documents/Call"))))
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

render("settings") { WindowScene(title: "Impostazioni") { SettingsView(model: MockData.settings(), onAction: ignore) } }
render("settings-discreet") {
    WindowScene(title: "Impostazioni") {
        SettingsView(model: MockData.settings(recordingMode: .discreet, autoClose: false, rememberedMeetings: []), onAction: ignore)
    }
}
let setupIcon = CommandLine.arguments.dropFirst(2).first.flatMap { NSImage(contentsOfFile: $0) }
for step in SetupStep.allCases {
    render("setup-\(step.rawValue)") {
        WindowScene(title: "Meet Recorder") {
            let model = SetupModel(state: SetupState(step: step))
            let settings = MockData.settings()
            let project = ProjectSetting(name: "helios-product", path: "~/Documents/projects/helios-product",
                                         accountConfigDir: "~/.claude-work")
            settings.projects = step == .projects ? [] : [project]
            settings.accountChoices = [nil, "~/.claude-work"]
            settings.automaticallyChecksForUpdates = false
            model.tools = [.claude: .ready, .account: .unverified, .whisper: .missing, .python: .ready]
            model.accountChecks = ["": .unverified, "~/.claude-work": .unverified]
            model.download = .downloading(name: "Modello di trascrizione", fraction: 0.64)
            model.skills = [SetupSkillLocation(path: "~/.claude/skills/call-notes", check: .missing),
                            SetupSkillLocation(path: "~/.claude-work/skills/call-notes", check: .missing)]
            return SetupView(model: model, settings: settings, appIcon: setupIcon, onAction: ignore)
        }
    }
}

render("setup-screen-resumed") {
    WindowScene(title: "Meet Recorder") {
        let model = SetupModel(state: SetupState(step: .screen))
        model.permissions[.screenRecording] = .granted
        return SetupView(model: model, settings: MockData.settings(), onAction: ignore)
    }
}

render("setup-finish-recording-only") {
    WindowScene(title: "Meet Recorder") {
        SetupView(model: SetupModel(state: SetupState(step: .finish, includesNotes: false)),
                  settings: MockData.settings(recordingMode: .discreet), appIcon: setupIcon, onAction: ignore)
    }
}

print("wrote \(written) PNG files to \(outputDir.path)")
