import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import MeetRecorderCore

/// The levels' view of an audio buffer in each layout SCK may hand over, and the disk-full errors.
struct RecorderAudioTests {
    func buffer(
        frames: Int, channels: Int, bits: UInt32, float: Bool, planar: Bool, bytes: Data
    ) throws -> (CMSampleBuffer, AudioStreamBasicDescription) {
        let bytesPerSample = bits / 8
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: (float ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger) | kAudioFormatFlagIsPacked
                | (planar ? kAudioFormatFlagIsNonInterleaved : 0),
            mBytesPerPacket: planar ? bytesPerSample : bytesPerSample * UInt32(channels), mFramesPerPacket: 1,
            mBytesPerFrame: planar ? bytesPerSample : bytesPerSample * UInt32(channels),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: bits, mReserved: 0)
        var format: CMAudioFormatDescription?
        #expect(CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &format) == noErr)
        var block: CMBlockBuffer?
        #expect(CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: bytes.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr)
        #expect(bytes.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes.count)
        } == noErr)
        var sample: CMSampleBuffer?
        #expect(CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: frames,
            presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample) == noErr)
        return (sample!, asbd)
    }

    func data<T>(_ values: [T]) -> Data { values.withUnsafeBytes { Data($0) } }

    func mono(_ values: [Float]?, matches expected: [Float]) {
        #expect(values?.count == expected.count)
        for (a, b) in zip(values ?? [], expected) { #expect(abs(a - b) < 0.0001) }
    }

    @Test func `float32 interleaved stereo is averaged per frame`() throws {
        let (b, asbd) = try buffer(frames: 2, channels: 2, bits: 32, float: true, planar: false, bytes: data([Float(0.5), 0.1, -0.5, 0.3]))
        mono(Recorder.monoSamples(b, asbd), matches: [0.3, -0.1])
    }

    @Test func `float32 planar stereo is averaged per frame`() throws {
        let (b, asbd) = try buffer(frames: 2, channels: 2, bits: 32, float: true, planar: true, bytes: data([Float(0.5), -0.5, 0.1, 0.3]))
        mono(Recorder.monoSamples(b, asbd), matches: [0.3, -0.1])
    }

    @Test func `float32 mono is passed through`() throws {
        let (b, asbd) = try buffer(frames: 3, channels: 1, bits: 32, float: true, planar: false, bytes: data([Float(0.25), -0.5, 1]))
        mono(Recorder.monoSamples(b, asbd), matches: [0.25, -0.5, 1])
    }

    @Test func `int16 interleaved and planar are scaled to one`() throws {
        let interleaved = try buffer(frames: 2, channels: 2, bits: 16, float: false, planar: false, bytes: data([Int16(16384), 0, -16384, -16384]))
        mono(Recorder.monoSamples(interleaved.0, interleaved.1), matches: [0.25, -0.5])
        let planar = try buffer(frames: 2, channels: 2, bits: 16, float: false, planar: true, bytes: data([Int16(16384), -16384, 0, -16384]))
        mono(Recorder.monoSamples(planar.0, planar.1), matches: [0.25, -0.5])
    }

    @Test func `int32 interleaved and planar are scaled to one`() throws {
        let half = Int32.max / 2 + 1
        let interleaved = try buffer(frames: 2, channels: 2, bits: 32, float: false, planar: false, bytes: data([half, half, -half, -half]))
        mono(Recorder.monoSamples(interleaved.0, interleaved.1), matches: [0.5, -0.5])
        let planar = try buffer(frames: 2, channels: 2, bits: 32, float: false, planar: true, bytes: data([half, -half, half, -half]))
        mono(Recorder.monoSamples(planar.0, planar.1), matches: [0.5, -0.5])
    }

    @Test func `an unsupported sample width gives no levels`() throws {
        let (b, asbd) = try buffer(frames: 2, channels: 1, bits: 64, float: true, planar: false, bytes: data([Double(0.5), 0.5]))
        #expect(Recorder.monoSamples(b, asbd) == nil)
    }

    @Test func `disk full is recognised in POSIX and AVFoundation and Cocoa errors and when nested`() {
        #expect(RecorderError.isDiskFull(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))))
        #expect(RecorderError.isDiskFull(NSError(domain: AVFoundationErrorDomain, code: AVError.Code.diskFull.rawValue)))
        #expect(RecorderError.isDiskFull(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)))
        let nested = NSError(
            domain: "Other", code: 1,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])
        #expect(RecorderError.isDiskFull(nested))
        #expect(!RecorderError.isDiskFull(NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))))
        #expect(RecorderError.from(nested) == .diskFull)
    }

    @Test func `frames are routed by stream identity and an unknown stream is dropped`() {
        let window = NSObject()
        let display = NSObject()
        let other = NSObject()
        #expect(Recorder.route(window, window: window, display: nil) == .window)
        #expect(Recorder.route(display, window: window, display: display) == .display)
        // The display stream before it is known, or after it was cleared, is never taken for the window.
        #expect(Recorder.route(display, window: window, display: nil) == .unknown)
        #expect(Recorder.route(other, window: window, display: display) == .unknown)
        #expect(Recorder.route(window, window: nil, display: nil) == .unknown)
    }

    @Test func `the stop waits for a display toggle that ends and gives up on one that hangs`() async {
        let quick = Task<Void, Never> {}
        #expect(await Recorder.wait(for: quick, atMost: 5))
        let stuck = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
        let began = Date()
        #expect(await !Recorder.wait(for: stuck, atMost: 0.2))
        #expect(Date().timeIntervalSince(began) < 5)
        stuck.cancel()
    }
}
