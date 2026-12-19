import Foundation

enum L10n {
    static func resources(for language: String) -> Bundle {
        guard let url = Bundle.module.url(forResource: language, withExtension: "lproj"),
              let resources = Bundle(url: url) else {
            preconditionFailure("Missing localization: \(language)")
        }
        return resources
    }

    @TaskLocal static var bundle = Bundle.module

    static var language: String {
        if bundle.bundleURL.pathExtension == "lproj" {
            return bundle.bundleURL.deletingPathExtension().lastPathComponent
        }
        return bundle.preferredLocalizations.first ?? "en"
    }

    static var locale: Locale {
        language == "it" ? Locale(identifier: "it_IT") : Locale(identifier: language)
    }

    static func text(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }
}
