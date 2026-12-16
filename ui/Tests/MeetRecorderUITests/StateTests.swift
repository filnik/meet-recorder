import AppKit
import Foundation
import Testing
@testable import MeetRecorderUI

struct MenuBarLabelTests {
    @Test func idleShowsTheMinusOnly() {
        let label = MenuBarState(activity: .idle).label
        #expect(label == MenuBarLabel(mark: .idle, time: nil, badge: nil, accessibilityLabel: "Meet Recorder, in attesa di Meet"))
    }

    @Test func recordingShowsTheFilledPlusAndTime() {
        let label = MenuBarState(activity: .recording(elapsed: 768)).label
        #expect(label.mark == .recording)
        #expect(label.time == "12:48")
        #expect(label.badge == nil)
        #expect(label.accessibilityLabel == "Meet Recorder, registrazione 12:48")
    }

    @Test func askingHasItsOwnMarkAndNoTime() {
        let label = MenuBarState(activity: .asking).label
        #expect(label.mark == .asking)
        #expect(label.mark != MenuBarState(activity: .idle).label.mark)
        #expect(label.time == nil)
        #expect(label.accessibilityLabel == "Meet Recorder, call rilevata, registrare?")
    }

    @Test func savingHasNoTime() {
        let label = MenuBarState(activity: .saving).label
        #expect(label.mark == .saving)
        #expect(label.time == nil)
    }

    @Test func pendingCallsBecomeTheBadge() {
        let label = MenuBarState(activity: .recording(elapsed: 42), pending: 2).label
        #expect(label.badge == 2)
        #expect(label.time == "0:42")
        #expect(label.accessibilityLabel == "Meet Recorder, registrazione 0:42, 2 call da decidere")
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

    @Test func onlyUndecidedVideosCountInTheBadge() {
        let model = MockData.menu(
            session: .idle, recaps: [MockData.recap(), MockData.recap(), MockData.recap(video: .saved(MockData.savedVideo))])
        #expect(model.menuBarState.pending == 2)
    }

    @Test func closingThePopoverMarksOnlyUndecidedVideosPending() {
        let undecided = MockData.recap()
        let saved = MockData.recap(video: .saved(MockData.savedVideo))
        let model = MockData.menu(session: .idle, recaps: [undecided, saved])
        model.popoverDidClose()
        #expect(undecided.isPending)
        #expect(!saved.isPending)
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

    @Test func permissionsReportDeniedAndReady() {
        let model = PermissionsModel(statuses: [.screenRecording: .denied, .microphone: .granted])
        #expect(model.firstDenied == .screenRecording)
        #expect(!model.allGranted)
        model.statuses = [.screenRecording: .granted, .microphone: .granted, .notifications: .granted]
        #expect(model.allGranted)
        #expect(model.firstDenied == nil)
    }
}

struct NotificationTextTests {
    @Test func callDetectedAsksWithRegistraAndNonRegistrare() throws {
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

    @Test func recordingStartedNamesTheCall() {
        let text = MeetNotifications.recordingStartedText(CallHeader(title: "Orbit Daily", code: "abc-defg-hij"))
        #expect(text.title == "Registrazione avviata")
        #expect(text.body == "Orbit Daily · solo la finestra di Meet")
        #expect(MeetNotifications.recordingStartedText(CallHeader(title: nil, code: "abc-defg-hij")).body == "abc-defg-hij · solo la finestra di Meet")
    }

    @Test func notesReadyCountsWithPlurals() {
        let orbit = CallHeader(title: "Orbit Daily", code: nil)
        let many = MeetNotifications.notesReadyText(orbit, decisions: 3, actions: 5, proposals: 2)
        #expect(many.title == "Note pronte · Orbit Daily")
        #expect(many.body == "3 decisioni · 5 azioni · 2 proposte")
        #expect(MeetNotifications.notesReadyText(orbit, decisions: 1, actions: 1, proposals: 1).body == "1 decisione · 1 azione · 1 proposta")
        #expect(MeetNotifications.notesReadyText(orbit, decisions: 0, actions: 2, proposals: 0).body == "2 azioni")
        #expect(MeetNotifications.notesReadyText(orbit, decisions: 0, actions: 0, proposals: 0).body == "Nessuna decisione presa")
    }

    @Test func contentCarriesCategoryAndFolder() {
        let content = MeetNotifications.recordingStarted(CallHeader(title: "Orbit Daily", code: nil), callFolder: "/m/a")
        #expect(content.categoryIdentifier == MeetNotifications.recordingStartedCategory)
        #expect(content.userInfo[MeetNotifications.callFolderKey] as? String == "/m/a")
        let category = MeetNotifications.categories().first { $0.identifier == MeetNotifications.recordingStartedCategory }
        #expect(category?.actions.map(\.title) == ["Ferma", "Ferma e scarta"])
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
    @Test func shortcutsShowAsDrawn() {
        #expect(HotKey.recordPresentedScreen.display == "⌥⌘P")
        #expect(HotKey.mark.display == "⌥⌘M")
        #expect(HotKey.mark.keyCode != HotKey.recordPresentedScreen.keyCode)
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
}

struct EndQuestionTests {
    @Test func theCountdownRoundsUpAndNeverGoesBelowZero() {
        #expect(PillView.closing(10) == "Chiudo la registrazione tra 10 s")
        #expect(PillView.closing(7.4) == "Chiudo la registrazione tra 8 s")
        #expect(PillView.closing(-1) == "Chiudo la registrazione tra 0 s")
    }

    @MainActor @Test func autoCloseIsOnUnlessSettingsSayOtherwise() {
        #expect(SettingsModel(projects: [], accountChoices: [], defaultSaveFolder: "~", quarantineDays: 7).autoClose)
        #expect(PillModel().endPrompt == nil)
    }
}
