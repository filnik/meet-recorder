import AppKit
import MeetRecorderCore
import SwiftUI

/// Minimal shell so the core runs end to end; the real UI comes from the design canvas in phase 2.
@main
struct MeetRecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(controller: delegate.controller)
        } label: {
            MenuLabel(controller: delegate.controller, clock: delegate.clock)
        }
    }
}

@MainActor
@Observable
final class Clock {
    var now = Date()
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = RecordingController()
    let clock = Clock()
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.launch()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.clock.now = Date() }
        }
    }

    /// A recording in progress is closed properly before quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard controller.status != .idle, controller.status != .waiting else { return .terminateNow }
        Task {
            await controller.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

struct MenuLabel: View {
    let controller: RecordingController
    let clock: Clock

    var body: some View {
        switch controller.status {
        case .recording(let since):
            Image(systemName: "record.circle.fill")
            Text(Self.elapsed(clock.now.timeIntervalSince(since)))
        case .saving:
            Image(systemName: "arrow.down.circle")
        case .idle, .waiting:
            Image(systemName: controller.notice == nil ? "video" : "video.badge.exclamationmark")
        }
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct MenuContent: View {
    let controller: RecordingController

    var body: some View {
        Text(statusText)
        if let notice = controller.notice { Text(notice) }
        if case .recording = controller.status {
            Button("Ferma") { Task { await controller.stop() } }
        }
        Divider()
        Button("Esci") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusText: String {
        switch controller.status {
        case .idle: "In attesa di una call di Meet"
        case .waiting: "Call trovata, parto fra poco"
        case .recording: "Sto registrando"
        case .saving: "Sto salvando la call"
        }
    }
}
