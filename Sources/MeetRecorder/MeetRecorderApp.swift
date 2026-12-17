import AppKit
import MeetRecorderIntegration
import MeetRecorderNotes
import MeetRecorderUI
import SwiftUI
import UserNotifications

@main
@MainActor
enum MeetRecorderMain {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// The AppKit side: the status item and its popover, the pill, Settings, the first-launch and "Documento" windows,
/// the notifications. Everything else is in `AppCoordinator`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate, AppShell {
    let coordinator = AppCoordinator()
    private lazy var loginItem = LoginItemModel(service: SystemLoginItem())
    private lazy var updates = SparkleController(menu: coordinator.menu, settings: coordinator.settings)
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private var setupWindow: NSWindow?
    private var restartingForSetup = false
    private var notesWindows: [URL: NSWindow] = [:]
    /// A window keeps only a weak reference to its delegate.
    private var notesDelegates: [URL: NotesWindowDelegate] = [:]
    private var holds = HoldCounter()
    private var appearanceObservation: NSKeyValueObservation?
    /// The pulse of the asking ring in Normale: frames rendered once, swapped by a timer.
    private var pulseTimer: Timer?
    private var pulseFrames: [NSImage] = []
    private var pulseIndex = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator.shell = self
        if SystemPermissions.notificationsAvailable {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.setNotificationCategories(MeetNotifications.categories())
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        statusItem = item
        // The label is an image drawn for the menu bar's appearance: redraw it when that changes.
        appearanceObservation = item.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.redrawStatusItem() }
        }

        let content = PopoverView(model: coordinator.menu, onAction: coordinator.sink)
            .environment(\.notesSlots, coordinator.slots)
        let host = NSHostingController(rootView: content)
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        coordinator.start()
        updates.start()
        redrawStatusItem()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await coordinator.refreshSetup() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard coordinator.needsShutdown else { return .terminateNow }
        Task {
            await coordinator.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: Status item and popover

    @objc private func togglePopover() {
        popover.isShown ? closePopover() : showPopover()
    }

    private func redrawStatusItem() {
        statusItemChanged(coordinator.menu.menuBarState)
    }

    func statusItemChanged(_ state: MenuBarState) {
        guard let button = statusItem?.button else { return }
        StatusItemLabel.apply(state, to: button)
        updatePulse(state, button: button)
    }

    /// While a call asks in Normale the outer red ring pulses, unless Reduce Motion is on (then it stays as drawn).
    private func updatePulse(_ state: MenuBarState, button: NSStatusBarButton) {
        pulseTimer?.invalidate()
        pulseTimer = nil
        guard state.label.pulses, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        pulseFrames = StatusItemLabel.pulseFrames(state, for: button)
        pulseIndex = 0
        guard !pulseFrames.isEmpty else { return }
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let button = self.statusItem?.button, !self.pulseFrames.isEmpty else { return }
                self.pulseIndex = (self.pulseIndex + 1) % self.pulseFrames.count
                button.image = self.pulseFrames[self.pulseIndex]
            }
        }
    }

    func showPopover() {
        guard let button = statusItem?.button, !popover.isShown else { return }
        coordinator.popoverWillOpen()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func closePopover() {
        if popover.isShown { popover.performClose(nil) }
    }

    var popoverWindow: NSWindow? { popover.contentViewController?.view.window }

    func holdPopover(_ hold: Bool) {
        holds.hold(hold)
        popover.behavior = holds.isHeld ? .applicationDefined : .transient
    }

    // MARK: Windows

    func showSettings() {
        loginItem.refresh()
        let window = settingsWindow ?? makeWindow(
            title: "Impostazioni",
            content: SettingsView(model: coordinator.settings, loginItem: loginItem, onAction: coordinator.sink))
        settingsWindow = window
        presentUnderMenuBar(window)
    }

    func checkForUpdates() { updates.check() }

    func setAutomaticUpdateChecks(_ enabled: Bool) { updates.setAutomaticChecks(enabled) }

    func showSetup() {
        let window = setupWindow ?? makeWindow(title: "Meet Recorder", content:
            SetupView(model: coordinator.setup, settings: coordinator.settings, loginItem: loginItem,
                      appIcon: Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
                          .flatMap { NSImage(contentsOf: $0) },
                      onAction: coordinator.sink))
        if setupWindow == nil {
            window.styleMask.insert(.resizable)
            window.contentMinSize = NSSize(width: 520, height: 360)
            window.setContentSize(NSSize(width: 860, height: 620))
        }
        setupWindow = window
        presentUnderMenuBar(window)
    }

    func closeSetup() { setupWindow?.close() }

    func relaunchForSetup() -> Bool {
        guard !restartingForSetup, Bundle.main.bundleURL.pathExtension == "app" else { return false }
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = ["-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open "$2""#,
                              "meet-recorder-relaunch", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        launcher.standardInput = FileHandle.nullDevice
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        do {
            try launcher.run()
            restartingForSetup = true
            NSApp.terminate(nil)
            return true
        } catch { return false }
    }

    func showNotes(_ model: NotesWindowModel) {
        let key = model.callFolder.standardizedFileURL
        let window = notesWindows[key] ?? {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 820),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.title = model.title
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: NotesWindowView(model: model))
            window.setContentSize(NSSize(width: 760, height: 820))
            window.center()
            window.setFrameAutosaveName("notes")
            let delegate = NotesWindowDelegate(model: model)
            window.delegate = delegate
            self.notesDelegates[key] = delegate
            return window
        }()
        notesWindows[key] = window
        present(window)
    }

    private func makeWindow<Content: View>(title: String, content: Content) -> NSWindow {
        let host = NSHostingController(rootView: content)
        host.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        return window
    }

    private func present(_ window: NSWindow) {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Settings and the permissions window open like a menu of the status item, every time: under the menu bar of
    /// the icon's screen, lined up with the icon, with no saved frame.
    private func presentUnderMenuBar(_ window: NSWindow) {
        PanelPlacement.placeUnderMenuBar(window, statusItemWindow: statusItem?.button?.window)
        present(window)
    }

    // MARK: Notifications

    func post(_ content: UNMutableNotificationContent, id: String) {
        guard SystemPermissions.notificationsAvailable else { return }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func removeNotification(id: String) {
        guard SystemPermissions.notificationsAvailable else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let action = response.actionIdentifier
        let content = response.notification.request.content
        let category = content.categoryIdentifier
        let folder = content.userInfo[MeetNotifications.callFolderKey] as? String
        let prompt = content.userInfo[MeetNotifications.promptKey] as? String
        await MainActor.run {
            coordinator.handleNotification(action: action, category: category, callFolder: folder, prompt: prompt)
        }
    }
}
