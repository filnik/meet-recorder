import AppKit
import SwiftUI

/// The menu bar item: ring mark, red dot while recording, the running time, the blue badge of calls to decide.
public struct MenuBarLabelView: View {
    public let label: MenuBarLabel
    @Environment(\.colorScheme) private var scheme

    public init(state: MenuBarState) {
        label = state.label
    }

    public var body: some View {
        let fg = scheme == .dark ? Color(hex: 0xF5F5F7) : Color(hex: 0x1D1D1F)
        let track = scheme == .dark ? Color.white.opacity(0.3) : Color.black.opacity(0.22)
        HStack(spacing: 5) {
            switch label.mark {
            case .idle:
                AppMark(size: 16, ringColor: fg, dotColor: fg, dotRatio: 6 / 16)
            case .asking:
                ZStack {
                    AppMark(size: 16, ringColor: fg, dotColor: .clear)
                    Circle().strokeBorder(Color.recRed, lineWidth: 1.5).frame(width: 7.2, height: 7.2)
                }
            case .recording:
                AppMark(size: 16, ringColor: fg, dotColor: .recRed, dotRatio: 7.2 / 16)
            case .saving:
                ZStack {
                    Spinner(size: 13, lineWidth: 1.5, color: fg, track: track)
                    Circle().fill(fg).frame(width: 6, height: 6)
                }
                .frame(width: 16, height: 16)
            }
            if let time = label.time {
                Text(time)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(fg)
                    .fixedSize()
            }
            if let badge = label.badge {
                Text("\(badge)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 15, minHeight: 15)
                    .background(Color(hex: 0x0066D6), in: .capsule)
                    .padding(.leading, label.time == nil ? -1 : 1)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .accessibilityElement()
        .accessibilityLabel(label.accessibilityLabel)
    }
}

/// Puts the label on an `NSStatusItem` button as an image, drawn for the menu bar's own appearance.
@MainActor
public enum StatusItemLabel {
    public static func apply(_ state: MenuBarState, to button: NSStatusBarButton) {
        let dark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let renderer = ImageRenderer(
            content: MenuBarLabelView(state: state)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.renderOptions, RenderOptions(isStatic: true))
        )
        renderer.scale = button.window?.backingScaleFactor ?? 2
        if let image = renderer.nsImage {
            image.isTemplate = false
            button.image = image
        }
        button.title = ""
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel(state.label.accessibilityLabel)
    }
}
