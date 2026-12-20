import Foundation
import Testing

struct LocalizationTests {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test(arguments: [
        "Sources/MeetRecorder", "Sources/MeetRecorderCore", "Sources/MeetRecorderIntegration",
        "ui/Sources/MeetRecorderUI", "notes/Sources/MeetRecorderNotes", "ui/Sources/render",
    ])
    func everyKeyHasEnglishAndItalianValues(target: String) throws {
        let resources = Self.repo.appendingPathComponent(target).appendingPathComponent("Resources")
        let english = resources.appendingPathComponent("en.lproj")
        let italian = resources.appendingPathComponent("it.lproj")
        let tables = try FileManager.default.contentsOfDirectory(atPath: english.path)
        #expect(tables.contains("Localizable.strings"))
        #expect(Set(tables) == Set(try FileManager.default.contentsOfDirectory(atPath: italian.path)))
        var templates: [String: Any] = [:]
        for table in tables {
            let en = try Self.table(english.appendingPathComponent(table))
            let it = try Self.table(italian.appendingPathComponent(table))
            templates.merge(en) { _, latest in latest }
            #expect(!en.isEmpty)
            #expect(Set(en.keys) == Set(it.keys))
            for key in Set(en.keys).intersection(it.keys) {
                try compare(try #require(en[key]), try #require(it[key]), "(target)/(table): (key)")
            }
        }
        try checkReferences(in: Self.repo.appendingPathComponent(target), templates: templates)
    }

    @Test func keyScreensKeepTheirOriginalItalianCopy() throws {
        let ui = try Self.table(Self.repo.appendingPathComponent(
            "ui/Sources/MeetRecorderUI/Resources/it.lproj/Localizable.strings"))
        #expect(ui["call_detected"] as? String == "Call rilevata")
        #expect(ui["record"] as? String == "Registra")
        #expect(ui["has_the_call_ended"] as? String == "La call sembra finita")
        #expect(ui["make_notes"] as? String == "Fai le note")
        #expect(ui["settings"] as? String == "Impostazioni…")
        #expect(ui["screen_system_audio_recording"] as? String == "Registrazione schermo e audio di sistema")

        let notes = try Self.table(Self.repo.appendingPathComponent(
            "notes/Sources/MeetRecorderNotes/Resources/it.lproj/Localizable.strings"))
        #expect(notes["your_questions"] as? String == "Le tue domande")
        #expect(notes["summary"] as? String == "In breve")
        #expect(notes["decisions"] as? String == "Decisioni")
    }

    private static func table(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func compare(_ english: Any, _ italian: Any, _ key: String) throws {
        if let en = english as? [String: Any], let it = italian as? [String: Any] {
            #expect(!en.isEmpty, "\(key)")
            #expect(Set(en.keys) == Set(it.keys), "\(key)")
            for child in Set(en.keys).intersection(it.keys) {
                try compare(try #require(en[child]), try #require(it[child]), "\(key).\(child)")
            }
        } else {
            let en = try #require(english as? String)
            let it = try #require(italian as? String)
            #expect(!en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(key)")
            #expect(!it.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(key)")
            #expect(try conversions(en) == conversions(it), "\(key)")
        }
    }

    private func conversions(_ value: String) throws -> [Int: [String]] {
        if value == "NSStringPluralRuleType" { return [:] }
        let pattern = try NSRegularExpression(
            pattern: #"%(?:([1-9][0-9]*)\$)?[-+# 0]*[0-9]*(?:\.[0-9]+)?(#@[A-Za-z0-9_]+@|hh[dioxuX]|ll[dioxuX]|[hljztL]?[dioxuXfFeEgGaAcCsSpn]|@|%)"#)
        let ns = value as NSString
        var position = 1
        var result: [Int: [String]] = [:]
        for match in pattern.matches(in: value, range: NSRange(location: 0, length: ns.length)) {
            let conversion = ns.substring(with: match.range(at: 2))
            if conversion == "%" { continue }
            let index = match.range(at: 1)
            let slot = index.location == NSNotFound ? position : Int(ns.substring(with: index)) ?? position
            result[slot, default: []].append(conversion)
            position += 1
        }
        return result.mapValues { $0.sorted() }
    }

    private func checkReferences(in target: URL, templates: [String: Any]) throws {
        let calls = try NSRegularExpression(pattern: #"\bL10n\.(text|format)\("#)
        let tokens = try NSRegularExpression(pattern: #""(?:\\.|[^"\\])*"|[(),\[\]{}]"#)
        let files = try #require(FileManager.default.enumerator(at: target, includingPropertiesForKeys: nil))
        while let file = files.nextObject() as? URL {
            guard file.pathExtension == "swift" else { continue }
            let source = try String(contentsOf: file, encoding: .utf8) as NSString
            let all = NSRange(location: 0, length: source.length)
            for call in calls.matches(in: source as String, range: all) {
                let start = NSMaxRange(call.range)
                var endOfKey: Int?
                var arguments = 0
                var depth = 1
                tokens.enumerateMatches(in: source as String, range: NSRange(location: start, length: source.length - start)) {
                    match, _, stop in
                    guard let match else { return }
                    switch source.substring(with: match.range) {
                    case "(", "[", "{": depth += 1
                    case ")", "]", "}":
                        depth -= 1
                        if depth == 0 {
                            endOfKey = endOfKey ?? match.range.location
                            stop.pointee = true
                        }
                    case "," where depth == 1:
                        endOfKey = endOfKey ?? match.range.location
                        arguments += 1
                    default: break
                    }
                }
                let end = try #require(endOfKey)
                let expression = source.substring(with: NSRange(location: start, length: end - start))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let quotedKeys = tokens.matches(in: expression, range: NSRange(expression.startIndex..., in: expression))
                    .compactMap { Range($0.range, in: expression).map { String(expression[$0]) } }
                    .filter { $0.hasPrefix("\"") }.map { String($0.dropFirst().dropLast()) }
                let keys: [String]
                switch (file.lastPathComponent, expression) {
                case ("Fmt.swift", "key"):
                    keys = ["until_elision", "until_date", "date_elision", "date_article"]
                case ("Notifications.swift", "key"):
                    keys = ["decision_count", "action_count", "proposal_count"]
                case ("SettingsView.swift", #""reasoning_" + effort"#):
                    keys = ["minimal", "low", "medium", "high", "xhigh"].map { "reasoning_" + $0 }
                case ("NotesWindowView.swift", "$0.1"):
                    keys = ["ticket_create", "ticket_update", "ticket_comment"]
                default:
                    keys = quotedKeys
                }
                #expect(!keys.isEmpty, "\(file.lastPathComponent): \(expression)")
                for key in keys {
                    let entry = try #require(templates[key], "\(file.lastPathComponent): \(key)")
                    let template = entry as? String ?? (entry as? [String: Any])?["NSStringLocalizedFormatKey"] as? String
                    let signature = try conversions(try #require(template))
                    #expect((signature.keys.max() ?? 0) == arguments, "\(file.lastPathComponent): \(key)")
                }
            }
        }
    }

}
