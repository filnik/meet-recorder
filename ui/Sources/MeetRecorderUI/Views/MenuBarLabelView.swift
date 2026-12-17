import AppKit
import SwiftUI

/// The menu bar item. Normale: a ring, a red ring that pulses while a call asks, the ring with a red dot and the running
/// time while recording, an arc while saving. Discreta: a minus, then a plus while recording and saving, in the menu
/// bar's own colour and nothing else.
public struct MenuBarLabelView: View {
    public let label: MenuBarLabel
    /// 0…1 along the pulse of the asking halo; 0.5 is the static frame.
    let pulse: Double
    @Environment(\.colorScheme) private var scheme

    public init(state: MenuBarState, pulse: Double = 0.5) {
        label = state.label
        self.pulse = pulse
    }

    public var body: some View {
        let dark = scheme == .dark
        let fg = dark ? Color(hex: 0xF5F5F7) : Color(hex: 0x1D1D1F)
        let red = dark ? Color.pillRed : Color.recRed
        HStack(spacing: 5) {
            Group {
                switch label.mark {
                case .ring:
                    AppMark(size: 16, ringColor: fg, dotColor: .clear)
                case .askRing:
                    ZStack {
                        Circle().strokeBorder(red.opacity(0.15 + 0.5 * pulse), lineWidth: 1)
                        Circle().strokeBorder(red, lineWidth: 1.5).frame(width: 13.3, height: 13.3)
                    }
                case .recordDot:
                    AppMark(size: 16, ringColor: fg, dotColor: red)
                case .spinner:
                    Spinner(size: 14.6, lineWidth: 1.5, color: fg, track: dark ? .white.opacity(0.3) : .black.opacity(0.22))
                case .minus:
                    MarkSymbol(name: "minus.circle", color: fg)
                case .plus:
                    MarkSymbol(name: "plus.circle", color: fg)
                }
            }
            .frame(width: 16, height: 16)
            if let time = label.time {
                Text(time)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(fg)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel(label.accessibilityLabel)
    }
}

private struct MarkSymbol: View {
    var name: String
    var color: Color

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(color)
            .frame(width: 16, height: 16)
    }
}

/// Puts the label on an `NSStatusItem` button as an image, drawn for the menu bar's own appearance.
@MainActor
public enum StatusItemLabel {
    /// Frames of one pulse of the asking halo, cycled by the app while `MenuBarLabel.pulses`.
    public static let pulseFrameCount = 8

    public static func apply(_ state: MenuBarState, to button: NSStatusBarButton, pulse: Double = 0.5) {
        if let image = image(state, for: button, pulse: pulse) { button.image = image }
        button.title = ""
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel(state.label.accessibilityLabel)
    }

    /// The images of one pulse, along a sine: rendered once, then swapped on the button.
    public static func pulseFrames(_ state: MenuBarState, for button: NSStatusBarButton) -> [NSImage] {
        (0..<pulseFrameCount).compactMap { index in
            let phase = Double(index) / Double(pulseFrameCount)
            return image(state, for: button, pulse: (1 - cos(2 * .pi * phase)) / 2)
        }
    }

    static func image(_ state: MenuBarState, for button: NSStatusBarButton, pulse: Double) -> NSImage? {
        let dark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let renderer = ImageRenderer(
            content: MenuBarLabelView(state: state, pulse: pulse)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.renderOptions, RenderOptions(isStatic: true))
        )
        renderer.scale = button.window?.backingScaleFactor ?? 2
        let image = renderer.nsImage
        image?.isTemplate = false
        return image
    }
}
