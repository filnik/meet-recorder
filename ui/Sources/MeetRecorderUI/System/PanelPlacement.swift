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
