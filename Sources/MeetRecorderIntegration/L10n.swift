import Foundation

enum L10n {
    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        let template = Bundle.module.localizedString(forKey: key, value: nil, table: nil)
        return String(format: template, arguments: arguments)
    }
}
