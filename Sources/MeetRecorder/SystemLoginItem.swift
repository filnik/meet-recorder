import MeetRecorderUI
import ServiceManagement

@MainActor
struct SystemLoginItem: LoginItemService {
    var status: LoginItemStatus { LoginItemStatus(systemStatus: SMAppService.mainApp.status) }

    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openApprovalSettings() { SMAppService.openSystemSettingsLoginItems() }
}
