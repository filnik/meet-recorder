import SwiftUI

/// The canvas colours, light and dark.
struct NotesTheme {
    let fg: Color
    let secondary: Color
    let tertiary: Color
    let window: Color
    let paper: Color
    let card: Color
    let edge: Color
    let separator: Color
    let track: Color
    let buttonBackground: Color
    let buttonEdge: Color
    let link: Color
    let ok: Color
    let error: Color
    let errorBackground: Color
    let chip: Color
    let highlight: Color
    let keyframe: [Color]
    let dark: Bool

    static let primary = Color(hex: 0x0066D6)
    static let errorDot = Color(hex: 0xE5484D)
    static let flag = Color(hex: 0xC99400)
    static let match = Color(red: 1, green: 214 / 255, blue: 10 / 255, opacity: 0.45)
    static let me = Color(hex: 0x0066D6)
    static let others: [Color] = [
        0xD9730D, 0x1F9D74, 0x8E5CC9, 0xB83280, 0x0E7490, 0xA16207, 0x4D7C0F, 0x6B7280,
    ].map { Color(hex: $0) }

    static func impact(_ impact: NotesDocument.KBProposal.Impact) -> Color {
        switch impact {
        case .contradicts: Color(hex: 0xE5484D)
        case .new: Color(hex: 0xE5B000)
        case .enriches: Color(hex: 0x28A745)
        }
    }

    static let light = NotesTheme(
        fg: Color(hex: 0x1D1D1F), secondary: Color(hex: 0x636366), tertiary: Color(hex: 0x3A3A3C),
        window: Color(hex: 0xF6F6F8), paper: .white, card: Color.white.opacity(0.85), edge: .black.opacity(0.08),
        separator: .black.opacity(0.1), track: .black.opacity(0.07), buttonBackground: .white,
        buttonEdge: .black.opacity(0.18), link: Color(hex: 0x0066D6), ok: Color(hex: 0x28A745),
        error: Color(hex: 0xB0000F), errorBackground: Color(red: 215 / 255, green: 0, blue: 21 / 255, opacity: 0.07),
        chip: .black.opacity(0.05), highlight: Color(red: 0, green: 102 / 255, blue: 214 / 255, opacity: 0.1),
        keyframe: [0x2B2B2F, 0x46464C, 0x3D3D42, 0x2B2B2F, 0x3A3A40, 0x46464C].map { Color(hex: $0) }, dark: false)

    static let darkTheme = NotesTheme(
        fg: Color(hex: 0xF5F5F7), secondary: Color(hex: 0xA1A1A6), tertiary: Color(hex: 0xD1D1D6),
        window: Color(hex: 0x1E1E20), paper: Color(hex: 0x262628), card: .white.opacity(0.07), edge: .white.opacity(0.1),
        separator: .white.opacity(0.12), track: .white.opacity(0.1), buttonBackground: .white.opacity(0.12),
        buttonEdge: .white.opacity(0.12), link: Color(hex: 0x4DA3FF), ok: Color(hex: 0x30D158),
        error: Color(hex: 0xFF8A80), errorBackground: Color(red: 1, green: 69 / 255, blue: 58 / 255, opacity: 0.14),
        chip: .white.opacity(0.08), highlight: Color(red: 10 / 255, green: 132 / 255, blue: 1, opacity: 0.2),
        keyframe: [0x111113, 0x3A3A3E, 0x3D3D42, 0x111113, 0x3A3A40, 0x3A3A3E].map { Color(hex: $0) }, dark: true)

    init(
        fg: Color, secondary: Color, tertiary: Color, window: Color, paper: Color, card: Color, edge: Color,
        separator: Color, track: Color, buttonBackground: Color, buttonEdge: Color, link: Color, ok: Color,
        error: Color, errorBackground: Color, chip: Color, highlight: Color, keyframe: [Color], dark: Bool
    ) {
        self.fg = fg
        self.secondary = secondary
        self.tertiary = tertiary
        self.window = window
        self.paper = paper
        self.card = card
        self.edge = edge
        self.separator = separator
        self.track = track
        self.buttonBackground = buttonBackground
        self.buttonEdge = buttonEdge
        self.link = link
        self.ok = ok
        self.error = error
        self.errorBackground = errorBackground
        self.chip = chip
        self.highlight = highlight
        self.keyframe = keyframe
        self.dark = dark
    }

    init(_ scheme: ColorScheme) { self = scheme == .dark ? .darkTheme : .light }
}

extension Color {
    init(hex: Int) {
        self.init(
            .sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

extension Font {
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension EnvironmentValues {
    /// Set by the renderer: no scroll views, no text fields, no video, drawn window chrome.
    @Entry public var notesSnapshot = false
    /// A fixed "now" for elapsed times and "Oggi" in renders.
    @Entry public var notesNow: Date? = nil
}
