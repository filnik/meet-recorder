import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255, opacity: alpha
        )
    }

    static let accentBlue = Color(hex: 0x0066D6)
    static let recRed = Color(hex: 0xFF3B30)
    static let pillRed = Color(hex: 0xFF453A)
    static let errorRed = Color(hex: 0xE5484D)
    static let warnOrange = Color(hex: 0xFF9F0A)
    static let markerYellow = Color(hex: 0xFFD60A)
}

/// The canvas colours, light and dark.
struct Palette {
    let fg, sec, ter: Color
    let card, cardEdge, sep, track, green, switchOff: Color
    let redBg, redText: Color
    let btnBg, btnEdge: Color
    let btnShadow: Bool
    let link, okText, errText, warnBg, warnText, tagBg, tagText, fieldBg, menuBg, btnOn: Color
    let popoverBg, popoverEdge: Color
    let windowBg, groupBg, groupEdge: Color
    let deniedBg, deniedEdge, deniedText: Color
    let thumb: Color

    static func of(_ scheme: ColorScheme) -> Palette { scheme == .dark ? dark : light }

    static let light = Palette(
        fg: Color(hex: 0x1D1D1F), sec: Color(hex: 0x636366), ter: Color(hex: 0x3A3A3C),
        card: .white.opacity(0.85), cardEdge: .black.opacity(0.06), sep: .black.opacity(0.1),
        track: .black.opacity(0.08), green: Color(hex: 0x28A745), switchOff: .black.opacity(0.14),
        redBg: Color(hex: 0xD70015, alpha: 0.1), redText: Color(hex: 0xB0000F),
        btnBg: .white, btnEdge: .black.opacity(0.18), btnShadow: true,
        link: .accentBlue, okText: Color(hex: 0x1E7B34), errText: Color(hex: 0xB0000F),
        warnBg: Color(hex: 0xFF9500, alpha: 0.13), warnText: Color(hex: 0x7A4300),
        tagBg: Color(hex: 0x0066D6, alpha: 0.1), tagText: Color(hex: 0x0057B8), fieldBg: .white,
        menuBg: Color(hex: 0xF6F6F8), btnOn: .black.opacity(0.1),
        popoverBg: Color(hex: 0xF0F0F3, alpha: 0.92), popoverEdge: .black.opacity(0.12),
        windowBg: Color(hex: 0xF2F2F4), groupBg: .white, groupEdge: .black.opacity(0.1),
        deniedBg: Color(hex: 0xD70015, alpha: 0.07), deniedEdge: Color(hex: 0xD70015, alpha: 0.25),
        deniedText: Color(hex: 0x8A0010), thumb: Color(hex: 0x3D3D42)
    )

    static let dark = Palette(
        fg: Color(hex: 0xF5F5F7), sec: Color(hex: 0xA1A1A6), ter: Color(hex: 0xD1D1D6),
        card: .white.opacity(0.07), cardEdge: .white.opacity(0.08), sep: .white.opacity(0.12),
        track: .white.opacity(0.14), green: Color(hex: 0x30D158), switchOff: .white.opacity(0.22),
        redBg: Color(hex: 0xFF453A, alpha: 0.18), redText: Color(hex: 0xFF6961),
        btnBg: .white.opacity(0.12), btnEdge: .white.opacity(0.12), btnShadow: false,
        link: Color(hex: 0x4DA3FF), okText: Color(hex: 0x30D158), errText: Color(hex: 0xFF8A80),
        warnBg: Color(hex: 0xFF9F0A, alpha: 0.16), warnText: Color(hex: 0xFFC46B),
        tagBg: Color(hex: 0x0A84FF, alpha: 0.22), tagText: Color(hex: 0x8CC4FF), fieldBg: .white.opacity(0.06),
        menuBg: Color(hex: 0x323236), btnOn: .white.opacity(0.24),
        popoverBg: Color(hex: 0x28282C, alpha: 0.92), popoverEdge: .white.opacity(0.12),
        windowBg: Color(hex: 0x2A2A2D), groupBg: .white.opacity(0.06), groupEdge: .white.opacity(0.1),
        deniedBg: Color(hex: 0xFF453A, alpha: 0.14), deniedEdge: Color(hex: 0xFF453A, alpha: 0.3),
        deniedText: Color(hex: 0xFF8A80), thumb: Color(hex: 0x3D3D42)
    )
}

struct PaletteReader<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: (Palette) -> Content

    var body: some View { content(Palette.of(scheme)) }
}

extension Font {
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: Button styles

/// The small rounded button of the recap row ("Salva…", "Mostra", "Riprova").
struct SmallButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, selected }
    var kind: Kind = .normal
    var height: CGFloat = 24
    var radius: CGFloat = 7
    var fontSize: CGFloat = 12
    var horizontalPadding: CGFloat = 12
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let p = Palette.of(scheme)
        let background: Color = switch kind {
        case .primary: .accentBlue
        case .selected: p.btnOn
        case .normal: p.btnBg
        }
        configuration.label
            .font(.system(size: fontSize, weight: kind == .primary ? .semibold : .regular))
            .foregroundStyle(kind == .primary ? .white : p.fg)
            .lineLimit(1)
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background(background, in: .rect(cornerRadius: radius))
            .overlay {
                if kind != .primary {
                    RoundedRectangle(cornerRadius: radius).strokeBorder(p.btnEdge, lineWidth: 0.5)
                }
            }
            .compositingGroup()
            .shadow(color: kind == .normal && p.btnShadow ? .black.opacity(0.08) : .clear, radius: 1, y: 1)
            .opacity(configuration.isPressed ? 0.75 : isEnabled ? 1 : 0.45)
            .contentShape(.rect(cornerRadius: radius))
    }
}

/// Full-width primary ("Fai le note", "Apri Impostazioni di Sistema").
struct WideButtonStyle: ButtonStyle {
    enum Kind { case primary, stop }
    var kind: Kind = .primary
    var height: CGFloat = 28
    var radius: CGFloat = 8
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let p = Palette.of(scheme)
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(kind == .primary ? .white : p.redText)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(kind == .primary ? Color.accentBlue : p.redBg, in: .rect(cornerRadius: radius))
            .opacity(configuration.isPressed ? 0.8 : isEnabled ? 1 : 0.45)
            .contentShape(.rect(cornerRadius: radius))
    }
}

/// Capsule buttons of the windows ("Consenti…", "Più tardi", "Fine").
struct CapsuleButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let p = Palette.of(scheme)
        configuration.label
            .font(.system(size: 13, weight: primary ? .semibold : .regular))
            .foregroundStyle(primary ? .white : p.fg)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: 26)
            .background(primary ? Color.accentBlue : p.btnBg, in: .capsule)
            .overlay { if !primary { Capsule().strokeBorder(p.btnEdge, lineWidth: 0.5) } }
            .compositingGroup()
            .shadow(color: !primary && p.btnShadow ? .black.opacity(0.08) : .clear, radius: 1, y: 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(.capsule)
    }
}

/// Text-only button ("Mostra nel Finder", "Minimizza").
struct TextButtonStyle: ButtonStyle {
    var color: Color
    var size: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size))
            .foregroundStyle(color)
            .padding(.vertical, 2)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect)
    }
}

/// The keyframe as a button: dims while pressed, nothing else changes.
struct ThumbButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect)
    }
}

/// Menu-like rows of the popover ("Apri cartella delle call", recent calls).
struct RowButtonStyle: ButtonStyle {
    var height: CGFloat? = 24
    var radius: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        RowButtonBody(configuration: configuration, height: height, radius: radius)
    }
}

private struct RowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat?
    let radius: CGFloat
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(p.fg)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .background(
                (configuration.isPressed ? p.btnOn : hovering ? p.track : .clear),
                in: .rect(cornerRadius: radius)
            )
            .contentShape(.rect(cornerRadius: radius))
            .onHover { hovering = $0 }
    }
}

// MARK: Switch

/// The small switch of the recording card (32 × 18).
struct SmallSwitchStyle: ToggleStyle {
    var onFocus: (() -> Void)? = nil

    func makeBody(configuration: Configuration) -> some View {
        SmallSwitch(configuration: configuration, onFocus: onFocus)
    }
}

private struct SmallSwitch: View {
    let configuration: ToggleStyleConfiguration
    let onFocus: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool

    var body: some View {
        let p = Palette.of(scheme)
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 0)
                Capsule()
                    .fill(configuration.isOn ? Color.accentBlue : p.switchOff)
                    .frame(width: 32, height: 18)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 14, height: 14)
                            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                            .padding(2)
                    }
                    .overlay {
                        if focused { Capsule().strokeBorder(p.link, lineWidth: 2).padding(-3) }
                    }
                    .animation(.snappy(duration: 0.18), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .onChange(of: focused) { _, isFocused in
            if isFocused { onFocus?() }
        }
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "1" : "0")
    }
}

// MARK: Checkbox

/// The small checkbox of the recording card (14 × 14), with its label beside it.
struct SmallCheckboxStyle: ToggleStyle {
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 4)
                .fill(configuration.isOn ? Color.accentBlue : dark ? .white.opacity(0.1) : .white)
                .overlay {
                    if configuration.isOn {
                        Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                    } else {
                        RoundedRectangle(cornerRadius: 4).strokeBorder(dark ? .white.opacity(0.3) : .black.opacity(0.3), lineWidth: 0.5)
                    }
                }
                .frame(width: 14, height: 14)
                .compositingGroup()
                .shadow(color: !dark && !configuration.isOn ? .black.opacity(0.06) : .clear, radius: 1, y: 1)
            configuration.label
        }
        .contentShape(.rect)
        .onTapGesture { configuration.isOn.toggle() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "1" : "0")
        .accessibilityAction { configuration.isOn.toggle() }
    }
}

// MARK: Mode marks

/// A circle with a minus or a plus: the sign of Discreta outside the menu bar.
struct CircleSign: View {
    var plus = true
    var size: CGFloat
    var lineWidth: CGFloat
    var color: Color

    var body: some View {
        let diameter = size * 13.6 / 16
        let arm = size * 6.2 / 16
        ZStack {
            Circle().stroke(color, lineWidth: lineWidth).frame(width: diameter, height: diameter)
            Capsule().fill(color).frame(width: arm + lineWidth, height: lineWidth)
            if plus { Capsule().fill(color).frame(width: lineWidth, height: arm + lineWidth) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The small sign of a mode: the ring with a red dot (Normale) or the plus in a circle (Discreta).
struct ModeGlyph: View {
    var mode: RecordingModeChoice
    var size: CGFloat
    var color: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch mode {
        case .normal:
            AppMark(size: size, ringColor: color, dotColor: scheme == .dark ? .pillRed : .recRed, dotRatio: 0.425, lineWidth: size * 1.6 / 16)
        case .discreet:
            CircleSign(size: size, lineWidth: size * 1.5 / 16, color: color)
        }
    }
}

/// "Normale" / "Discreta" in the recording card.
struct ModeTag: View {
    var mode: RecordingModeChoice
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        Text(mode.label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(p.tagText)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(p.tagBg, in: .capsule)
            .fixedSize()
    }
}

/// The two-segment control of "Modalità" in Settings.
struct ModeSegments: View {
    @Binding var selection: RecordingModeChoice
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let p = Palette.of(scheme)
        HStack(spacing: 2) {
            ForEach(RecordingModeChoice.allCases, id: \.self) { mode in
                let selected = mode == selection
                Button { selection = mode } label: {
                    HStack(spacing: 5) {
                        ModeGlyph(mode: mode, size: 11, color: p.fg)
                        Text(mode.label).font(.system(size: 11, weight: selected ? .semibold : .regular))
                    }
                    .foregroundStyle(p.fg)
                    .padding(.leading, 8).padding(.trailing, 10)
                    .frame(height: 20)
                    .background(selected ? (dark ? Color.white.opacity(0.22) : .white) : .clear, in: .rect(cornerRadius: 5))
                    .overlay {
                        if selected && !dark { RoundedRectangle(cornerRadius: 5).strokeBorder(.black.opacity(0.06), lineWidth: 0.5) }
                    }
                    .compositingGroup()
                    .shadow(color: selected ? .black.opacity(dark ? 0.3 : 0.14) : .clear, radius: 1, y: 1)
                    .contentShape(.rect(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(dark ? Color.white.opacity(0.08) : .black.opacity(0.06), in: .rect(cornerRadius: 7))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Modalità")
    }
}

// MARK: Small parts

/// A thin progress or level bar.
struct Bar: View {
    var fraction: Double
    var fill: Color
    var track: Color
    var height: CGFloat

    var body: some View {
        Capsule().fill(track).frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule().fill(fill)
                        .frame(width: max(0, min(1, fraction)) * geo.size.width)
                }
            }
            .frame(height: height)
    }
}

/// The ring-and-arc spinner of "Salvo gli ultimi file…". Turns only in the live app.
struct Spinner: View {
    var size: CGFloat
    var lineWidth: CGFloat
    var color: Color
    var track: Color
    @Environment(\.renderOptions) private var render

    var body: some View {
        if render.isStatic {
            ring(angle: .zero)
        } else {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                ring(angle: .degrees(t.truncatingRemainder(dividingBy: 1) * 360))
            }
        }
    }

    private func ring(angle: Angle) -> some View {
        ZStack {
            Circle().stroke(track, lineWidth: lineWidth)
            Circle().trim(from: 0, to: 0.25)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90) + angle)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The app mark: a ring with a dot.
struct AppMark: View {
    var size: CGFloat
    var ringColor: Color
    var dotColor: Color
    var dotRatio: CGFloat = 0.42
    var lineWidth: CGFloat = 1.4

    var body: some View {
        ZStack {
            Circle().strokeBorder(ringColor, lineWidth: lineWidth)
            Circle().fill(dotColor).frame(width: size * dotRatio, height: size * dotRatio)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A rounded text field box. In static renders it draws the text instead of an AppKit field.
struct FieldBox: View {
    var placeholder: String
    @Binding var text: String
    var multiline = false
    var mono = false
    var fontSize: CGFloat = 12
    var minHeight: CGFloat = 24
    @Environment(\.renderOptions) private var render
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        let font: Font = mono ? .mono(fontSize) : .system(size: fontSize)
        Group {
            if render.isStatic {
                Text(text.isEmpty ? placeholder : text)
                    .foregroundStyle(text.isEmpty ? p.sec.opacity(0.8) : p.fg)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .lineLimit(multiline ? 2...4 : 1...1)
            } else {
                TextField(placeholder, text: $text, axis: multiline ? .vertical : .horizontal)
                    .textFieldStyle(.plain)
                    .lineLimit(multiline ? 2...4 : 1...1)
                    .foregroundStyle(p.fg)
            }
        }
        .font(font)
        .lineSpacing(multiline ? 2 : 0)
        .padding(.horizontal, 8)
        .padding(.vertical, multiline ? 6 : 0)
        .frame(minHeight: minHeight, alignment: multiline ? .topLeading : .leading)
        .background(p.fieldBg, in: .rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(p.btnEdge, lineWidth: 0.5) }
    }
}

/// The preview keyframe, a placeholder grid of tiles, or the "no frame" mark.
struct FrameThumb: View {
    var preview: PreviewFrame
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat = 6
    var tilesInset: CGFloat = 4
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        Group {
            switch preview {
            case .none:
                RoundedRectangle(cornerRadius: radius).fill(p.track)
                    .overlay {
                        Image(systemName: "video.slash")
                            .font(.system(size: height * 0.3))
                            .foregroundStyle(p.sec)
                    }
                    .accessibilityLabel("Nessun fotogramma: la finestra di Meet non è mai stata visibile")
            case .placeholder:
                tiles
            case .image(let url):
                if let image = ThumbCache.image(url) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: width, height: height)
                        .clipShape(.rect(cornerRadius: radius))
                } else {
                    tiles
                }
            }
        }
        .frame(width: width, height: height)
        .accessibilityElement()
        .accessibilityLabel(preview == .none ? "Nessun fotogramma: la finestra di Meet non è mai stata visibile" : "Fotogramma di anteprima della call")
    }

    private var tiles: some View {
        RoundedRectangle(cornerRadius: radius).fill(Color(hex: 0x2B2B2F))
            .overlay {
                Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                    GridRow {
                        RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x46464C))
                        RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x3D3D42))
                    }
                    GridRow {
                        RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x3D3D42))
                        RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x46464C))
                    }
                }
                .padding(tilesInset)
            }
    }
}

/// Keyframes are small JPEGs; keep the decoded ones.
@MainActor
enum ThumbCache {
    private static var images: [URL: NSImage] = [:]

    static func image(_ url: URL) -> NSImage? {
        if let cached = images[url] { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        images[url] = image
        return image
    }
}

/// A hairline separator in a card.
struct Hairline: View {
    var color: Color
    var body: some View { Rectangle().fill(color).frame(height: 0.5) }
}

/// A status circle: green check, red cross or red exclamation.
struct StatusIcon: View {
    enum Kind { case ok, denied, error }
    var kind: Kind
    var size: CGFloat = 14
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        let (symbol, color): (String, Color) = switch kind {
        case .ok: ("checkmark", p.green)
        case .denied: ("xmark", .errorRed)
        case .error: ("exclamationmark", .errorRed)
        }
        Circle().fill(color).frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.55, weight: .bold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}
