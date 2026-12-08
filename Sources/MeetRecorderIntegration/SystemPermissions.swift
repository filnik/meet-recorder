@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import MeetRecorderUI
import UserNotifications

/// The three permissions of the first-launch window, read from and asked to macOS.
@MainActor
public enum SystemPermissions {
    /// macOS cannot tell "never asked" from "denied" for Screen Recording: the app remembers that it asked.
    static let screenAskedKey = "screenRecordingAsked"

    /// UNUserNotificationCenter needs an app bundle; `swift run` has none.
    public static var notificationsAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    public static func screenGranted() -> Bool { CGPreflightScreenCaptureAccess() }

    public static func statuses(_ defaults: UserDefaults = .standard) async -> [PermissionKind: PermissionStatus] {
        let screen: PermissionStatus = screenGranted()
            ? .granted : defaults.bool(forKey: screenAskedKey) ? .denied : .notDetermined
        let microphone: PermissionStatus = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
        var notifications = PermissionStatus.notDetermined
        if notificationsAvailable {
            notifications = switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
            case .authorized, .provisional, .ephemeral: .granted
            case .notDetermined: .notDetermined
            default: .denied
            }
        }
        return [.screenRecording: screen, .microphone: microphone, .notifications: notifications]
    }

    public static func request(_ kind: PermissionKind, _ defaults: UserDefaults = .standard) async {
        switch kind {
        case .screenRecording:
            defaults.set(true, forKey: screenAskedKey)
            _ = CGRequestScreenCaptureAccess()
        case .microphone:
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .notifications:
            guard notificationsAvailable else { return }
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }
}
