import AppKit
import SwiftUI

/// The floating pill during a call: time, levels, "Segna", stop; or a dot when collapsed. Under it, the one-line
/// note of the last marker. Before a recording in "Chiedi ogni volta" mode: the question about the call found; at the
/// end of one, "La call sembra finita".
public struct PillView: View {
    @Bindable var model: PillModel
    let onAction: ActionSink
    var onEditorEnd: @MainActor () -> Void = {}
    @Environment(\.colorScheme) private var scheme
    @Environment(\.renderOptions) private var render
    @FocusState private var noteFocused: Bool

    public init(model: PillModel, onAction: ActionSink) {
        self.model = model
        self.onAction = onAction
    }

    init(model: PillModel, onAction: ActionSink, onEditorEnd: @escaping @MainActor () -> Void) {
        self.model = model
        self.onAction = onAction
        self.onEditorEnd = onEditorEnd
    }

    private var dark: Bool { scheme == .dark }
    private var background: Color { dark ? Color(hex: 0x3A3A3E, alpha: 0.92) : Color(hex: 0x1C1C1E, alpha: 0.88) }
    private var edge: Color { .white.opacity(dark ? 0.18 : 0.12) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let prompt = model.prompt {
                question(prompt)
            } else if let end = model.endPrompt {
                endQuestion(end)
            } else if let confirmation = model.confirmation {
                confirmationView(confirmation)
            } else {
                if model.isCollapsed { dot } else { pill }
                if let marker = model.marker, !model.isCollapsed { markerEditor(marker) }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func question(_ prompt: CallPrompt) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1.5).frame(width: 10, height: 10)
                Text("Call rilevata: \(prompt.header.displayName)")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 240, alignment: .leading)
            }
            HStack(spacing: 6) {
                Button { onAction(.dontRecordCall(prompt.id)) } label: {
                    Text("Non registrare").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(.white.opacity(0.16), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                Button { onAction(.recordCall(prompt.id)) } label: {
                    HStack(spacing: 5) {
                        Circle().fill(.white).frame(width: 7, height: 7)
                        Text("Registra").font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.leading, 9).padding(.trailing, 11)
                    .frame(height: 26)
                    .background(Color.pillRed, in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                closeButton
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(height: 36)
        .background(background, in: .capsule)
        .overlay { Capsule().strokeBorder(edge, lineWidth: 0.5) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
        .fixedSize()
        .contentShape(.capsule)
        .modifier(WindowDrag(enabled: !render.isStatic))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Call rilevata: \(prompt.header.displayName)")
    }

    private func endQuestion(_ end: EndPrompt) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(Color.pillRed).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text("La call sembra finita").font(.system(size: 13, weight: .semibold))
                    Group {
                        if let closesAt = end.closesAt {
                            if render.isStatic {
                                Text(Self.closing(closesAt.timeIntervalSinceNow))
                            } else {
                                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                                    Text(Self.closing(closesAt.timeIntervalSince(context.date)))
                                }
                            }
                        } else {
                            Text("Continuo a registrare finché non rispondi")
                        }
                    }
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.75))
                }
            }
            HStack(spacing: 6) {
                Button { onAction(.keepRecording(end.id)) } label: {
                    Text("Continua a registrare").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(.white.opacity(0.16), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                Button { onAction(.closeEndedCall(end.id)) } label: {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 1.5).fill(.white).frame(width: 7, height: 7)
                        Text("Chiudi ora").font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.leading, 9).padding(.trailing, 11)
                    .frame(height: 26)
                    .background(Color.pillRed, in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .frame(minHeight: 36)
        .background(background, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(edge, lineWidth: 0.5) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
        .fixedSize()
        .modifier(WindowDrag(enabled: !render.isStatic))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("La call sembra finita")
    }

    /// "Chiudo la registrazione tra 7 s", counting down to the closing.
    static func closing(_ remaining: TimeInterval) -> String {
        "Chiudo la registrazione tra \(max(0, Int(remaining.rounded(.up)))) s"
    }

    private func confirmationView(_ confirmation: PillConfirmation) -> some View {
        HStack(spacing: 8) {
            switch confirmation {
            case .started:
                Circle().fill(Color.pillRed).frame(width: 8, height: 8)
                Text("Registrazione avviata").font(.system(size: 13, weight: .semibold))
                Text(Fmt.elapsed(model.elapsed)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.75))
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Color.markerYellow)
                Text(message).font(.system(size: 12, weight: .semibold))
                    .lineLimit(3)
                    .frame(maxWidth: 320, alignment: .leading)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(minHeight: 36)
        .background(background, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(edge, lineWidth: 0.5) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
        .fixedSize()
        .modifier(WindowDrag(enabled: !render.isStatic))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(confirmation == .started ? "Registrazione avviata" : "Registrazione non partita")
    }

    private var pill: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle().fill(Color.pillRed).frame(width: 8, height: 8)
                Text(Fmt.elapsed(model.elapsed)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }
            meter("Tu", model.micDB, "Livello microfono")
            meter("Chiamata", model.callDB, "Livello della chiamata")
            Button { onAction(.mark) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "flag.fill").font(.system(size: 10)).foregroundStyle(Color.markerYellow)
                    Text("Segna").font(.system(size: 12, weight: .semibold))
                }
                .padding(.leading, 8).padding(.trailing, 10)
                .frame(height: 26)
                .background(.white.opacity(0.16), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Segna questo momento (\(HotKey.mark.display))")
            Button { onAction(.stopRecording) } label: {
                RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 9, height: 9)
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.16), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ferma registrazione")
            closeButton
        }
        .foregroundStyle(.white)
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(height: 36)
        .background(background, in: .capsule)
        .overlay { Capsule().strokeBorder(edge, lineWidth: 0.5) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
        .fixedSize()
        .contentShape(.capsule)
        .onTapGesture(count: 2) { model.isCollapsed = true }
        .modifier(WindowDrag(enabled: !render.isStatic))
        .contextMenu {
            Button("Riduci a un punto") { model.isCollapsed = true }
            Button("Chiudi pannello") { onAction(.closePill) }
        }
    }

    /// The × at the end of the pill and of the question: hides the panel for the rest of the call.
    private var closeButton: some View {
        Button { onAction(.closePill) } label: {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 22, height: 26)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Chiudi pannello")
        .help("Chiudi pannello")
    }

    private var dot: some View {
        Button { model.isCollapsed = false } label: {
            Circle().fill(Color.pillRed).frame(width: 10, height: 10)
                .frame(width: 28, height: 28)
                .background(background, in: .circle)
                .overlay { Circle().strokeBorder(edge, lineWidth: 0.5) }
                .compositingGroup()
                .shadow(color: .black.opacity(0.25), radius: 9, y: 6)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .modifier(WindowDrag(enabled: !render.isStatic))
        .contextMenu { Button("Chiudi pannello") { onAction(.closePill) } }
        .accessibilityLabel("Registrazione in corso: \(Fmt.elapsed(model.elapsed)). Apri la pillola")
    }

    private func meter(_ label: String, _ dB: Double, _ accessibility: String) -> some View {
        HStack(spacing: 5) {
            Text(label).font(.system(size: 11)).foregroundStyle(Color(hex: 0xD1D1D6))
            Bar(fraction: Fmt.meterFraction(dB: dB), fill: Color(hex: 0x30D158), track: .white.opacity(0.2), height: 4)
                .frame(width: 28)
        }
        .accessibilityElement()
        .accessibilityLabel(accessibility)
        .accessibilityValue("\(Int(Fmt.meterFraction(dB: dB) * 100))%")
    }

    private func markerEditor(_ marker: MarkerDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "flag.fill").font(.system(size: 11)).foregroundStyle(Color.markerYellow)
                Text("Segnato a \(Fmt.elapsed(marker.at))").font(.system(size: 13, weight: .semibold))
            }
            Group {
                if render.isStatic {
                    Text(marker.note.isEmpty ? "Nota (facoltativa)" : marker.note)
                        .foregroundStyle(marker.note.isEmpty ? Color(hex: 0xC7C7CC) : .white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("Nota (facoltativa)", text: Binding(
                        get: { model.marker?.note ?? "" }, set: { model.marker?.note = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .focused($noteFocused)
                    .onSubmit { finishMarker(save: true) }
                    .onExitCommand { finishMarker(save: false) }
                    .onAppear { noteFocused = true }
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(.white.opacity(0.12), in: .rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color(hex: 0x0A84FF, alpha: 0.7), lineWidth: 2) }
            .accessibilityLabel("Nota del segno")
            Text("Invio per salvare · \(HotKey.mark.display) segna da qualsiasi app")
                .font(.system(size: 11))
                .foregroundStyle(Color(hex: 0xC7C7CC))
        }
        .foregroundStyle(.white)
        .padding(12)
        .frame(width: 300, alignment: .leading)
        .background(Color(hex: 0x1C1C1E, alpha: 0.9), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.3), radius: 15, y: 10)
    }

    private func finishMarker(save: Bool) {
        let note = model.marker?.note.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        model.marker = nil
        onAction(.markerNote(save && !note.isEmpty ? note : nil))
        onEditorEnd()
    }
}

/// Dragging the pill moves its panel.
private struct WindowDrag: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled { content.gesture(WindowDragGesture()) } else { content }
    }
}

/// The pill's window: a borderless, non-activating floating panel that screen sharing and recordings never see.
/// It also carries the question about a call found, which never takes the focus.
@MainActor
public final class PillPanelController {
    public let model: PillModel
    private let onAction: ActionSink
    private var panel: PillPanel?
    /// Room around the pill for its shadow.
    private let margin: CGFloat = 16

    public init(model: PillModel, onAction: ActionSink) {
        self.model = model
        self.onAction = onAction
    }

    public var isVisible: Bool { panel?.isVisible ?? false }

    /// Shows the pill; the first time, centred under the menu bar.
    public func show() {
        let panel = self.panel ?? makePanel()
        if self.panel == nil {
            self.panel = panel
            resize(to: panel.contentView?.fittingSize ?? NSSize(width: 340, height: 68))
            if let screen = NSScreen.main {
                let visible = screen.visibleFrame
                panel.setFrameTopLeftPoint(NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.maxY - 8 + margin))
            }
        }
        panel.orderFrontRegardless()
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    /// Opens the note field of a marker just taken at `seconds` and gives it the keyboard.
    public func beginMarker(at seconds: TimeInterval) {
        model.isCollapsed = false
        model.marker = MarkerDraft(at: seconds)
        show()
        panel?.makeKey()
    }

    private func makePanel() -> PillPanel {
        let root = PillView(model: model, onAction: onAction) { [weak self] in self?.endEditing() }
            .padding(margin)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] size in
                Task { @MainActor in self?.resize(to: size) }
            }
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.intrinsicContentSize]
        let panel = PillPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 68))
        panel.contentView = host
        return panel
    }

    /// Keeps the top-left corner where the user left it.
    private func resize(to size: CGSize) {
        guard let panel, size.width > 0, size.height > 0 else { return }
        let topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        panel.setContentSize(size)
        panel.setFrameTopLeftPoint(topLeft)
    }

    /// Gives the keyboard back to the app the user was in.
    private func endEditing() {
        guard let panel, panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }
}

final class PillPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        sharingType = .none
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
