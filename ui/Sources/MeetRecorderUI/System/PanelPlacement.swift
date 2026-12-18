import AppKit

/// Where a panel opened from the popover goes: above the popover's own window, and out of its way.
public enum PanelPlacement {
    /// One step above `reference` (the popover's window level, read when the panel opens), never below `.floating`.
    public static func level(above reference: NSWindow.Level?) -> NSWindow.Level {
        guard let reference else { return .floating }
        return NSWindow.Level(rawValue: max(reference.rawValue + 1, NSWindow.Level.floating.rawValue))
    }

    /// The origin that centres a panel of `size` on `visible`, moved to the left of `avoiding` when there is room.
    public static func origin(size: CGSize, visible: CGRect, avoiding: CGRect?) -> CGPoint {
        var x = visible.midX - size.width / 2
        let y = visible.midY - size.height / 2
        if let avoiding, avoiding.intersects(CGRect(x: x, y: y, width: size.width, height: size.height)) {
            let left = avoiding.minX - 16 - size.width
            if left >= visible.minX { x = left }
        }
        return CGPoint(x: x, y: y)
    }

    /// Aligns the window with the icon when AppKit has laid it out on this screen.
    public static func underMenuBar(icon: CGRect?, screen: CGRect, visible: CGRect, size: CGSize) -> CGRect {
        let width = min(size.width, visible.width)
        let height = min(size.height, visible.height)
        let right = visible.maxX - width
        let validIcon = icon.flatMap { frame in
            !frame.isEmpty && screen.contains(CGPoint(x: frame.midX, y: frame.midY)) ? frame : nil
        }
        let x = max(visible.minX, min(validIcon?.minX ?? right, right))
        return CGRect(x: x, y: visible.maxY - height, width: width, height: height)
    }

    /// Raises `window` above `reference`, centres it on that window's screen and puts it in front with the keyboard.
    @MainActor
    public static func bringToFront(_ window: NSWindow, above reference: NSWindow?) {
        window.level = level(above: reference?.level)
        window.hidesOnDeactivate = false
        if let screen = reference?.screen ?? NSScreen.main {
            let origin = origin(size: window.frame.size, visible: screen.visibleFrame, avoiding: reference?.frame)
            window.setFrameOrigin(origin)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

/// Keeps the frame in bounds when AppKit applies a hosting controller's preferred size after presentation.
@MainActor
public final class MenuBarWindow: NSWindow {
    private var placement: (icon: CGRect?, screen: CGRect, visible: CGRect)?

    public func placeUnderMenuBar(statusItemWindow: NSWindow?) {
        guard let screen = statusItemWindow?.screen ?? NSScreen.screens.first else { return }
        placeUnderMenuBar(icon: statusItemWindow?.frame, screen: screen.frame, visible: screen.visibleFrame)
    }

    func placeUnderMenuBar(icon: CGRect?, screen: CGRect, visible: CGRect) {
        placement = (icon, screen, visible)
        maxSize = visible.size
        setFrame(positionedFrame(frame), display: false)
    }

    public override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect.size == frame.size ? frameRect : positionedFrame(frameRect), display: flag)
    }

    public override func setFrame(_ frameRect: NSRect, display flag: Bool, animate animateFlag: Bool) {
        super.setFrame(frameRect.size == frame.size ? frameRect : positionedFrame(frameRect),
                       display: flag, animate: animateFlag)
    }

    private func positionedFrame(_ frame: CGRect) -> CGRect {
        guard let placement else { return frame }
        return PanelPlacement.underMenuBar(icon: placement.icon, screen: placement.screen,
                                          visible: placement.visible, size: frame.size)
    }
}
