import AppKit
import MeetRecorderUI
import Sparkle

@MainActor
final class SparkleController: NSObject, SPUUpdaterDelegate {
    private let menu: MenuModel
    private let settings: SettingsModel
    private var controller: SPUStandardUpdaterController?
    private var observations: [NSKeyValueObservation] = []
    /// An update waits for the app to quit. It stays so when the user keeps recording: Sparkle does not call the
    /// delegate again when it retries.
    private(set) var updatePending = false

    init(menu: MenuModel, settings: SettingsModel) {
        self.menu = menu
        self.settings = settings
        super.init()
    }

    func start() {
        settings.hasUpdater = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
        guard controller == nil, settings.hasUpdater else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        let updater = controller.updater
        observations = [\SPUUpdater.canCheckForUpdates, \.automaticallyChecksForUpdates].map { key in
            updater.observe(key) { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        controller.startUpdater()
        refresh()
    }

    func check() {
        guard let controller, controller.updater.canCheckForUpdates else { return }
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    func setAutomaticChecks(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
        refresh()
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        updatePending = true
    }

    private func refresh() {
        guard let updater = controller?.updater else { return }
        menu.updates = updater.canCheckForUpdates ? .ready : .checking
        settings.automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
    }
}
