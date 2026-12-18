import Observation
import ServiceManagement

public enum LoginItemStatus: Equatable {
    case disabled
    case enabled
    case requiresApproval

    public init(systemStatus: SMAppService.Status) {
        switch systemStatus {
        case .notRegistered, .notFound: self = .disabled
        case .enabled: self = .enabled
        case .requiresApproval: self = .requiresApproval
        @unknown default: self = .disabled
        }
    }
}

@MainActor
public protocol LoginItemService {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    func openApprovalSettings()
}

@MainActor @Observable
public final class LoginItemModel {
    private let service: any LoginItemService
    public private(set) var status: LoginItemStatus
    public private(set) var errorMessage: String?

    public init(service: any LoginItemService) {
        self.service = service
        status = service.status
    }

    public var isOn: Bool { status == .enabled || status == .requiresApproval }

    public func refresh() {
        let current = service.status
        if status != current { errorMessage = nil }
        status = current
    }

    public func setEnabled(_ enabled: Bool) {
        refresh()
        guard enabled != isOn else { return }
        errorMessage = nil
        do {
            if enabled { try service.register() } else { try service.unregister() }
            refresh()
        } catch {
            refresh()
            // macOS may report an error while putting the item in the approval state.
            if enabled != isOn {
                errorMessage = enabled ? "Impossibile attivare l’avvio automatico." : "Impossibile disattivare l’avvio automatico."
            }
        }
    }

    public func openApprovalSettings() { service.openApprovalSettings() }
}
