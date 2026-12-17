import SwiftUI

/// The content of the menu bar popover: the session card, one recap row per call to decide, the last 7 days and
/// the app items. The popover or `MenuBarExtra` window supplies the background material.
public struct PopoverView: View {
    @Bindable var model: MenuModel
    let onAction: ActionSink
    let maxHeight: CGFloat
    @State private var contentHeight: CGFloat = 0
    @Environment(\.renderOptions) private var render
    @Environment(\.notesSlots) private var slots

    public init(model: MenuModel, maxHeight: CGFloat = 760, onAction: ActionSink) {
        self.model = model
        self.maxHeight = maxHeight
        self.onAction = onAction
    }

    public var body: some View {
        Group {
            // A ScrollView only past the height limit: it draws nothing in renders and has no size of its own.
            if render.isStatic || contentHeight <= maxHeight {
                measured
            } else {
                ScrollView { measured }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: maxHeight)
            }
        }
        .frame(width: 380)
        .environment(\.actionSink, onAction)
    }

    private var measured: some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
    }

    private var content: some View {
        VStack(spacing: 8) {
            if let status = slots.status?() { status }
            SessionCard(
                session: $model.session, asksBeforeRecording: model.asksBeforeRecording, pillHidden: model.pillHidden)
            ForEach(model.recaps) { recap in
                RecapRowView(recap: recap, projects: model.projects, now: model.now)
            }
            RecentList(recent: model.recent, now: model.now, canCheckForUpdates: model.canCheckForUpdates)
        }
        .padding(10)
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
                        ? "In attesa di Meet — quando entri in una call ti chiedo se registrare"
                        : "In attesa di Meet — parte da sola quando entri in una call")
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
                        Text("Meet Recorder non può registrare lo schermo").fontWeight(.semibold)
                        Text("Serve il permesso «Registrazione schermo e audio di sistema». Finché manca, le call non vengono registrate.")
                            .font(.system(size: 12))
                            .foregroundStyle(p.sec)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Button("Apri Impostazioni di Sistema") { send(.openSystemSettings(.screenRecording)) }
                    .buttonStyle(WideButtonStyle())
            case .saving(let header):
                CallTitle(header: header)
                HStack(spacing: 8) {
                    Spinner(size: 14, lineWidth: 1.8, color: p.fg, track: p.track)
                    Text("Salvo gli ultimi file…")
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
            Text("Registrazione · \(Fmt.elapsed(info.elapsed))")
                .fontWeight(.semibold)
                .monospacedDigit()
            Spacer(minLength: 0)
            ModeTag(mode: info.mode)
            if pillHidden { showPillButton }
        }
        .frame(minHeight: 22)
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 8) {
            meterRow("Tu", info.micDB, "Livello microfono", p)
            meterRow("Chiamata", info.callDB, "Livello della chiamata", p)
        }
        HStack(spacing: 8) {
            Text("Solo la finestra di Meet")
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
                    Text("Discreta").font(.system(size: 12))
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
                    Text("Registra anche lo schermo che presento").font(.system(size: 12))
                    Text(HotKey.recordPresentedScreen.display).font(.system(size: 11)).foregroundStyle(p.sec)
                }
            }
            .toggleStyle(SmallSwitchStyle())
        }
        Button { send(.stopRecording) } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2).frame(width: 9, height: 9)
                Text("Ferma registrazione")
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
                Text("Ricorda per questa riunione").font(.system(size: 12)).fixedSize()
                Spacer(minLength: 0)
                Group {
                    if remember.isCode {
                        Text(remember.label).font(.mono(11))
                    } else {
                        Text("«\(remember.label)»").font(.system(size: 11))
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
                Text("Non registrata").font(.system(size: 12)).foregroundStyle(p.sec)
                Spacer(minLength: 0)
                Button("Registra questa call") { send(.recordCall(prompt.id)) }
                    .buttonStyle(SmallButtonStyle())
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                Text("Call rilevata: registro solo se premi Registra")
                    .font(.system(size: 12))
                    .foregroundStyle(p.sec)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if pillHidden { showPillButton }
            }
            HStack(spacing: 8) {
                Button("Non registrare") { send(.dontRecordCall(prompt.id)) }
                    .buttonStyle(SmallButtonStyle(height: 28, radius: 8, fontSize: 13))
                Button { send(.recordCall(prompt.id)) } label: {
                    HStack(spacing: 7) {
                        Circle().fill(Color.recRed).frame(width: 8, height: 8)
                        Text("Registra")
                    }
                }
                .buttonStyle(WideButtonStyle(kind: .stop, height: 28, radius: 8))
            }
        }
    }

    private var showPillButton: some View {
        Button("Mostra pannello") { send(.showPill) }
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

/// "Ultimi 7 giorni" and the app items.
struct RecentList: View {
    let recent: [RecentCall]
    let now: Date
    let canCheckForUpdates: Bool
    @Environment(\.actionSink) private var send
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        VStack(alignment: .leading, spacing: 8) {
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Ultimi 7 giorni")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.sec)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    ForEach(recent) { call in
                        Button { send(.openRecent(call.id)) } label: { row(call, p) }
                            .buttonStyle(RowButtonStyle(height: nil, radius: 8))
                    }
                }
                Hairline(color: p.sep).padding(.horizontal, 8)
            }
            VStack(spacing: 0) {
                Button("Apri cartella delle call") { send(.openCallsFolder) }
                Button("Impostazioni…") { send(.openSettings) }
                Button("Controlla aggiornamenti…") { send(.checkForUpdates) }
                    .disabled(!canCheckForUpdates)
                Button("Esci") { send(.quit) }
            }
            .buttonStyle(RowButtonStyle())
        }
    }

    private func row(_ call: RecentCall, _ p: Palette) -> some View {
        HStack(spacing: 10) {
            FrameThumb(preview: call.preview, width: 44, height: 26, radius: 4, tilesInset: 2)
            VStack(alignment: .leading, spacing: 1) {
                if call.header.hasTitle {
                    Text(call.header.title ?? "").lineLimit(1).truncationMode(.tail)
                } else {
                    Text(call.header.code ?? "Meet").font(.mono(12))
                }
                Text(Fmt.recentLine(start: call.start, deleteAfter: call.deleteAfter, now: now))
                    .font(.system(size: 11))
                    .foregroundStyle(p.sec)
            }
        }
        .padding(.vertical, 6)
    }
}
