import Foundation
import Testing
@testable import MeetRecorderUI

private var rome: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
    return calendar
}

private func date(_ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 45, _ second: Int = 0) -> Date {
    rome.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second))!
}

struct TimeFormattingTests {
    @Test(arguments: [(0, "0:00"), (42, "0:42"), (768, "12:48"), (3599.9, "59:59"), (3600, "1:00:00"), (10693, "2:58:13")] as [(Double, String)])
    func elapsedUsesHoursOnlyFromTheFirstHour(seconds: Double, expected: String) {
        #expect(Fmt.elapsed(seconds) == expected)
    }

    @Test(arguments: [(42, "0:42"), (2760, "46 min"), (10693, "2:58:13")] as [(Double, String)])
    func durationIsMinutesBetweenOneMinuteAndOneHour(seconds: Double, expected: String) {
        #expect(Fmt.duration(seconds) == expected)
    }

    @Test func callSpanSaysTodayWithTimesAndLength() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            let text = Fmt.callSpan(start: date(12, 7), end: date(12, 7, 10, 31), now: date(12, 7, 11, 0), calendar: rome)
            #expect(text == "Oggi 09:45–10:31 · 46 min")
        }
    }

    @Test func dayIsTodayYesterdayOrWeekdayAndDate() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            let now = date(12, 7, 12, 0)
            #expect(Fmt.day(date(12, 7), now: now, calendar: rome) == "Oggi")
            #expect(Fmt.day(date(12, 6), now: now, calendar: rome) == "Ieri")
            #expect(Fmt.day(date(12, 3), now: now, calendar: rome) == "gio 3 dic")
        }
    }

    @Test func interruptedTimeElidesBeforeOne() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(Fmt.interrupted(at: date(12, 7, 10, 12), calendar: rome) == "Registrazione interrotta alle 10:12 — il file è leggibile fino a lì")
            #expect(Fmt.atTime(date(12, 7, 1, 5), calendar: rome) == "all'1:05")
            #expect(Fmt.atTime(date(12, 7, 8, 5), calendar: rome) == "alle 8:05")
        }
    }
}

struct SizeFormattingTests {
    @Test(arguments: [
        (Int64(0), "0 MB"), (3_000_000, "3 MB"), (148_000_000, "148 MB"), (999_400_000, "999 MB"),
        (999_600_000, "1,0 GB"), (1_400_000_000, "1,4 GB"), (12_300_000_000, "12 GB"), (1_234_000_000_000, "1.234 GB"),
    ] as [(Int64, String)])
    func bytesUseItalianDecimalsAndGigabytesFromOne(bytes: Int64, expected: String) {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(Fmt.bytes(bytes) == expected)
        }
    }

    @Test func framesGroupThousandsWithADot() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(Fmt.frames(87) == "87 frame")
            #expect(Fmt.frames(1024) == "1.024 frame")
            #expect(Fmt.frames(1_234_567) == "1.234.567 frame")
        }
    }

    @Test func countersOfRecordingAndRecap() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(Fmt.recordingCounters(frames: 23, bytes: 148_000_000) == "23 frame · 148 MB")
            #expect(Fmt.recapSizes(video: 380_000_000, audio: 42_000_000, frames: 87) == "Video 380 MB · Audio 42 MB · 87 frame")
            #expect(Fmt.recapSizes(video: 1_400_000_000, audio: 163_000_000, frames: 1024) == "Video 1,4 GB · Audio 163 MB · 1.024 frame")
        }
    }

    @Test(arguments: [(0, "Sposto il video… 0%"), (0.634, "Sposto il video… 63%"), (1.2, "Sposto il video… 100%")] as [(Double, String)])
    func movingProgressIsAClampedPercentage(progress: Double, expected: String) {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(Fmt.moving(progress) == expected)
        }
    }
}

struct QuarantineTextTests {
    @Test(arguments: [(1, "all'1 gen"), (8, "all'8 gen"), (11, "all'11 gen"), (18, "al 18 gen"), (2, "al 2 gen")] as [(Int, String)])
    func articleElidesBeforeUnoOttoUndici(day: Int, expected: String) {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            let date = rome.date(from: DateComponents(year: 2027, month: 1, day: day, hour: 9))!
            #expect(Fmt.untilDay(date, calendar: rome) == expected)
        }
    }

    @Test func notSavedNamesTheDeleteDay() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(Fmt.notSaved(until: date(12, 20), calendar: rome) == "Non salvato: si cancella il 20 dic")
            #expect(Fmt.notSaved(until: date(12, 8), calendar: rome) == "Non salvato: si cancella l'8 dic")
            #expect(Fmt.notSaved(until: date(12, 11), calendar: rome) == "Non salvato: si cancella l'11 dic")
        }
    }

    @Test func quarantineAfterAFailedMove() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            #expect(Fmt.quarantineAfterError(until: date(12, 8), calendar: rome) == "Il video resta in quarantena fino all'8 dic.")
        }
    }

    @Test func deletionCountsCalendarDays() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            let now = date(12, 7, 23, 50)
            #expect(Fmt.deletion(date(12, 10, 0, 10), now: now, calendar: rome) == "si cancella tra 3 giorni")
            #expect(Fmt.deletion(date(12, 8, 0, 5), now: now, calendar: rome) == "si cancella domani")
            #expect(Fmt.deletion(date(12, 7, 23, 59), now: now, calendar: rome) == "si cancella oggi")
            #expect(Fmt.deletion(date(12, 6), now: now, calendar: rome) == "si cancella oggi")
            #expect(Fmt.recentLine(start: date(12, 3), deleteAfter: date(12, 10), now: now, calendar: rome) == "gio 3 dic · si cancella tra 3 giorni")
        }
    }

    @Test func moveFailureNamesTheMissingFolder() {
        L10n.$bundle.withValue(L10n.resources(for: "it")) {
            let gone = MoveFailure.folderGone(URL(fileURLWithPath: "/demo-home/x/Documents/Call"))
            #expect(Fmt.moveFailure(gone, home: "/demo-home/x") == "Non sono riuscito a spostare il video: la cartella ~/Documents/Call non esiste più.")
            #expect(Fmt.moveFailure(.diskFull) == "Non sono riuscito a spostare il video: il disco è pieno.")
            #expect(
                Fmt.restoreFailure(.other("permesso negato"))
                    == "Non sono riuscito a rimettere il video nella cartella della call: permesso negato.")
        }
    }
}

struct NameTests {
    @Test func videoFileNameStartsWithStartTime() {
        let name = Fmt.videoFileName(start: date(12, 7), header: CallHeader(title: "Orbit Daily", code: "abc-defg-hij"), calendar: rome)
        #expect(name == "2026-12-07 0945 Orbit Daily.mp4")
    }

    @Test func slashAndColonBecomeDashes() {
        let header = CallHeader(title: "Weekly Sync (Fern Lantern / Seed library) 10:00", code: nil)
        #expect(Fmt.callName(start: date(12, 7, 7, 2), header: header, calendar: rome) == "2026-12-07 0702 Weekly Sync (Fern Lantern - Seed library) 10-00")
    }

    @Test func missingTitleFallsBackToTheCode() {
        let blank = CallHeader(title: "  ", code: "abc-defg-hij")
        #expect(Fmt.callName(start: date(12, 7, 11, 2), header: blank, calendar: rome) == "2026-12-07 1102 abc-defg-hij")
    }

    @Test(arguments: [
        (String?.none, "claude"), ("", "claude"), ("~/.claude", "claude"), ("~/.claude-work", "claude-work"),
        ("/demo-home/x/.claude-work/", "claude-work"),
    ] as [(String?, String)])
    func accountLabelComesFromTheConfigDir(dir: String?, expected: String) {
        #expect(Fmt.accountLabel(configDir: dir) == expected)
    }

    @Test func tildeOnlyForPathsInsideHome() {
        #expect(Fmt.tildePath("/demo-home/x/Documents/Call", home: "/demo-home/x") == "~/Documents/Call")
        #expect(Fmt.tildePath("/demo-home/xy/Call", home: "/demo-home/x") == "/demo-home/xy/Call")
        #expect(Fmt.tildePath("/Volumes/Archive", home: "/demo-home/x") == "/Volumes/Archive")
    }

    @Test func questionsAreTheNonEmptyLines() {
        #expect(Fmt.questions(from: " Abbiamo fissato la data?\n\n  Chi fa la demo? \n") == ["Abbiamo fissato la data?", "Chi fa la demo?"])
        #expect(Fmt.questions(from: "   ").isEmpty)
    }

    @Test(arguments: [(-120, 0), (-60, 0), (-30, 0.5), (0, 1), (6, 1), (-Double.infinity, 0)] as [(Double, Double)])
    func meterMapsSixtyDecibelsToTheBar(dB: Double, expected: Double) {
        #expect(Fmt.meterFraction(dB: dB) == expected)
    }
}
