import AppKit
import Foundation
import SwiftUI
import Testing
import Vision
@testable import MeetRecorderUI

struct SetupStateTests {
    @Test func completeOrder() {
        let expected: [SetupStep] = [.screen, .microphone, .notifications, .tools, .projects, .preferences]
        var state = SetupState()
        #expect(state.steps == expected)
        for (index, step) in expected.enumerated() {
            #expect(state.step == step)
            #expect(state.position == index + 1)
            #expect(!state.completed)
            state.advance()
        }
        #expect(state.completed)
        state.reopen()
        #expect(state.step == .preferences)
        #expect(!state.completed)
    }

    @Test(arguments: [SetupStep.tools, .projects])
    func skippingRemovesAllNotesSteps(step: SetupStep) {
        var state = SetupState(step: step)
        state.skipNotes()
        #expect(state.steps == [.screen, .microphone, .notifications, .preferences])
        #expect(state.step == .preferences)
        #expect(state.position == 4)
        state.back()
        #expect(state.step == .notifications)
        state.advance()
        #expect(state.step == .preferences)
        state.advance()
        #expect(state.completed)
        state.reopen()
        #expect(state.step == .preferences)
        state.enableNotes()
        #expect(state.step == .tools)
        #expect(state.steps.count == 6)
    }

    @Test func checkpointRoundTripAndRestart() throws {
        var state = SetupState(step: .screen, includesNotes: false)
        state.requireRestart(true)
        let data = try JSONEncoder().encode(state)
        let resumed = try JSONDecoder().decode(SetupState.self, from: data)
        #expect(resumed == state)
        #expect(resumed.restartRequired)
        #expect(!resumed.includesNotes)
    }

    @Test(arguments: ["welcome": SetupStep.screen, "model": .tools, "skill": .projects, "finish": .preferences])
    func migratesRemovedSteps(saved: String, current: SetupStep) throws {
        let data = Data("""
        {"step":"\(saved)","includesNotes":true,"completed":false,"restartRequired":false,"grants":["screenRecording"]}
        """.utf8)
        let state = try JSONDecoder().decode(SetupState.self, from: data)
        #expect(state.step == current)
        #expect(!state.completed)
        let updated = try JSONEncoder().encode(state)
        let roundTrip = try JSONDecoder().decode(SetupState.self, from: updated)
        #expect(roundTrip == state)
    }
}

@MainActor
@Test(arguments: SetupStep.allCases)
func setupWindowKeepsItsMinimumAndIdealSize(step: SetupStep) {
    let view = SetupView(model: SetupModel(state: SetupState(step: step)), settings: MockData.settings(),
                         onAction: ActionSink { _ in })
    let host = NSHostingController(rootView: view)
    host.sizingOptions = [.preferredContentSize]
    host.view.layoutSubtreeIfNeeded()
    #expect(host.sizeThatFits(in: .zero) == SetupView.minimumSize)
    #expect(host.preferredContentSize == SetupView.idealSize)
}

@MainActor
@Test func notesSetupAcceptsOnlyTheSignedInEngine() {
    let model = SetupModel(state: SetupState())
    let settings = SettingsModel(projects: [], accountChoices: [nil], defaultSaveFolder: "/tmp/demo", quarantineDays: 7)
    settings.codexAccountChoices = [nil]
    model.tools = [.whisper: .ready, .python: .ready, .claude: .missing, .account: .missing,
                   .codex: .ready, .codexAccount: .ready]
    model.codexAccountChecks[""] = .ready
    #expect(model.toolsReady(in: settings))
    model.codexAccountChecks[""] = .missing
    #expect(!model.toolsReady(in: settings))
    settings.accountChoices.append("~/.claude-demo")
    #expect(!model.toolsReady(in: settings))
    model.tools[.claude] = .ready
    #expect(model.toolsReady(in: settings))
    settings.accountChoices = [nil]
    model.accountChecks[""] = .ready
    #expect(model.toolsReady(in: settings))
    model.tools[.python] = .missing
    #expect(!model.toolsReady(in: settings))
}

@MainActor
@Test func sharedProjectAccountsHaveOneLoginBlockOnlyWhileTheyNeedAttention() {
    let model = SetupModel(state: SetupState(step: .projects))
    let shared = "~/.claude-demo"
    let projects = [
        ProjectSetting(name: "Esempio", path: "/tmp/progetto-esempio", accountConfigDir: shared),
        ProjectSetting(name: "Orbit", path: "/tmp/orbit-app", accountConfigDir: shared),
        ProjectSetting(name: "Demo", path: "/tmp/demo", accountConfigDir: nil, engine: .codex)
    ]
    model.accountChecks[shared] = .missing
    model.codexAccountChecks[""] = .ready
    #expect(model.projectAccountsNeedingAttention(projects) == [.init(engine: .claude, directory: shared)])
    model.accountChecks[shared] = .ready
    #expect(model.projectAccountsNeedingAttention(projects).isEmpty)
}

@MainActor
private func renderedText<V: View>(_ view: V, size: CGSize, language: String) throws -> [(String, CGRect)] {
    let image = ImageRenderer(content: view
        .environment(\.renderOptions, RenderOptions(isStatic: true))
        .frame(width: size.width, height: size.height))
    image.scale = 2
    let pixels = try #require(image.cgImage)
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = [language == "it" ? "it-IT" : "en-US"]
    try VNImageRequestHandler(cgImage: pixels).perform([request])
    return (request.results ?? []).compactMap { observation in
        observation.topCandidates(1).first.map { ($0.string, observation.boundingBox) }
    }
}

@MainActor
@Test(arguments: ["en", "it"])
func deniedScreenSetupShowsTheReasonAndRecoveryAndKeepsTheFooterAtMinimumSize(language: String) throws {
    try L10n.$bundle.withValue(L10n.resources(for: language)) {
        let model = SetupModel()
        model.permissions[.screenRecording] = .denied
        let view = SetupView(model: model, settings: MockData.settings(), onAction: .ignore)
        let small = try renderedText(view.environment(\.dynamicTypeSize, .accessibility3),
                                     size: SetupView.minimumSize, language: language)
        let full = try renderedText(view, size: SetupView.idealSize, language: language)
        let words = full.map(\.0).joined(separator: " ")
        let reason = language == "en" ? "to record calls" : "non può registrare le call"
        let recovery = language == "en" ? "Open System Settings" : "Apri Impostazioni di Sistema"
        let next = language == "en" ? "Next" : "Avanti"
        #expect(words.localizedCaseInsensitiveContains(reason), "\(words)")
        #expect(words.localizedCaseInsensitiveContains(recovery), "\(words)")
        let footer = try #require(small.first { $0.0 == next }, "\(small.map(\.0))")
        #expect(footer.1.minY >= 0)
        #expect(footer.1.maxY < 0.22)
    }
}

@MainActor
@Test(arguments: ["en", "it"], [DynamicTypeSize.large, .accessibility3])
func projectsExposeTheirAccountInsideANarrowOffscreenLayout(language: String, typeSize: DynamicTypeSize) throws {
    try L10n.$bundle.withValue(L10n.resources(for: language)) {
        let settings = MockData.settings()
        settings.projects = [ProjectSetting(name: "orbit-app", path: "~/Documents/projects/orbit-app",
                                            accountConfigDir: "~/.codex/helios", engine: .codex)]
        let model = SetupModel(state: SetupState(step: .projects))
        model.codexAccountChecks["~/.codex/helios"] = .ready
        let setup = SetupView(model: model, settings: settings, onAction: .ignore)
        let preferences = SettingsView(model: settings, onAction: .ignore)
        let size = CGSize(width: 400, height: 1100)
        let setupText = try renderedText(setup.environment(\.dynamicTypeSize, typeSize), size: size, language: language)
        let settingsText = try renderedText(preferences.environment(\.dynamicTypeSize, typeSize),
                                            size: size, language: language)
        for lines in [setupText, settingsText] {
            let folder = try #require(lines.first { $0.0.contains("projects/orbit-app") }, "\(lines.map(\.0))")
            let account = try #require(lines.first { $0.0.localizedCaseInsensitiveContains("helios") }, "\(lines.map(\.0))")
            #expect(account.1.midY < folder.1.midY)
            #expect(account.1.minX >= 0.04 && account.1.maxX <= 0.96)
        }
    }
}

@MainActor
@Test func theProjectRemovalButtonTargetsItsOwnRow() {
    let settings = MockData.settings()
    let first = ProjectSetting(name: "orbit-app", path: "/tmp/orbit-app", accountConfigDir: nil)
    let second = ProjectSetting(name: "orbit-app", path: "/tmp/helios", accountConfigDir: nil)
    settings.projects = [first, second]
    settings.selection = first.id
    RemoveProjectButton(model: settings, project: second).action()
    #expect(settings.projects.map(\.id) == [first.id])
}

@MainActor
@Test func theSharedUpdateControlIsVisibleInSetupAndSettingsWithAnUpdaterAttached() throws {
    try L10n.$bundle.withValue(L10n.resources(for: "en")) {
        let model = MockData.settings()
        model.hasUpdater = true
        model.automaticallyChecksForUpdates = false
        let setup = SetupModel(state: SetupState(step: .preferences))
        let login = LoginItemModel(service: OffscreenLoginService())
        let views = HStack(alignment: .top, spacing: 0) {
            SetupView(model: setup, settings: model, loginItem: login, onAction: .ignore)
                .frame(width: 720, height: 600)
            SettingsView(model: model, loginItem: login, onAction: .ignore)
                .frame(width: 600, height: 600, alignment: .top)
        }
        let text = try renderedText(views, size: CGSize(width: 1320, height: 600), language: "en")
        let controls = text.filter { $0.0.localizedCaseInsensitiveContains("Check for updates automatically") }
        let inSetup = controls.contains { $0.1.midX < 720.0 / 1320.0 }
        let inSettings = controls.contains { $0.1.midX > 720.0 / 1320.0 }
        #expect(inSetup, "\(text.map(\.0))")
        #expect(inSettings, "\(text.map(\.0))")
    }
}

@MainActor
private final class OffscreenLoginService: LoginItemService {
    var status: LoginItemStatus { .requiresApproval }
    func register() throws {}
    func unregister() throws {}
    func openApprovalSettings() {}
}

@MainActor
@Test func updateSwitchBindingUsesTheLiveUpdaterValueAndSendsChanges() {
    let model = MockData.settings()
    model.hasUpdater = true
    model.automaticallyChecksForUpdates = false
    var writes: [Bool] = []
    let view = AutomaticUpdateChecksToggle(settings: model, onAction: ActionSink { action in
        if case .setAutomaticUpdateChecks(let enabled) = action {
            writes.append(enabled)
            model.automaticallyChecksForUpdates = enabled
        }
    })
    #expect(!view.isOn.wrappedValue)
    view.isOn.wrappedValue = true
    #expect(writes == [true])
    #expect(view.isOn.wrappedValue)
    model.automaticallyChecksForUpdates = false
    #expect(!view.isOn.wrappedValue)
}
