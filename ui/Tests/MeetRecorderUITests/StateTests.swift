import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MeetRecorderUI

struct MenuBarLabelTests {
    @Test func normaleIsTheRecorderLookWithTheTimeOnlyWhileRecording() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(MenuBarState(activity: .idle).label == MenuBarLabel(mark: .ring, accessibilityLabel: "Meet Recorder, in attesa di Meet"))
            let asking = MenuBarState(activity: .asking).label
            #expect(asking == MenuBarLabel(mark: .askRing, pulses: true, accessibilityLabel: "Meet Recorder, call rilevata, registrare?"))
            let recording = MenuBarState(activity: .recording(elapsed: 768)).label
            #expect(recording == MenuBarLabel(mark: .recordDot, time: "12:48", accessibilityLabel: "Meet Recorder, registrazione 12:48"))
            #expect(MenuBarState(activity: .recording(elapsed: 35999)).label.time == "9:59:59")
            #expect(MenuBarState(activity: .saving).label == MenuBarLabel(mark: .spinner, accessibilityLabel: "Meet Recorder, salvo gli ultimi file"))
        }
    }

    @Test func discretaIsAMinusAndAPlusWithNoTimeAndNoPulse() {
        let states: [(MenuBarState.Activity, MenuBarLabel.Mark)] = [
            (.idle, .minus), (.asking, .minus), (.recording(elapsed: 768), .plus), (.saving, .plus),
        ]
        for (activity, mark) in states {
            let label = MenuBarState(activity: activity, mode: .discreet).label
            #expect(label.mark == mark)
            #expect(label.time == nil)
            #expect(!label.pulses)
            #expect(label.accessibilityLabel == MenuBarState(activity: activity).label.accessibilityLabel)
        }
    }
}

@MainActor
struct MenuModelTests {
    @Test func sessionMapsToTheMenuBarActivity() {
        let model = MockData.menu(session: .permissionDenied)
        #expect(model.menuBarState == MenuBarState(activity: .idle))
        model.session = .recording(MockData.recording())
        #expect(model.menuBarState.activity == .recording(elapsed: 768))
        model.session = .saving(MockData.orbit)
        #expect(model.menuBarState.activity == .saving)
        model.session = .asking(CallPrompt(id: "q1", header: MockData.orbit))
        #expect(model.menuBarState.activity == .asking)
    }

    @Test func afterNonRegistrareTheMenuBarIsIdleAgain() {
        let model = MockData.menu(session: .asking(CallPrompt(id: "q1", header: MockData.orbit, declined: true)))
        #expect(model.menuBarState.activity == .idle)
        #expect(!model.menuBarState.label.pulses)
    }

    @Test func theCallModeWinsOverTheDefaultAndTheDefaultShowsWithoutACall() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            let model = MockData.menu(session: .idle)
            #expect(model.menuBarState.mode == .normal)
            model.defaultMode = .discreet
            #expect(model.menuBarState.label.mark == .minus)
            model.session = .recording(MockData.recording())
            model.callMode = .normal
            #expect(model.menuBarState.label.mark == .recordDot)
            model.callMode = .discreet
            #expect(model.menuBarState.label == MenuBarLabel(mark: .plus, accessibilityLabel: "Meet Recorder, registrazione 12:48"))
            model.session = .idle
            model.callMode = nil
            model.defaultMode = .normal
            #expect(model.menuBarState.label.mark == .ring)
        }
    }

    @Test func aFinishedCallStartsNotSavedAndTheMenuBarHasNoCount() {
        let recap = MockData.recap()
        #expect(recap.video == .notSaved)
        let model = MockData.menu(session: .idle, recaps: [recap, MockData.recap()])
        #expect(model.menuBarState == MenuBarState(activity: .idle))
    }

    @Test func modesHaveTheirLabelsAndSettingsSummaries() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(RecordingModeChoice.normal.label == "Normale")
            #expect(RecordingModeChoice.discreet.label == "Discreta")
            #expect(RecordingModeChoice.normal.summary == "Pallino rosso e tempo nella barra dei menu")
            #expect(RecordingModeChoice.discreet.summary.hasSuffix("macOS mostra comunque il suo indicatore di registrazione"))
            #expect(RecordingModeChoice.normal.toggled == .discreet && RecordingModeChoice.discreet.toggled == .normal)
            let settings = SettingsModel(projects: [], accountChoices: [], defaultSaveFolder: "~", quarantineDays: 7)
            #expect(settings.recordingMode == .normal && settings.rememberedMeetings.isEmpty)
            #expect(RememberedMeetingRow(id: "name:x", name: nil, code: "abc-defg-hij", mode: .discreet).displayName == "abc-defg-hij")
        }
    }

    @Test func choosingTheDefaultCodexDirectorySelectsTheDefaultMenuItem() {
        let settings = MockData.settings()
        #expect(settings.chooseCodexDirectory("~/.codex/") == nil)
        #expect(settings.codexDirectories.isEmpty)
        let path = "/tmp/progetto-esempio"
        let canonical = settings.codexAccountKey(path)
        #expect(settings.chooseCodexDirectory(path) == canonical)
        #expect(settings.chooseCodexDirectory(canonical) == canonical)
        #expect(settings.codexDirectories == [canonical])
    }

    @Test func addingAnExistingProjectSelectsItsRowAndPreservesItsEngine() {
        let settings = MockData.settings()
        settings.projects = []
        let first = settings.addProject(ProjectSetting(
            name: "Progetto di prova", path: "/tmp/example-project", accountConfigDir: "/tmp/example-account", engine: .codex))
        let again = settings.addProject(ProjectSetting(
            name: "Altro nome", path: "/tmp/example-project/.", accountConfigDir: nil))
        #expect(again == first)
        #expect(settings.projects.count == 1)
        #expect(settings.projects.first?.name == "Progetto di prova")
        #expect(settings.projects.first?.engine == .codex)
        #expect(settings.projects.first?.accountConfigDir == "/tmp/example-account")
    }

    @Test func recapQuestionsComeFromTheField() {
        let recap = MockData.recap(question: "Abbiamo fissato la data del rilascio?\nChi la comunica?")
        #expect(recap.questions == ["Abbiamo fissato la data del rilascio?", "Chi la comunica?"])
    }

    @Test func theFloatingPanelIsOffByDefaultAndNothingIsHidden() {
        #expect(!MockData.settings().floatingPanel)
        #expect(!MockData.menu(session: .idle).pillHidden)
        #expect(UIAction.closePill != UIAction.showPill)
    }

    @Test func quarantineDaysStayInRange() {
        let settings = MockData.settings()
        settings.quarantineDays = 0
        #expect(settings.quarantineDays == 1)
        settings.quarantineDays = 400
        #expect(settings.quarantineDays == 90)
    }

    @Test func setupReportsEachPermissionStatus() {
        let model = SetupModel(state: SetupState(step: .screen))
        model.permissions = [.screenRecording: .denied, .microphone: .granted]
        #expect(model.permission(.screenRecording) == .denied)
        #expect(model.permission(.microphone) == .granted)
        #expect(model.permission(.notifications) == .notDetermined)
    }
}

struct NotificationTextTests {
    @Test func callDetectedAsksWithRegistraAndNonRegistrare() throws {
        try L10n.$bundle.withValue(L10n.resources(for: "it")) {
            let prompt = CallPrompt(id: "q1", header: CallHeader(title: "Orbit Daily", code: nil))
            let content = MeetNotifications.callDetected(prompt)
            #expect(content.title == "Call rilevata")
            #expect(content.body == "Orbit Daily · registro solo se premi Registra")
            #expect(content.categoryIdentifier == MeetNotifications.callDetectedCategory)
            #expect(content.userInfo[MeetNotifications.promptKey] as? String == "q1")
            let category = try #require(MeetNotifications.categories().first { $0.identifier == MeetNotifications.callDetectedCategory })
            #expect(category.actions.map(\.title) == ["Registra", "Non registrare"])
            #expect(category.actions.map(\.identifier) == [MeetNotifications.recordAction, MeetNotifications.dontRecordAction])
        }
    }

    @Test func recordingStartedNamesTheCall() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            let text = MeetNotifications.recordingStartedText(CallHeader(title: "Orbit Daily", code: "abc-defg-hij"))
            #expect(text.title == "Registrazione avviata")
            #expect(text.body == "Orbit Daily · solo la finestra di Meet")
            #expect(MeetNotifications.recordingStartedText(CallHeader(title: nil, code: "abc-defg-hij")).body == "abc-defg-hij · solo la finestra di Meet")
            #expect(MeetNotifications.recordingStartedText(CallHeader(title: "Orbit Daily", code: nil), presentedScreen: true).body
                == "Orbit Daily · Meet e ciò che presenti")
        }
    }

    @Test func notesReadyCountsWithPlurals() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            let orbit = CallHeader(title: "Orbit Daily", code: nil)
            let many = MeetNotifications.notesReadyText(orbit, decisions: 3, actions: 5, proposals: 2)
            #expect(many.title == "Note pronte · Orbit Daily")
            #expect(many.body == "3 decisioni · 5 azioni · 2 proposte")
            #expect(MeetNotifications.notesReadyText(orbit, decisions: 1, actions: 1, proposals: 1).body == "1 decisione · 1 azione · 1 proposta")
            #expect(MeetNotifications.notesReadyText(orbit, decisions: 0, actions: 2, proposals: 0).body == "2 azioni")
            #expect(MeetNotifications.notesReadyText(orbit, decisions: 0, actions: 0, proposals: 0).body == "Nessuna decisione presa")
        }
    }

    @Test func contentCarriesCategoryAndFolder() {
        let content = MeetNotifications.recordingStarted(CallHeader(title: "Orbit Daily", code: nil), callFolder: "/m/a")
        #expect(content.categoryIdentifier == MeetNotifications.recordingStartedCategory)
        #expect(content.userInfo[MeetNotifications.callFolderKey] as? String == "/m/a")
        let category = MeetNotifications.categories().first { $0.identifier == MeetNotifications.recordingStartedCategory }
        #expect(category?.actions.map(\.identifier) == [MeetNotifications.stopAction, MeetNotifications.stopAndDiscardAction])
    }
}

struct SaveFolderMemoryTests {
    @Test func remembersTheLastExistingFolderElseFallsBack() throws {
        let suite = "MeetRecorderUITests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = SaveFolderMemory(defaults: defaults)
        let fallback = URL(fileURLWithPath: "/fallback")
        #expect(memory.initialFolder(fallback: fallback) == fallback)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        memory.remember(savedFile: folder.appendingPathComponent("2026-12-07 0945 Orbit Daily.mp4"))
        #expect(memory.initialFolder(fallback: fallback).path == folder.path)

        try FileManager.default.removeItem(at: folder)
        #expect(memory.initialFolder(fallback: fallback) == fallback)
    }
}

struct HotKeyTests {
    @Test func shortcutsHaveDistinctRegistrationPairs() {
        let shortcuts = [HotKey.discreet, HotKey.mark, HotKey.recordPresentedScreen]
        #expect(Set(shortcuts.map { [$0.keyCode, $0.modifiers] }).count == shortcuts.count)
    }

    @Test func shortcutsShowAsDrawn() {
        #expect(HotKey.recordPresentedScreen.display == "⌥⌘P")
        #expect(HotKey.mark.display == "⌥⌘M")
        #expect(HotKey.discreet.display == "⌃⌥⌘H")
    }
}

@MainActor
struct PillPanelTests {
    @Test func panelIsHiddenFromSharingAndNeverActivatesTheApp() {
        let panel = PillPanel(contentRect: .zero)
        #expect(panel.sharingType == .none)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        #expect(!panel.hidesOnDeactivate)
    }
}

struct PanelPlacementTests {
    @Test func aPanelIsOneLevelAboveThePopoverAndNeverBelowFloating() {
        let popover = NSWindow.Level(rawValue: 101)
        #expect(PanelPlacement.level(above: popover).rawValue == 102)
        #expect(PanelPlacement.level(above: nil) == .floating)
        #expect(PanelPlacement.level(above: .normal) == .floating)
    }

    @Test func aPanelIsCentredAndMovedLeftOfThePopoverWhenTheyOverlap() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 400, height: 300)
        #expect(PanelPlacement.origin(size: size, visible: screen, avoiding: nil) == CGPoint(x: 300, y: 250))
        let far = CGRect(x: 900, y: 600, width: 80, height: 100)
        #expect(PanelPlacement.origin(size: size, visible: screen, avoiding: far).x == 300)
        let over = CGRect(x: 500, y: 300, width: 300, height: 400)
        #expect(PanelPlacement.origin(size: size, visible: screen, avoiding: over).x == CGFloat(84))
        let tight = CGRect(x: 100, y: 300, width: 800, height: 400)
        #expect(PanelPlacement.origin(size: size, visible: screen, avoiding: tight).x == 300)
    }

    private let settings = CGSize(width: 480, height: 600)

    private func placed(icon: CGRect?, visible: CGRect, screen: CGRect? = nil, size: CGSize? = nil) -> CGRect {
        let bounds = screen ?? CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: visible.height + 40)
        return PanelPlacement.underMenuBar(icon: icon, screen: bounds, visible: visible, size: size ?? settings)
    }

    @Test func anIconNearTheRightEdgeKeepsTheWindowUnderTheMenuBarAndFlushWithTheRightEdge() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let icon = CGRect(x: 1400, y: 944, width: 28, height: 38)
        #expect(placed(icon: icon, visible: visible).origin == CGPoint(x: 1032, y: 344))
    }

    @Test func anIconNearTheLeftEdgeLinesTheWindowUpWithItAndADockOnTheLeftPushesItRight() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let icon = CGRect(x: 120, y: 944, width: 28, height: 38)
        #expect(placed(icon: icon, visible: visible).origin == CGPoint(x: 120, y: 344))
        let besideDock = CGRect(x: 80, y: 0, width: 1432, height: 944)
        let behindDock = CGRect(x: 40, y: 944, width: 28, height: 38)
        let fullScreen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        #expect(placed(icon: behindDock, visible: besideDock, screen: fullScreen).origin == CGPoint(x: 80, y: 344))
    }

    @Test func aSecondaryScreenWithANegativeOriginKeepsTheWindowOnThatScreen() {
        let left = CGRect(x: -1920, y: -200, width: 1920, height: 1055)
        let icon = CGRect(x: -60, y: 855, width: 28, height: 25)
        #expect(placed(icon: icon, visible: left).origin == CGPoint(x: -480, y: 255))
        let below = CGRect(x: 0, y: -1080, width: 1920, height: 1055)
        let iconBelow = CGRect(x: 300, y: -25, width: 28, height: 25)
        #expect(placed(icon: iconBelow, visible: below).origin == CGPoint(x: 300, y: -625))
    }

    @Test func aSecondaryScreenAboveThePrimaryOpensTheWindowUnderItsOwnMenuBar() {
        let above = CGRect(x: -500, y: 982, width: 2560, height: 1415)
        let icon = CGRect(x: 1900, y: 2397, width: 28, height: 25)
        #expect(placed(icon: icon, visible: above).origin == CGPoint(x: 1580, y: 1797))
    }

    @Test(arguments: [nil, .zero, CGRect(x: -800, y: 810, width: 24, height: 28)] as [CGRect?])
    func aMissingOrInvalidIconFallsBackToTheRight(icon: CGRect?) {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 810)
        #expect(placed(icon: icon, visible: visible).origin == CGPoint(x: 960, y: 210))
    }

    @Test func anOversizedWindowFitsTheVisibleFrame() {
        let narrow = CGRect(x: 90, y: 60, width: 400, height: 710)
        let icon = CGRect(x: 450, y: 770, width: 28, height: 30)
        #expect(placed(icon: icon, visible: narrow, size: CGSize(width: 600, height: 900)) == narrow)
    }

    @MainActor
    @Test func aHiddenHostingWindowStaysUnderTheMenuBarAfterItsContentResizes() async throws {
        func content(width: CGFloat, height: CGFloat) -> some View {
            Text("Impostazioni").frame(width: width, height: height)
        }
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 780)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 820)
        let icon = CGRect(x: 1400, y: 785, width: 24, height: 24)
        let host = NSHostingController(rootView: content(width: 600, height: 420))
        host.sizingOptions = [.preferredContentSize]
        let window = MenuBarWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.placeUnderMenuBar(icon: icon, screen: screen, visible: visible)
        host.view.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(2)
        while window.frame.width != 600 && Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(window.frame.width == 600)
        #expect(window.frame.maxX == visible.maxX)
        #expect(window.frame.maxY == visible.maxY)

        host.rootView = content(width: 720, height: 1000)
        host.view.layoutSubtreeIfNeeded()
        while window.frame.width != 720 && Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(window.frame == CGRect(x: 720, y: 0, width: 720, height: 780))
        #expect(!window.isVisible)
    }

    @MainActor
    @Test func settingsOnASmallDisplayScrollWithinTheVisibleFrame() throws {
        let visible = CGRect(x: 0, y: 58, width: 1440, height: 735)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 825)
        let model = MockData.settings()
        model.projects = (1...18).map { index in
            ProjectSetting(name: "Esempio \(index)", path: "/tmp/progetto-esempio/\(index)", accountConfigDir: nil)
        }
        let host = NSHostingController(rootView: SettingsView(model: model, onAction: .ignore))
        host.sizingOptions = []
        let window = MenuBarWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setContentSize(SettingsView.idealSize)
        window.placeUnderMenuBar(icon: nil, screen: screen, visible: visible)
        host.view.layoutSubtreeIfNeeded()

        func scrollView(in view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap(scrollView).first
        }
        let scroll = try #require(scrollView(in: host.view))
        let document = try #require(scroll.documentView)
        #expect(document.frame.height > scroll.contentView.bounds.height)
        #expect(visible.contains(window.frame))
        #expect(window.frame.maxY == visible.maxY)
        #expect(window.frame.width == SettingsView.idealSize.width)
        #expect(!window.isVisible)
    }
}

struct EndQuestionTests {
    @Test func theCountdownRoundsUpAndNeverGoesBelowZero() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(PillView.endSubtitle(remaining: 10) == "Chiudo la registrazione tra 10 s")
            #expect(PillView.endSubtitle(remaining: 7.4) == "Chiudo la registrazione tra 8 s")
            #expect(PillView.endSubtitle(remaining: -1) == "Chiudo la registrazione tra 0 s")
        }
    }

    @Test func withAutoCloseOffItWaitsForTheChoice() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(PillView.endSubtitle(remaining: nil) == "Continuo a registrare finché non scegli")
        }
    }

    @Test func theRingDrainsFromFullToEmpty() {
        #expect(PillView.ringFraction(remaining: 10) == 1)
        #expect(PillView.ringFraction(remaining: 4) == 0.4)
        #expect(PillView.ringFraction(remaining: -2) == 0)
        #expect(PillView.ringFraction(remaining: 12) == 1)
    }

    @MainActor @Test func autoCloseIsOnUnlessSettingsSayOtherwise() {
        #expect(SettingsModel(projects: [], accountChoices: [], defaultSaveFolder: "~", quarantineDays: 7).autoClose)
        #expect(PillModel().endPrompt == nil)
    }
}


@MainActor
@Test func editingAProjectFolderRejectsAnAliasOfAnotherProjectWithoutChangingEitherRow() {
    let model = MockData.settings()
    let first = ProjectSetting(name: "orbit-app", path: "/tmp/orbit-app", accountConfigDir: nil)
    let second = ProjectSetting(name: "helios", path: "/tmp/helios", accountConfigDir: nil, engine: .codex)
    model.projects = [first, second]
    #expect(!model.updateProjectFolder(second.id, to: "/tmp/progetto-esempio/../orbit-app"))
    #expect(model.projects == [first, second])
    #expect(model.updateProjectFolder(second.id, to: "/tmp/progetto-esempio"))
    #expect(model.projects.last?.path == "/tmp/progetto-esempio")
    var duplicate = second
    duplicate.path = first.path
    model.projects = [first, duplicate]
    #expect(model.hasDuplicateFolder(duplicate))
    #expect(model.hasDuplicateFolder(first))
}
