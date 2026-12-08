import Foundation
import Testing
@testable import MeetRecorderCore

/// RMS every 100 ms on the video's clock, and `levels.json`.
struct LevelsTests {
    static func sine(seconds: Double, rate: Double = 48000, amplitude: Float = 1) -> [Float] {
        (0..<Int(seconds * rate)).map { amplitude * Float(sin(2 * Double.pi * 440 * Double($0) / rate)) }
    }

    @Test func `a full scale sine reads minus three dB in buckets placed by time and a gap stays empty`() {
        var track = LevelTrack()
        track.add(Self.sine(seconds: 0.3), at: 0, sampleRate: 48000)
        track.add(Self.sine(seconds: 0.2, amplitude: 0.1), at: 0.5, sampleRate: 48000)
        track.flush()
        #expect(track.values.count == 7)
        #expect(track.values[0...2].allSatisfy { abs(($0 ?? 0) + 3.0) < 0.2 })
        #expect(track.values[3] == nil && track.values[4] == nil)
        #expect(abs((track.values[5] ?? 0) + 23.0) < 0.2)
        #expect(abs(track.latest + 23.0) < 0.2)
    }

    @Test func `levels json has the contract keys and silence where nothing arrived`() throws {
        var call = LevelTrack()
        var mic = LevelTrack()
        call.add(Self.sine(seconds: 0.1), at: 0.2, sampleRate: 48000)
        mic.add([Float](repeating: 0, count: 4800), at: 0, sampleRate: 48000)
        call.flush()
        mic.flush()
        let data = try JSON.encoder().encode(LevelsFile(call: call, mic: mic))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        #expect(Set(json.keys) == ["version", "interval_s", "call_db", "mic_db"])
        #expect(json["interval_s"] as? Double == 0.1)
        #expect(json["call_db"] as? [Double] == [-120, -120, -3])
        #expect(json["mic_db"] as? [Double] == [-120])
    }
}
