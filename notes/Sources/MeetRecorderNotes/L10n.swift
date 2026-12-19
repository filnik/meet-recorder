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
        if language == "it" { return Locale(identifier: "it_IT") }
        if bundle.bundleURL.pathExtension != "lproj", Locale.current.language.languageCode?.identifier == language {
            return .current
        }
        return Locale(identifier: language)
    }

    static func text(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }
}

/// Use an explicit localization while rendering screenshots outside the app.
@_spi(Rendering)
public func withNotesRenderLanguage<Result>(
    _ language: String, perform: () throws -> Result
) rethrows -> Result {
    try L10n.$bundle.withValue(L10n.resources(for: language), operation: perform)
}
