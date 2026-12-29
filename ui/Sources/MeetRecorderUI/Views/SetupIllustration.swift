import SwiftUI

/// Diagrams of the Mac surfaces involved in setup.
struct SetupIllustration: View {
    let model: SetupModel
    let mode: RecordingModeChoice
    let project: ProjectSetting?
    @Environment(\.colorScheme) private var scheme

    private var p: Palette { Palette.of(scheme) }
    private var step: SetupStep { model.state.step }
    private var backdrop: LinearGradient {
        LinearGradient(colors: scheme == .light
                       ? [Color(hex: 0xE6EBF3), Color(hex: 0xDCE2EC)]
                       : [Color(hex: 0x33363D), Color(hex: 0x292D36)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    private var engineCaption: String {
        if model.engineReady(.claude) && model.engineReady(.codex) { return L10n.text("claude_code_or_codex_cli") }
        if model.engineReady(.codex) { return "Codex CLI" }
        if model.engineReady(.claude) { return "Claude Code" }
        return L10n.text("claude_code_or_codex_cli")
    }

    var body: some View {
        GeometryReader { area in
            VStack {
                switch step {
                case .screen: meet
                case .microphone: tracks
                case .notifications: notifications
                case .tools: tools
                case .projects: projects
                case .preferences: modes(spacing: area.size.height > 420 ? 55 : 12)
                }
            }
            .padding(.horizontal, 24)
            .frame(width: area.size.width, height: area.size.height)
            .offset(y: -min(sceneOffset, area.size.height * 0.09))
        }
        .background(backdrop, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(p.groupEdge, lineWidth: 0.5) }
        .clipShape(.rect(cornerRadius: 12))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var sceneOffset: CGFloat {
        switch step {
        case .notifications: 54
        case .tools, .microphone, .screen: 24
        case .projects, .preferences: 8
        }
    }

    private var meet: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 10) {
                Hairline(color: .black.opacity(0.1))
                ForEach([110.0, 80, 120, 60], id: \.self) { width in
                    Capsule().fill(.black.opacity(0.10)).frame(width: width, height: 6).padding(.leading, 14)
                }
            }
            .padding(.vertical, 16)
            .frame(width: 170, height: 120, alignment: .topLeading)
            .background((scheme == .dark ? Color(hex: 0x4A4D55) : Color(hex: 0xF5F7FA)), in: .rect(cornerRadius: 9))
            .shadow(color: .black.opacity(0.12), radius: 5, y: 3)
            meetWindow
                .frame(width: 260)
                .padding(6)
                .overlay {
                    RoundedRectangle(cornerRadius: 13)
                        .strokeBorder(Color.recRed, style: StrokeStyle(lineWidth: 1.7, dash: [5, 4]))
                }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 5) {
                        Circle().fill(Color.recRed).frame(width: 8, height: 8)
                        Text(L10n.text("meet_and_presented_screen"))
                    }
                    .modifier(SceneTag())
                    .offset(x: 10, y: -14)
                }
                .overlay(alignment: .bottomLeading) {
                    Label(L10n.text("call_audio"), systemImage: "waveform")
                        .modifier(SceneTag())
                        .offset(x: 10, y: 12)
                }
                .padding(.top, 70)
                .padding(.trailing, 16)
        }
    }

    private var meetWindow: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach([UInt32(0xFF5F57), 0xFEBC2E, 0x28C840], id: \.self) { color in
                    Circle().fill(Color(hex: color)).frame(width: 7, height: 7)
                }
                Text("meet.google.com/abc-defg-hij")
                    .font(.system(size: 9)).foregroundStyle(Color(hex: 0x1D1D1F))
                    .padding(.leading, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white, in: .capsule)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color(hex: 0xDADCE0))
            VStack(spacing: 6) {
                let initials = ["LB", "MR", "AS", L10n.text("you")]
                let colors: [UInt32] = [0x7758FF, 0x1F9B6C, 0xDC7609, 0x5F6368]
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(0..<2, id: \.self) { column in
                            let tile = row * 2 + column
                            Text(initials[tile]).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Color(hex: colors[tile]), in: .circle)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(Color(hex: 0x3C4043), in: .rect(cornerRadius: 6))
                        }
                    }
                }
                HStack(spacing: 6) {
                    Circle().fill(Color(hex: 0x3C4043)).frame(width: 18, height: 18)
                    Circle().fill(Color(hex: 0x3C4043)).frame(width: 18, height: 18)
                    Capsule().fill(Color(hex: 0xE22E23)).frame(width: 30, height: 18)
                }.padding(.top, 6)
            }
            .padding(8)
            .background(Color(hex: 0x202124))
        }
        .clipShape(.rect(cornerRadius: 8))
        .shadow(color: .black.opacity(0.24), radius: 8, y: 4)
    }

    private var tracks: some View {
        VStack(alignment: .leading, spacing: 9) {
            node(L10n.text("call_audio"), L10n.text("other_speakers_in_the_meet_window"), "waveform")
            node(L10n.text("you"), L10n.text("your_microphone_on_a_separate_track"), "waveform")
            Text(L10n.text("the_video_keeps_both_tracks_separate"))
                .font(.system(size: 11)).foregroundStyle(p.sec).padding(.top, 18)
        }
        .frame(width: 268)
    }

    private var notifications: some View {
        VStack(spacing: 9) {
            node(L10n.text("recording_started"), "Orbit Daily · " + L10n.text("meet_and_presented_screen"), "app")
            node(L10n.text("call_detected"), L10n.text("in_normal_mode_with_record"), "app")
        }
        .frame(width: 268)
    }

    private var tools: some View {
        VStack(spacing: 8) {
            node(L10n.text("call_audio"), L10n.text("recorded_on_your_mac"), "waveform")
            arrow
            node("whisper.cpp", L10n.text("transcribes_it_on_your_mac"), "slider.horizontal.3",
                 status: model.tools[.whisper] == .missing ? L10n.text("install_required") : nil)
            arrow
            node(engineCaption, L10n.text("writes_the_minutes"), "terminal")
            arrow
            node(L10n.text("selected_project"), L10n.text("minutes_in_the_project_folder"), "folder")
        }
        .frame(width: 268)
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let project {
                node(project.name, Fmt.tildePath(project.path), "folder")
                arrow
                node(project.engine.accountLabel(project.accountConfigDir), project.engine.title, "person",
                     ready: model.account(project.accountConfigDir, engine: project.engine) == .ready)
                arrow
                node(L10n.text("minutes"), L10n.text("in_the_project_folder"), "doc.text")
            } else {
                node(L10n.text("project_folder"), L10n.text("choose_in_finder"), "folder", dashed: true)
                Text(L10n.text("each_project_has_its_own_folder"))
                    .font(.system(size: 11)).foregroundStyle(p.sec)
            }
        }
        .frame(width: 268)
    }

    private func modes(spacing: CGFloat) -> some View {
        VStack(spacing: spacing) {
            ForEach(RecordingModeChoice.allCases, id: \.self) { choice in
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(choice.label).font(.system(size: 12, weight: .semibold))
                        Spacer()
                        if choice == mode { Text(L10n.text("selected")).font(.system(size: 11, weight: .semibold)).foregroundStyle(p.link) }
                    }
                    HStack(spacing: 16) {
                        modePreview(choice, activity: .idle, caption: L10n.text("waiting"))
                        modePreview(choice, activity: .recording(elapsed: 768), caption: L10n.text("recording_3"))
                    }
                }
                .padding(13)
                .background(sceneSurface, in: .rect(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(choice == mode ? Color.accentBlue : p.groupEdge, lineWidth: choice == mode ? 2 : 0.5)
                }
            }
        }
    }

    private func modePreview(_ choice: RecordingModeChoice, activity: MenuBarState.Activity, caption: String) -> some View {
        VStack(spacing: 6) {
            MenuBarLabelView(state: MenuBarState(activity: activity, mode: choice))
                .scaleEffect(1.25)
                .frame(maxWidth: .infinity, minHeight: 53)
                .background(backdrop, in: .rect(cornerRadius: 10))
            Text(caption).font(.system(size: 11)).foregroundStyle(p.sec)
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.down").font(.system(size: 11, weight: .semibold))
            .foregroundStyle(p.sec).frame(maxWidth: .infinity)
    }

    private var sceneSurface: Color { scheme == .dark ? Color.white.opacity(0.09) : .white }

    private func node(_ title: String, _ detail: String, _ symbol: String, mono: Bool = false,
                      status: String? = nil, ready: Bool = false, dashed: Bool = false) -> some View {
        HStack(spacing: 12) {
            if symbol == "app" {
                AppMark(size: 12, ringColor: .white, dotColor: .recRed).frame(width: 18, height: 18)
                    .background(Color(hex: 0x29292C), in: .rect(cornerRadius: 4))
            } else {
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(p.ter).frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold, design: mono ? .monospaced : .default))
                Text(detail).font(.system(size: 11)).foregroundStyle(p.sec)
            }
            .lineLimit(2)
            Spacer(minLength: 0)
            if ready {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(p.green)
            } else if let status {
                Text(status).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(status.hasSuffix("%") ? p.fg : p.warnText).fixedSize()
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 8)
        .frame(minHeight: 45, alignment: .leading)
        .background(sceneSurface, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(p.groupEdge, style: StrokeStyle(lineWidth: 0.5, dash: dashed ? [4, 3] : []))
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.08), radius: 4, y: 2)
    }
}

private struct SceneTag: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let p = Palette.of(scheme)
        content.font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(p.fg)
            .background(scheme == .dark ? Color(hex: 0x42454D) : .white, in: .capsule)
            .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
    }
}
