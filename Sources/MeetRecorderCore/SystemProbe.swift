import CoreAudio
import Foundation
@preconcurrency import ScreenCaptureKit

/// A process that Core Audio lists, with whether it is running audio input and output right now.
public struct AudioProcess: Sendable, Equatable {
    public let pid: pid_t
    public let bundle: String
    public let input: Bool
    public let output: Bool

    var json: [String: Any] { ["pid": Int(pid), "bundle": bundle, "in": input, "out": output] }
}

/// Reads the system: the Chrome windows (by ScreenCaptureKit) and the per-process audio state (by Core Audio's
/// process objects, so our own microphone use does not count as Chrome's).
@MainActor
public final class SystemProbe {
    public private(set) var windows: [UInt32: SCWindow] = [:]
    /// The displays with their frames, in the coordinates of the windows' frames.
    public private(set) var displays: [CGDirectDisplayID: CGRect] = [:]
    private let log: EventLog
    /// Chrome windows that matched once: still listed after a tab switch or after leaving, to log their titles.
    private var tracked = Set<UInt32>()

    public init(log: EventLog) {
        self.log = log
    }

    public func snapshot(pattern: String) async throws -> CallSnapshot {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let regex = try? Regex(pattern)
        var found: [CallWindow] = []
        var byID: [UInt32: SCWindow] = [:]
        for window in content.windows {
            let bundle = window.owningApplication?.bundleIdentifier ?? ""
            guard bundle.hasPrefix(Settings.chromeBundlePrefix) else { continue }
            let title = window.title ?? ""
            let matches = !title.isEmpty && regex.map { title.contains($0) } == true
            let id = UInt32(window.windowID)
            let role = Presenting.role(title: title, height: window.frame.height)
            if matches { tracked.insert(id) }
            guard matches || tracked.contains(id) || role == .sharingBar else { continue }
            found.append(CallWindow(
                id: id, title: title, bundle: bundle, matches: matches, onScreen: window.isOnScreen,
                area: Double(window.frame.width * window.frame.height), role: role))
            byID[id] = window
        }
        found.sort { $0.id < $1.id }
        tracked.formIntersection(Set(found.map(\.id)))
        windows = byID
        displays = Dictionary(content.displays.map { ($0.displayID, $0.frame) }, uniquingKeysWith: { a, _ in a })

        let processes = Self.audioProcesses()
        let chrome = processes.filter { $0.bundle.hasPrefix(Settings.chromeBundlePrefix) }
        let own = processes.first { $0.pid == getpid() }
        log.emitIfChanged("windows", ["windows": found.map { window -> [String: Any] in
            let frame = byID[window.id]?.frame ?? .zero
            return [
                "id": Int(window.id), "title": window.title, "bundle": window.bundle, "matches": window.matches,
                "on_screen": window.onScreen, "frame": [Int(frame.origin.x), Int(frame.origin.y), Int(frame.width), Int(frame.height)],
            ]
        }])
        log.emitIfChanged("audio", [
            "chrome": chrome.map(\.json), "self": own?.json ?? NSNull(),
            "input_users": processes.filter(\.input).map { "\($0.bundle.isEmpty ? "?" : $0.bundle):\($0.pid)" },
        ])
        return CallSnapshot(windows: found, chromeInput: chrome.contains(where: \.input), chromeOutput: chrome.contains(where: \.output))
    }

    static func audioProcesses() -> [AudioProcess] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).compactMap { object in
            guard let pid = property(object, kAudioProcessPropertyPID, pid_t(0)) else { return nil }
            return AudioProcess(
                pid: pid, bundle: string(object, kAudioProcessPropertyBundleID) ?? "",
                input: (property(object, kAudioProcessPropertyIsRunningInput, UInt32(0)) ?? 0) != 0,
                output: (property(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0)
        }.sorted { $0.pid < $1.pid }
    }

    private static func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        guard let value = property(object, selector, Unmanaged<CFString>?.none), let string = value else { return nil }
        return string.takeRetainedValue() as String
    }
}
