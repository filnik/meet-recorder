import Testing
@testable import MeetRecorderUI

@MainActor
struct LoginItemTests {
    @Test func notFoundIsOffAndAllowsRegistration() {
        let service = LoginItemStub()
        service.status = LoginItemStatus(systemStatus: .notFound)
        #expect(service.status == LoginItemStatus(systemStatus: .notRegistered))
        let model = LoginItemModel(service: service)
        #expect(!model.isOn)

        model.setEnabled(true)
        #expect(model.isOn)
    }

    @Test func registrationAndUnregistrationFollowTheService() {
        let service = LoginItemStub()
        let model = LoginItemModel(service: service)
        #expect(!model.isOn)

        model.setEnabled(true)
        #expect(service.status == .enabled)
        #expect(model.isOn)

        model.setEnabled(false)
        #expect(service.status == .disabled)
        #expect(!model.isOn)
    }

    @Test func pendingApprovalCanOpenSettingsAndRefreshFromTheService() {
        let service = LoginItemStub()
        service.registeredStatus = .requiresApproval
        service.registrationFails = true
        let model = LoginItemModel(service: service)

        model.setEnabled(true)
        #expect(model.status == .requiresApproval)
        #expect(model.isOn)
        #expect(model.errorMessage == nil)
        model.openApprovalSettings()
        #expect(service.openedSettings)

        service.status = .enabled
        model.refresh()
        #expect(model.status == .enabled)
    }

    @Test func failedRegistrationLeavesTheSwitchOff() {
        let service = LoginItemStub()
        service.registeredStatus = .disabled
        service.registrationFails = true
        let model = LoginItemModel(service: service)

        model.setEnabled(true)
        #expect(!model.isOn)
        #expect(model.errorMessage != nil)
    }
}

@MainActor
private final class LoginItemStub: LoginItemService {
    private struct RegistrationError: Error {}

    var status: LoginItemStatus = .disabled
    var registeredStatus: LoginItemStatus = .enabled
    var registrationFails = false
    var openedSettings = false

    func register() throws {
        status = registeredStatus
        if registrationFails { throw RegistrationError() }
    }

    func unregister() throws { status = .disabled }
    func openApprovalSettings() { openedSettings = true }
}
