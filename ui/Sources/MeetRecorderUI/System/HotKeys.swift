import Carbon.HIToolbox
import Foundation

/// A global shortcut.
public struct HotKey: Hashable, Sendable {
    public let keyCode: UInt32
    /// Carbon modifier mask (`cmdKey | optionKey`).
    public let modifiers: UInt32
    public let display: String

    public init(keyCode: UInt32, modifiers: UInt32, display: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.display = display
    }

    /// ⌥⌘P: "Registra anche lo schermo o la finestra che presento".
    public static let recordPresentedScreen = HotKey(
        keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(optionKey | cmdKey), display: "⌥⌘P"
    )
    /// ⌃⌥⌘H: Normale ⇄ Discreta during a recording.
    public static let discreet = HotKey(
        keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(controlKey | optionKey | cmdKey), display: "⌃⌥⌘H"
    )
    /// ⌥⌘M: "Segna".
    public static let mark = HotKey(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(optionKey | cmdKey), display: "⌥⌘M")
}

/// System-wide shortcuts through Carbon `RegisterEventHotKey`: it needs no Accessibility or Input Monitoring
/// permission and swallows the key, while an `NSEvent` global monitor needs that permission and cannot stop the
/// key from reaching the app in front.
@MainActor
public final class GlobalHotKeys {
    private static let signature: OSType = 0x4D52_4543 // "MREC"
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: @MainActor () -> Void] = [:]
    private var handler: EventHandlerRef?
    private var nextID: UInt32 = 1

    public init() {}

    /// False when another app already owns the shortcut.
    @discardableResult
    public func register(_ key: HotKey, action: @escaping @MainActor () -> Void) -> Bool {
        guard installHandler() else { return false }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: nextID)
        let status = RegisterEventHotKey(key.keyCode, key.modifiers, id, GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[nextID] = ref
        actions[nextID] = action
        nextID += 1
        return true
    }

    public func unregisterAll() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        actions.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    fileprivate func fire(_ id: UInt32) {
        actions[id]?()
    }

    private func installHandler() -> Bool {
        if handler != nil { return true }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetEventDispatcherTarget(), hotKeyCallback, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        return status == noErr
    }
}

/// Carbon delivers hot keys on the main thread's event loop.
private func hotKeyCallback(_: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
        MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
    )
    guard status == noErr else { return status }
    let id = hotKeyID.id
    let address = Int(bitPattern: userData)
    MainActor.assumeIsolated {
        guard let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
        Unmanaged<GlobalHotKeys>.fromOpaque(pointer).takeUnretainedValue().fire(id)
    }
    return noErr
}
