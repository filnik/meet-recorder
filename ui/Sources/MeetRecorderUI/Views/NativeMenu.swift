import AppKit
import SwiftUI

/// An item of a native pop-up menu.
enum NativeMenuItem {
    case action(NSAttributedString, checked: Bool = false, handler: @MainActor () -> Void)
    case separator
    /// A non-interactive view, e.g. the wrapped command text.
    case view(AnyView, width: CGFloat)

    static func action(_ title: String, checked: Bool = false, handler: @escaping @MainActor () -> Void) -> NativeMenuItem {
        .action(NSAttributedString(string: title), checked: checked, handler: handler)
    }
}

/// A SwiftUI button that opens a real `NSMenu` under itself, so the label can keep the canvas look (a SwiftUI
/// `Menu` on macOS flattens custom labels). In static renders there is no anchor view.
struct NativeMenuButton<Label: View, Style: ButtonStyle>: View {
    let items: @MainActor () -> [NativeMenuItem]
    let style: Style
    @ViewBuilder let label: () -> Label
    @State private var anchor = MenuAnchor()
    @Environment(\.renderOptions) private var render

    var body: some View {
        Button { anchor.popUp(items()) } label: { label() }
            .buttonStyle(style)
            .background { if !render.isStatic { AnchorView(anchor: anchor) } }
            .accessibilityAddTraits(.isButton)
    }
}

@MainActor
final class MenuAnchor {
    weak var view: NSView?

    func popUp(_ items: [NativeMenuItem]) {
        guard let view else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in items {
            switch item {
            case .action(let title, let checked, let handler):
                let menuItem = ClosureMenuItem(handler: handler)
                menuItem.attributedTitle = title
                menuItem.state = checked ? .on : .off
                menu.addItem(menuItem)
            case .separator:
                menu.addItem(.separator())
            case .view(let content, let width):
                let host = NSHostingView(rootView: content.frame(width: width, alignment: .leading))
                host.frame.size = host.fittingSize
                let menuItem = NSMenuItem()
                menuItem.view = host
                menu.addItem(menuItem)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }
}

private struct AnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: "", action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @MainActor @objc private func fire() { handler() }
}

extension NSAttributedString {
    /// A menu title in two monospaced parts: the main one and a secondary one.
    static func monoPair(_ main: String, _ secondary: String?) -> NSAttributedString {
        let result = NSMutableAttributedString(
            string: main, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)]
        )
        if let secondary {
            result.append(NSAttributedString(
                string: "  " + secondary,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]
            ))
        }
        return result
    }
}
