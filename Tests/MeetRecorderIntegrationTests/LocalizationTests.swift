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
        for table in tables {
            let en = try Self.table(english.appendingPathComponent(table))
            let it = try Self.table(italian.appendingPathComponent(table))
            #expect(!en.isEmpty)
            #expect(Set(en.keys) == Set(it.keys))
            for key in Set(en.keys).intersection(it.keys) {
                try compare(try #require(en[key]), try #require(it[key]), "(target)/(table): (key)")
            }
        }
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
        }
    }
}
