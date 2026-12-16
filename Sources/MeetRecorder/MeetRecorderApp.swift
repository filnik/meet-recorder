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
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?
    private var permissionsWindow: NSWindow?
    private var notesWindows: [URL: NSWindow] = [:]
    private var holds = HoldCounter()
    private var appearanceObservation: NSKeyValueObservation?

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
        redrawStatusItem()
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
        guard let button = statusItem?.button else { return }
        StatusItemLabel.apply(coordinator.menu.menuBarState, to: button)
    }

    func statusItemChanged(_ state: MenuBarState) {
        guard let button = statusItem?.button else { return }
        StatusItemLabel.apply(state, to: button)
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

    func popoverDidClose(_ notification: Notification) {
        coordinator.popoverDidClose()
    }

    // MARK: Windows

    func showSettings() {
        let window = settingsWindow ?? makeWindow(
            title: "Impostazioni", content: SettingsView(model: coordinator.settings, onAction: coordinator.sink))
        settingsWindow = window
        present(window)
    }

    func showPermissions() {
        let window = permissionsWindow ?? makeWindow(
            title: "Meet Recorder", content: PermissionsView(model: coordinator.permissions, onAction: coordinator.sink))
        permissionsWindow = window
        Task { await coordinator.refreshPermissions() }
        present(window)
    }

    func closePermissions() {
        permissionsWindow?.close()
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
        window.center()
        return window
    }

    private func present(_ window: NSWindow) {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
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
