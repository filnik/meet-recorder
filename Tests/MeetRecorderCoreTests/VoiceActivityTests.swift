import Foundation
import Testing
@testable import MeetRecorderCore

/// Synthetic level series (100 ms frames) of a call in four 20-second acts: others alone, the user alone, both,
/// silence. The mic hears the user at -25 dBFS over a -65 room; with speakers it also hears the call 14 dB down.
struct VoiceActivityTests {
    enum Act { case others, me, both, silence }

    static let acts: [Act] = [.others, .me, .both, .silence]

    static func power(_ db: Double) -> Double { pow(10, db / 10) }
    static func db(_ power: Double) -> Double { 10 * log10(power) }

    /// `bleed`: the speakers' path into the mic in dB, nil with headphones.
    static func series(bleed: Double?) -> (call: [Double?], mic: [Double?]) {
        var call: [Double?] = []
        var mic: [Double?] = []
        var generator = LCG(seed: 7)
        for act in acts {
            for _ in 0..<200 {
                // Speech is not flat: a few dB of wobble frame to frame.
                let wobble = Double.random(in: -3...3, using: &generator)
                let others = act == .others || act == .both
                let me = act == .me || act == .both
                let callDB = others ? -25 + wobble : -90.0
                var micPower = power(-65)
                if me { micPower += power(-25 + wobble) }
                if let bleed, others { micPower += power(callDB + bleed) }
                call.append(callDB.rounded(1))
                mic.append(db(micPower).rounded(1))
            }
        }
        return (call, mic)
    }

    /// The label that covers most of each act.
    static func labels(_ activity: VoiceActivity) -> [VoiceActivity.Who?] {
        acts.indices.map { index in
            let range = (index * 200 + 10)..<(index * 200 + 190)
            var counts: [VoiceActivity.Who: Int] = [:]
            for i in range {
                let who: VoiceActivity.Who? = activity.me[i] && activity.others[i] ? .both : activity.me[i] ? .me : activity.others[i] ? .others : nil
                if let who { counts[who, default: 0] += 1 }
            }
            guard let best = counts.max(by: { $0.value < $1.value }), best.value > 150 else { return nil }
            return best.key
        }
    }

    @Test func `with headphones the bleed is near zero and the acts are told apart`() {
        let (call, mic) = Self.series(bleed: nil)
        let activity = VoiceActivity.analyze(call: call, mic: mic)
        #expect(activity.reliable)
        #expect((activity.bleedGainDB ?? 0) < -30)
        #expect(Self.labels(activity) == [.others, .me, .both, nil])
    }

    @Test func `with speakers the bleed is estimated and the call coming back is not the user`() {
        let (call, mic) = Self.series(bleed: -14)
        let activity = VoiceActivity.analyze(call: call, mic: mic)
        #expect(activity.reliable)
        #expect(abs((activity.bleedGainDB ?? 0) + 14) < 3)
        #expect(Self.labels(activity) == [.others, .me, .both, nil])
    }

    @Test func `without enough call to measure the bleed the mic must beat the call itself`() {
        var (call, mic) = Self.series(bleed: -3)
        call = call.enumerated().map { $0.offset < 200 && $0.offset >= 20 ? -90 : $0.element }
        mic = mic.enumerated().map { $0.offset < 200 && $0.offset >= 20 ? -65 : $0.element }
        let short = VoiceActivity.analyze(call: Array(call.prefix(400)), mic: Array(mic.prefix(400)))
        #expect(!short.reliable)
        #expect(short.bleedGainDB == nil)
        #expect(!short.me[10])
    }

    @Test func `segments are merged runs with their speaker and the file has the contract shape`() throws {
        let (call, mic) = Self.series(bleed: -14)
        let activity = VoiceActivity.analyze(call: call, mic: mic)
        #expect(activity.segments.first?.who == .others)
        #expect(activity.segments.first?.startS == 0)
        #expect(activity.segments.allSatisfy { $0.endS > $0.startS })
        let data = try JSON.encoder().encode(VoiceActivityFile(activity))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        #expect(Set(json.keys) == ["version", "bleed_gain_db", "segments"])
        let segment = (json["segments"] as? [[String: Any]])?.first ?? [:]
        #expect(Set(segment.keys) == ["start_s", "end_s", "who"])
        let unknown = try JSON.encoder().encode(VoiceActivityFile(VoiceActivity.analyze(call: [], mic: [])))
        #expect(String(decoding: unknown, as: UTF8.self).contains("\"bleed_gain_db\" : null"))
    }

    @Test func `short gaps inside speech are filled and short blips are dropped`() {
        var tuning = VoiceActivity.Tuning()
        tuning.fillGap = 2
        tuning.minimumRun = 3
        let flags = [true, true, false, false, true, true, false, false, false, true, false, false, false, false]
        #expect(VoiceActivity.smooth(flags, tuning) == [true, true, true, true, true, true, false, false, false, false, false, false, false, false])
    }
}
