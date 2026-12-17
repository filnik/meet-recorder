import AppKit
import MeetRecorderUI
import Sparkle

@MainActor
final class SparkleController {
    private let menu: MenuModel
    private let settings: SettingsModel
    private var controller: SPUStandardUpdaterController?
    private var observations: [NSKeyValueObservation] = []

    init(menu: MenuModel, settings: SettingsModel) {
        self.menu = menu
        self.settings = settings
    }

    func start() {
        // Only distribution bundles include the public key.
        guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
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

    private func refresh() {
        guard let updater = controller?.updater else { return }
        menu.canCheckForUpdates = updater.canCheckForUpdates
        settings.automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
    }
}
