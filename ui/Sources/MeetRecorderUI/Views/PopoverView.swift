import SwiftUI

/// The content of the menu bar popover: the Now and Recordings tabs, the content of the one chosen and a footer that
/// never scrolls. The popover or `MenuBarExtra` window supplies the background material.
public struct PopoverView: View {
    let model: MenuModel
    let onAction: ActionSink
    let maxHeight: CGFloat
    @State private var contentHeight: CGFloat = 0
    @Environment(\.renderOptions) private var render

    public init(model: MenuModel, maxHeight: CGFloat = 760, onAction: ActionSink) {
        self.model = model
        self.maxHeight = maxHeight
        self.onAction = onAction
    }

    public var body: some View {
        let hasTabs = !model.calls.isEmpty
        let room = maxHeight - PopoverFooter.height - (hasTabs ? PopoverTabs.height : 0)
        VStack(spacing: 0) {
            if hasTabs { PopoverTabs(model: model) }
            // A ScrollView only past the height limit: it draws nothing in renders and has no size of its own.
            if render.isStatic || contentHeight <= room {
                measured
            } else {
                ScrollViewReader { proxy in
                    ScrollView { measured }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(height: room)
                        .onAppear { proxy.scrollTo(model.openRecording) }
                        .onChange(of: model.openRecording) { _, id in proxy.scrollTo(id) }
                }
                .id(model.visibleTab)
            }
            PopoverFooter(updates: model.updates)
        }
        .frame(width: 380)
        .environment(\.actionSink, onAction)
    }

    private var measured: some View {
        Group {
            switch model.visibleTab {
            case .now: NowTab(model: model)
            case .recordings: RecordingsTab(model: model)
            }
        }
        .padding(10)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
    }
}

/// "Now" and "Recordings 4", with a dot when an older call waits for the user.
struct PopoverTabs: View {
    static let height: CGFloat = 38
    let model: MenuModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: 2) {
            ForEach(PopoverTab.allCases, id: \.self) { tab in
                let selected = tab == model.visibleTab
                Button { model.tab = tab } label: {
                    label(tab)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24)
                        .background(selected ? (dark ? Color.white.opacity(0.22) : .white) : .clear, in: .rect(cornerRadius: 7))
                        .compositingGroup()
                        .shadow(color: selected ? .black.opacity(dark ? 0.3 : 0.14) : .clear, radius: 1, y: 1)
                        .contentShape(.rect(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityValue(tab == .recordings && model.recordingsNeedLook ? L10n.text("needs_checking") : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(dark ? Color.white.opacity(0.08) : .black.opacity(0.06), in: .rect(cornerRadius: 9))
        .padding([.horizontal, .top], 10)
        .frame(height: Self.height)
    }

    @ViewBuilder
    private func label(_ tab: PopoverTab) -> some View {
        let p = Palette.of(scheme)
        switch tab {
        case .now:
            Text(L10n.text("now")).foregroundStyle(p.fg)
        case .recordings:
            HStack(spacing: 5) {
                Text(L10n.text("recordings")).foregroundStyle(p.fg)
                Text(verbatim: "\(model.calls.count)").foregroundStyle(p.sec).monospacedDigit()
                if model.recordingsNeedLook {
                    Circle().fill(Color.warnOrange).frame(width: 6, height: 6)
                }
            }
        }
    }
}

/// The session card and the last finished call: its recap, or its row while a call is recorded or asked about.
struct NowTab: View {
    @Bindable var model: MenuModel
    @Environment(\.notesSlots) private var slots

    var body: some View {
        VStack(spacing: 8) {
            if let status = slots.status?() { status }
            SessionCard(
                session: $model.session, asksBeforeRecording: model.asksBeforeRecording, pillHidden: model.pillHidden)
            if let last = model.calls.first(where: { $0.id == model.lastCall?.id }) {
                CallView(call: last, model: model)
            }
        }
    }
}

/// The calls of the last 7 days, newest first; the open one shows its recap in place.
struct RecordingsTab: View {
    let model: MenuModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text("last_7_days"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.of(scheme).sec)
                .padding(.horizontal, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(model.calls) { CallView(call: $0, model: model).id($0.id) }
        }
    }
}

/// A call, open or minimized.
struct CallView: View {
    let call: RecapModel
    let model: MenuModel

    var body: some View {
        if model.openCall == call.id {
            RecapRowView(recap: call, projects: model.projects, now: model.now)
        } else {
            CallRow(call: call, now: model.now)
        }
    }
}

/// A minimized call: what still needs attention takes the place of the delete date.
struct CallRow: View {
    let call: RecapModel
    let now: Date
    @Environment(\.actionSink) private var send
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        Button { send(.openCall(call.id)) } label: {
            HStack(spacing: 10) {
                FrameThumb(preview: call.preview, width: 44, height: 26, radius: 4, tilesInset: 2)
                VStack(alignment: .leading, spacing: 1) {
                    if call.header.hasTitle {
                        Text(call.header.title ?? "").lineLimit(1).truncationMode(.tail)
                    } else {
                        Text(call.header.code ?? "Meet").font(.mono(12))
                    }
                    Group {
                        if let attention = call.attention {
                            HStack(spacing: 5) {
                                status(attention, p)
                                Text(verbatim: "· " + Fmt.day(call.start, now: now)).foregroundStyle(p.sec)
                            }
                        } else {
                            Text(Fmt.recentLine(start: call.start, deleteAfter: call.quarantineUntil, now: now))
                                .foregroundStyle(p.sec)
                        }
                    }
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(p.sec)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 7)
        }
        .buttonStyle(RowButtonStyle(radius: 10))
        .background(p.card, in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(p.cardEdge, lineWidth: 0.5) }
    }

    @ViewBuilder
    private func status(_ attention: CallAttention, _ p: Palette) -> some View {
        switch attention {
        case .movingVideo(let progress):
            Spinner(size: 11, lineWidth: 1.5, color: p.fg, track: p.track)
            Text(Fmt.moving(progress)).foregroundStyle(p.fg)
        case .videoNotMoved:
            StatusIcon(kind: .error, size: 11)
            Text(L10n.text("video_not_moved")).foregroundStyle(p.errText)
        case .videoNotRestored:
            StatusIcon(kind: .error, size: 11)
            Text(L10n.text("video_not_restored")).foregroundStyle(p.errText)
        case .notesRunning:
            Spinner(size: 11, lineWidth: 1.5, color: p.fg, track: p.track)
            Text(L10n.text("notes_in_progress")).foregroundStyle(p.fg)
        case .notesFailed:
            StatusIcon(kind: .error, size: 11)
            Text(L10n.text("notes_not_completed")).foregroundStyle(p.errText)
        case .notesReady:
            StatusIcon(kind: .ok, size: 11)
            Text(L10n.text("notes_ready_2")).foregroundStyle(p.okText)
        case .interrupted:
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color(hex: 0x1D1D1F), Color.warnOrange)
                .font(.system(size: 10))
                .accessibilityHidden(true)
            Text(L10n.text("recording_stopped")).foregroundStyle(p.warnText)
        case .questionNotSent:
            Image(systemName: "text.bubble").font(.system(size: 10)).accessibilityHidden(true)
            Text(L10n.text("question_not_sent")).foregroundStyle(p.fg)
        }
    }
}

/// The app items, always in sight under the content.
struct PopoverFooter: View {
    static let height: CGFloat = 48
    let updates: UpdateCheck
    @Environment(\.actionSink) private var send
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        HStack(spacing: 6) {
            Button { send(.openCallsFolder) } label: { Image(systemName: "folder").frame(width: 32) }
                .buttonStyle(style(padding: 0))
                .accessibilityLabel(L10n.text("open_calls_folder"))
                .help(L10n.text("open_calls_folder"))
            Button { send(.checkForUpdates) } label: { Image(systemName: "arrow.down.circle").frame(width: 32) }
                .buttonStyle(style(padding: 0))
                .disabled(updates != .ready)
                .accessibilityLabel(L10n.text("check_for_updates"))
                .accessibilityHint(updates == .ready ? "" : updatesHelp)
                .help(updatesHelp)
            Spacer(minLength: 0)
            Button { send(.openSettings) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "gearshape")
                    Text(L10n.text("settings"))
                }
            }
            .buttonStyle(style())
            .keyboardShortcut(",")
            Button { send(.quit) } label: {
                HStack(spacing: 6) {
                    Text(L10n.text("quit"))
                    Text(verbatim: "⌘Q").foregroundStyle(p.sec).accessibilityHidden(true)
                }
            }
            .buttonStyle(style())
            .keyboardShortcut("q")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .overlay(alignment: .top) { Hairline(color: p.sep) }
    }

    private var updatesHelp: String {
        switch updates {
        case .unavailable: L10n.text("update_checks_are_unavailable_in_local")
        case .checking: L10n.text("checking")
        case .ready: L10n.text("check_for_updates")
        }
    }

    private func style(padding: CGFloat = 11) -> SmallButtonStyle {
        SmallButtonStyle(height: 28, radius: 8, fontSize: 13, horizontalPadding: padding)
    }
}

/// The card of the call in progress, the question about a call found, or the idle / denied / saving line.
struct SessionCard: View {
    @Binding var session: SessionState
    var asksBeforeRecording = true
    var pillHidden = false
    @Environment(\.actionSink) private var send
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        VStack(alignment: .leading, spacing: 10) {
            switch session {
            case .idle:
                HStack(alignment: .top, spacing: 10) {
                    AppMark(size: 18, ringColor: p.sec, dotColor: p.sec, dotRatio: 6 / 16)
                        .padding(.top, 1)
                    Text(asksBeforeRecording
                        ? L10n.text("waiting_for_meet_asks_before_recording")
                        : L10n.text("waiting_for_meet_records_automatically"))
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .asking(let prompt):
                asking(prompt, p)
            case .permissionDenied:
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(hex: 0x1D1D1F), Color.warnOrange)
                        .font(.system(size: 16))
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.text("meet_recorder_cant_record_the_screen")).fontWeight(.semibold)
                        Text(L10n.text("allow_screen_system_audio_recording_to"))
                            .font(.system(size: 12))
                            .foregroundStyle(p.sec)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Button(L10n.text("open_system_settings")) { send(.openSystemSettings(.screenRecording)) }
                    .buttonStyle(WideButtonStyle())
            case .saving(let header):
                CallTitle(header: header)
                HStack(spacing: 8) {
                    Spinner(size: 14, lineWidth: 1.8, color: p.fg, track: p.track)
                    Text(L10n.text("saving_final_files"))
                }
                .foregroundStyle(p.ter)
            case .recording(let info):
                recording(info, p)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(p.fg)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.card, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(p.cardEdge, lineWidth: 0.5) }
    }

    @ViewBuilder
    private func recording(_ info: RecordingInfo, _ p: Palette) -> some View {
        CallTitle(header: info.header)
        HStack(spacing: 7) {
            if info.mode == .discreet {
                CircleSign(size: 13, lineWidth: 1.15, color: p.fg)
            } else {
                Circle().fill(Color.recRed).frame(width: 8, height: 8)
            }
            Text(L10n.format("recording", Fmt.elapsed(info.elapsed)))
                .fontWeight(.semibold)
                .monospacedDigit()
            Spacer(minLength: 0)
            ModeTag(mode: info.mode)
            if pillHidden { showPillButton }
        }
        .frame(minHeight: 22)
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 8) {
            meterRow(L10n.text("you"), info.micDB, L10n.text("microphone_level"), p)
            meterRow(L10n.text("call"), info.callDB, L10n.text("call_audio_level"), p)
        }
        HStack(spacing: 8) {
            Text(L10n.text(info.recordsPresentedScreen ? "meet_and_presented_screen" : "meet_window_only_2"))
            Spacer(minLength: 0)
            Text(Fmt.recordingCounters(frames: info.frames, bytes: info.bytes)).monospacedDigit()
        }
        .font(.system(size: 12))
        .foregroundStyle(p.sec)
        VStack(spacing: 0) {
            Hairline(color: p.sep).padding(.bottom, 10)
            Toggle(isOn: Binding(
                get: { info.mode == .discreet },
                set: { on in
                    var updated = info
                    updated.mode = on ? .discreet : .normal
                    session = .recording(updated)
                    send(.setRecordingMode(updated.mode))
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.text("discreet")).font(.system(size: 12))
                    Text(HotKey.discreet.display).font(.system(size: 11)).foregroundStyle(p.sec)
                }
            }
            .toggleStyle(SmallSwitchStyle())
            .padding(.bottom, info.remember == nil ? 10 : 6)
            if let remember = info.remember {
                rememberRow(remember, info, p).padding(.bottom, 10)
            }
            Toggle(isOn: Binding(
                get: { info.recordsPresentedScreen },
                set: { on in
                    var updated = info
                    updated.recordsPresentedScreen = on
                    session = .recording(updated)
                    send(.setRecordsPresentedScreen(on))
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.text("also_capture_the_screen_i_present")).font(.system(size: 12))
                    Text(HotKey.recordPresentedScreen.display).font(.system(size: 11)).foregroundStyle(p.sec)
                }
            }
            .toggleStyle(SmallSwitchStyle())
        }
        Button { send(.stopRecording) } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2).frame(width: 9, height: 9)
                Text(L10n.text("stop_recording"))
            }
        }
        .buttonStyle(WideButtonStyle(kind: .stop, height: 30, radius: 9))
    }

    /// "Ricorda per questa riunione", with what it is remembered by: the Meet code, else «the meeting name».
    private func rememberRow(_ remember: RememberInfo, _ info: RecordingInfo, _ p: Palette) -> some View {
        Toggle(isOn: Binding(
            get: { remember.checked },
            set: { on in
                var updated = info
                updated.remember?.checked = on
                session = .recording(updated)
                send(.rememberMeeting(on))
            }
        )) {
            HStack(spacing: 8) {
                Text(L10n.text("remember_for_this_meeting")).font(.system(size: 12)).fixedSize()
                Spacer(minLength: 0)
                Group {
                    if remember.isCode {
                        Text(remember.label).font(.mono(11))
                    } else {
                        Text(L10n.format("quotation", remember.label)).font(.system(size: 11))
                    }
                }
                .foregroundStyle(p.sec)
                .lineLimit(1)
                .truncationMode(.tail)
            }
        }
        .toggleStyle(SmallCheckboxStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func asking(_ prompt: CallPrompt, _ p: Palette) -> some View {
        CallTitle(header: prompt.header)
        if prompt.declined {
            HStack(spacing: 12) {
                Text(L10n.text("not_recorded")).font(.system(size: 12)).foregroundStyle(p.sec)
                Spacer(minLength: 0)
                Button(L10n.text("record_this_call")) { send(.recordCall(prompt.id)) }
                    .buttonStyle(SmallButtonStyle())
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                Text(L10n.text("call_detected_choose_record_to_start"))
                    .font(.system(size: 12))
                    .foregroundStyle(p.sec)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if pillHidden { showPillButton }
            }
            HStack(spacing: 8) {
                Button(L10n.text("dont_record")) { send(.dontRecordCall(prompt.id)) }
                    .buttonStyle(SmallButtonStyle(height: 28, radius: 8, fontSize: 13))
                Button { send(.recordCall(prompt.id)) } label: {
                    HStack(spacing: 7) {
                        Circle().fill(Color.recRed).frame(width: 8, height: 8)
                        Text(L10n.text("record"))
                    }
                }
                .buttonStyle(WideButtonStyle(kind: .stop, height: 28, radius: 8))
            }
        }
    }

    private var showPillButton: some View {
        Button(L10n.text("show_panel")) { send(.showPill) }
            .buttonStyle(SmallButtonStyle(height: 22, radius: 6, fontSize: 11, horizontalPadding: 8))
            .fixedSize()
    }

    private func meterRow(_ label: String, _ dB: Double, _ accessibility: String, _ p: Palette) -> some View {
        GridRow {
            Text(label).font(.system(size: 11)).foregroundStyle(p.sec).frame(width: 64, alignment: .leading)
            Bar(fraction: Fmt.meterFraction(dB: dB), fill: p.green, track: p.track, height: 6)
                .accessibilityElement()
                .accessibilityLabel(accessibility)
                .accessibilityValue("\(Int(Fmt.meterFraction(dB: dB) * 100))%")
        }
    }
}

/// Title (wraps, never cut) with the code under it, or the code alone.
struct CallTitle: View {
    let header: CallHeader
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        VStack(alignment: .leading, spacing: 2) {
            if header.hasTitle {
                Text(header.title ?? "")
                    .font(.system(size: 15, weight: .semibold))
                    .lineSpacing(1)
                    .fixedSize(horizontal: false, vertical: true)
                if let code = header.code {
                    Text(code).font(.mono(11)).foregroundStyle(p.sec)
                }
            } else {
                Text(header.code ?? "Meet").font(.mono(14, weight: .semibold))
            }
        }
    }
}
