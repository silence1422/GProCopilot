import Foundation
import ServiceManagement

/// 基于 macOS 13+ `SMAppService.mainApp` 的登录自启动管理。
enum LoginItemService {
    enum RegistrationOutcome: Equatable {
        case enabled
        case requiresApproval
        case disabled
        case failed(String)
    }

    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    static var isEnabled: Bool {
        status == .enabled
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> RegistrationOutcome {
        do {
            if enabled {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                    return .requiresApproval
                }
                return .enabled
            } else {
                try SMAppService.mainApp.unregister()
                return .disabled
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
