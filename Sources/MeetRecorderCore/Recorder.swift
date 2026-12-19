@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import os
@preconcurrency import ScreenCaptureKit
import VideoToolbox

/// Why a recording stopped on its own. Never silent: the controller shows it and writes `interrupted_at_s`.
public enum RecorderError: Error, Equatable, Sendable, CustomStringConvertible {
    case permissionDenied(String)
    case streamStopped(String)
    case diskFull
    case writerFailed(String)

    public var isStreamStopped: Bool {
        if case .streamStopped = self { return true }
        return false
    }

    /// Whether a new recording may get past it.
    public var retry: Bool {
        switch self {
        case .streamStopped, .writerFailed: true
        case .permissionDenied, .diskFull: false
        }
    }

    public var description: String {
        switch self {
        case .permissionDenied(let detail): "permesso negato (\(detail))"
        case .streamStopped(let detail): "cattura interrotta (\(detail))"
        case .diskFull: "disco pieno"
        case .writerFailed(let detail): "scrittura del video fallita (\(detail))"
        }
    }

    /// User-facing text. The diagnostic description is also written to files.
    var displayDescription: String {
        switch self {
        case .permissionDenied(let detail): L10n.format("permission_denied", detail)
        case .streamStopped(let detail): L10n.format("capture_stopped", detail)
        case .diskFull: L10n.text("disk_full")
        case .writerFailed(let detail): L10n.format("writer_failed", detail)
        }
    }

    static func from(_ error: Error) -> RecorderError {
        let e = error as NSError
        let detail = "\(e.domain) \(e.code): \(e.localizedDescription)"
        if e.domain == SCStreamErrorDomain, e.code == SCStreamError.Code.userDeclined.rawValue { return .permissionDenied(detail) }
        if Self.isDiskFull(e) { return .diskFull }
        if e.domain == SCStreamErrorDomain { return .streamStopped(detail) }
        return .writerFailed(detail)
    }

    static func isDiskFull(_ error: NSError) -> Bool {
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) { return true }
        if error.domain == AVFoundationErrorDomain, error.code == AVError.Code.diskFull.rawValue { return true }
        if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { return isDiskFull(underlying) }
        return false
    }
}

public struct LiveLevels: Sendable, Equatable {
    /// dBFS of the last 100 ms: "Tu" is the mic, "Chiamata" the call.
    public var mic: Double
    public var call: Double

    public init(mic: Double, call: Double) {
        self.mic = mic
        self.call = call
    }

    public static let silent = LiveLevels(mic: LevelTrack.silence, call: LevelTrack.silence)
}

public struct RecordingResult: Sendable {
    public var durationS: Double
    public var videoStart: Date?
    public var bytes: Int
    public var size: (width: Int, height: Int)
    public var hasAudio: Bool
    public var failure: RecorderError?
    public var levels: LevelsFile
}

/// The Meet window into `call.mp4`: HEVC (hardware), two AAC mono tracks (call, then mic), fragmented every 10 s so
/// the file stays readable if the app dies. Also measures the levels and feeds the keyframe detector.
public final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private struct Track {
        let name: String
        let input: AVAssetWriterInput
        var level = LevelTrack()
        var samples = 0
        var buffers = 0
        var dropped = 0
        var format = ""
    }

    public let folder: CallFolder
    /// Called once, on the capture queue, when the recording fails.
    public var onFailure: (@Sendable (RecorderError) -> Void)?

    private let window: SCWindow
    private let log: EventLog
    private let keyframes: KeyframeWriter
    private let queue = DispatchQueue(label: "dev.neednerd.meetrecorder.capture", qos: .userInitiated)

    // Everything below is touched only on `queue`.
    private var stream: SCStream?
    private var displayStream: SCStream?
    private var displayWanted = false
    private var displayClosed = false
    private var displayChain: Task<Void, Never>?
    private var writer: AVAssetWriter!
    private var videoInput: AVAssetWriterInput!
    private var tracks: [Track] = []
    private var size = (width: 0, height: 0)
    private var hardwareOnly = true
    private var sessionStart: CMTime?
    private var videoStart: Date?
    private var lastPTS = CMTime.zero
    private var lastVideoSeconds: Double?
    private var lastFrameWall: Date?
    private var framesWritten = 0
    private var framesDropped = 0
    private var statusCounts: [String: Int] = [:]
    private var gaps: [[NSNumber]] = []
    private var contentRect = ""
    private var failure: RecorderError?
    private var finished = false
    private var timers: [DispatchSourceTimer] = []
    private var meetVisible = true
    private var windowDetector = KeyframeDetector()
    private var displayDetector = KeyframeDetector()
    private var latestWindow: (buffer: CVPixelBuffer, fresh: Bool)?
    private var latestDisplay: (buffer: CVPixelBuffer, fresh: Bool)?
    private var windowLuma: LumaFrame?
    private var displayLuma: LumaFrame?
    private var cpuStart = 0.0
    private var cpuLast = 0.0
    private var wallStart = Date()
    private var wallLast = Date()
    private var live = LiveLevels.silent

    public init(window: SCWindow, folder: CallFolder, log: EventLog) {
        self.window = window
        self.folder = folder
        self.log = log
        keyframes = KeyframeWriter(folder: folder, log: log)
    }

    public var liveLevels: LiveLevels { queue.sync { live } }
    public var videoStartDate: Date? { queue.sync { videoStart } }
    public var currentFailure: RecorderError? { queue.sync { failure } }

    public func setMeetVisible(_ visible: Bool) {
        queue.async { self.meetVisible = visible }
    }

    // MARK: Start

    public func start() async throws {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = Double(filter.pointPixelScale)
        let width = filter.contentRect.width * scale
        let height = filter.contentRect.height * scale
        let factor = min(1, Double(Settings.videoLongSide) / max(width, height, 1))
        let outSize = (max(2, Int((width * factor).rounded()) / 2 * 2), max(2, Int((height * factor).rounded()) / 2 * 2))

        let config = SCStreamConfiguration()
        config.width = outSize.0
        config.height = outSize.1
        config.scalesToFit = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: Settings.framesPerSecond)
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = true
        config.ignoreShadowsSingleWindow = true
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = Settings.audioSampleRate
        config.channelCount = 1
        config.captureMicrophone = true

        let writer = try AVAssetWriter(outputURL: folder.video, fileType: .mp4)
        writer.movieFragmentInterval = CMTime(seconds: Settings.fragmentSeconds, preferredTimescale: 600)
        var video: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: outSize.0,
            AVVideoHeightKey: outSize.1,
            AVVideoEncoderSpecificationKey: [
                kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: true
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Settings.videoBitsPerSecond,
                AVVideoExpectedSourceFrameRateKey: Settings.framesPerSecond,
                AVVideoMaxKeyFrameIntervalDurationKey: Settings.videoKeyFrameSeconds,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]
        var hardwareOnly = true
        if !writer.canApply(outputSettings: video, forMediaType: .video) {
            video[AVVideoEncoderSpecificationKey] = nil
            hardwareOnly = false
            log.emit("warning", ["what": "the writer refused the hardware-only HEVC encoder; using the default one"])
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: video)
        videoInput.expectsMediaDataInRealTime = true
        writer.add(videoInput)

        let aac: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Settings.audioSampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: Settings.audioBitsPerSecond,
        ]
        var tracks: [Track] = []
        for name in ["call", "mic"] {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aac)
            input.expectsMediaDataInRealTime = true
            let title = AVMutableMetadataItem()
            title.identifier = .quickTimeUserDataTrackName
            title.value = name as NSString
            input.metadata = [title]
            writer.add(input)
            tracks.append(Track(name: name, input: input))
        }
        guard writer.startWriting() else {
            throw writer.error.map(RecorderError.from) ?? RecorderError.writerFailed("startWriting failed")
        }
        queue.sync {
            self.writer = writer
            self.videoInput = videoInput
            self.tracks = tracks
            self.size = outSize
            self.hardwareOnly = hardwareOnly
            cpuStart = cpuSeconds()
            cpuLast = cpuStart
            wallStart = Date()
            wallLast = wallStart
        }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        // Known before the first frame can arrive, so frames are routed by identity from the start.
        queue.sync { self.stream = stream }
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
            try await stream.startCapture()
        } catch {
            queue.sync { self.stream = nil }
            writer.cancelWriting()
            throw RecorderError.from(error)
        }
        queue.sync {
            timers = [
                timer(every: Settings.statsSeconds) { $0.stats() },
                timer(every: Settings.keyframeSampleSeconds) { $0.sampleKeyframes() },
            ]
        }
        log.emit("rec_start", [
            "folder": folder.url.path, "window": Int(window.windowID), "title": window.title ?? "",
            "output": [outSize.0, outSize.1], "hardware_encoder_required": hardwareOnly,
        ])
    }

    private func timer(every seconds: Double, _ action: @escaping @Sendable (Recorder) -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + seconds, repeating: seconds)
        timer.setEventHandler { [weak self] in if let self { action(self) } }
        timer.resume()
        return timer
    }

    // MARK: "Registra anche lo schermo che presento"

    /// A second stream on the main display, only for keyframes (`source: display`); nothing goes into the video.
    /// Toggles run one after the other, each against the latest wish.
    public func setDisplayCapture(_ on: Bool) async {
        let task: Task<Void, Never> = queue.sync {
            displayWanted = on
            let previous = displayChain
            let task = Task {
                await previous?.value
                await applyDisplayCapture()
            }
            displayChain = task
            return task
        }
        await task.value
    }

    private func applyDisplayCapture() async {
        let (wanted, current): (Bool, SCStream?) = queue.sync { (displayWanted && !displayClosed, displayStream) }
        if !wanted {
            guard let current else { return }
            await closeDisplay(current)
            return
        }
        guard current == nil else { return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
                log.emit("display_capture_error", ["desc": "no display"])
                return
            }
            // The app's own windows (the pill) stay out: SCK ignores `sharingType = .none` for its own process.
            let own = content.applications.filter { $0.processID == getpid() }
            let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            let scale = Double(filter.pointPixelScale)
            let width = filter.contentRect.width * scale
            let height = filter.contentRect.height * scale
            let factor = min(1, Double(Settings.keyframeLongSide) / max(width, height, 1))
            let config = SCStreamConfiguration()
            config.width = max(2, Int((width * factor).rounded()) / 2 * 2)
            config.height = max(2, Int((height * factor).rounded()) / 2 * 2)
            config.minimumFrameInterval = CMTime(value: 1, timescale: Settings.displayStreamFramesPerSecond)
            config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            config.colorSpaceName = CGColorSpace.sRGB
            config.showsCursor = false
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            // Known before the first frame can arrive: its frames never reach the video.
            queue.sync { displayStream = stream }
            do { try await stream.startCapture() } catch {
                queue.sync { if displayStream === stream { displayStream = nil } }
                throw error
            }
            let keep: Bool = queue.sync { displayWanted && !displayClosed && !finished && displayStream === stream }
            guard keep else {
                await closeDisplay(stream)
                return
            }
            log.emit("display_capture", ["on": true, "display": Int(display.displayID), "output": [config.width, config.height]])
        } catch {
            log.emit("display_capture_error", error.logInfo)
        }
    }

    private func closeDisplay(_ stream: SCStream) async {
        queue.sync {
            if displayStream === stream {
                displayStream = nil
                latestDisplay = nil
            }
        }
        try? await stream.stopCapture()
        log.emit("display_capture", ["on": false])
    }

    /// Where a stream's frames go: by identity, and a stream that is neither is dropped.
    enum StreamRoute: Equatable {
        case window, display, unknown
    }

    static func route(_ stream: AnyObject, window: AnyObject?, display: AnyObject?) -> StreamRoute {
        if let window, stream === window { return .window }
        if let display, stream === display { return .display }
        return .unknown
    }

    // MARK: SCStreamOutput

    public func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !finished, failure == nil, buffer.isValid else { return }
        switch type {
        case .screen:
            switch Self.route(stream, window: self.stream, display: displayStream) {
            case .window: video(buffer)
            case .display: display(buffer)
            case .unknown: break
            }
        case .audio: audio(buffer, 0)
        case .microphone: audio(buffer, 1)
        @unknown default: break
        }
    }

    private static func frameStatus(_ buffer: CMSampleBuffer) -> (SCFrameStatus, [SCStreamFrameInfo: Any])? {
        guard let list = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
            let info = list.first, let raw = info[.status] as? Int, let status = SCFrameStatus(rawValue: raw)
        else { return nil }
        return (status, info)
    }

    private func video(_ buffer: CMSampleBuffer) {
        guard let (status, info) = Self.frameStatus(buffer) else { return }
        statusCounts[Self.name(status), default: 0] += 1
        guard status == .complete || status == .started, let image = buffer.imageBuffer else { return }

        let pts = buffer.presentationTimeStamp
        beginSession(at: pts, status: Self.name(status))
        guard pts >= sessionStart! else { return }
        let seconds = (pts - sessionStart!).seconds
        if let dictionary = info[.contentRect], let rect = CGRect(dictionaryRepresentation: dictionary as! CFDictionary) {
            let text = "\(Int(rect.origin.x)),\(Int(rect.origin.y)),\(Int(rect.width)),\(Int(rect.height))"
            if text != contentRect {
                contentRect = text
                log.emit("content_rect", [
                    "rect": text, "t_s": JSON.number(seconds), "content_scale": JSON.number((info[.contentScale] as? Double) ?? 0),
                    "scale_factor": JSON.number((info[.scaleFactor] as? Double) ?? 0),
                ])
            }
        }
        latestWindow = (image, true)

        guard videoInput.isReadyForMoreMediaData else {
            framesDropped += 1
            return
        }
        guard videoInput.append(buffer) else {
            fail(writer.error.map(RecorderError.from) ?? .writerFailed("video append"))
            return
        }
        framesWritten += 1
        if let last = lastVideoSeconds, seconds - last > 1, gaps.count < 500 {
            gaps.append([JSON.number(last, 1), JSON.number(seconds - last, 1)])
        }
        lastVideoSeconds = seconds
        lastFrameWall = Date()
        lastPTS = max(lastPTS, pts)
    }

    /// The first sample of any kind starts the session, so a minimized window still gets its audio.
    private func beginSession(at pts: CMTime, status: String) {
        guard sessionStart == nil else { return }
        writer.startSession(atSourceTime: pts)
        sessionStart = pts
        videoStart = Date()
        log.emit("video_start", ["folder": folder.url.lastPathComponent, "status": status])
    }

    private func display(_ buffer: CMSampleBuffer) {
        guard let (status, _) = Self.frameStatus(buffer), status == .complete, let image = buffer.imageBuffer else { return }
        latestDisplay = (image, true)
    }

    private func audio(_ buffer: CMSampleBuffer, _ index: Int) {
        guard let asbd = buffer.formatDescription?.audioStreamBasicDescription else { return }
        let pts = buffer.presentationTimeStamp
        let frames = buffer.numSamples
        guard frames > 0 else { return }
        beginSession(at: pts, status: "audio")
        guard let start = sessionStart, pts >= start else { return }
        let seconds = (pts - start).seconds

        let format = Self.describe(asbd)
        if format != tracks[index].format {
            tracks[index].format = format
            log.emit("audio_format", ["track": tracks[index].name, "format": format, "t_s": JSON.number(seconds)])
        }
        if let mono = Self.monoSamples(buffer, asbd) {
            tracks[index].level.add(mono, at: seconds, sampleRate: asbd.mSampleRate)
            if index == 0 { live.call = tracks[0].level.latest } else { live.mic = tracks[1].level.latest }
        }
        let input = tracks[index].input
        guard input.isReadyForMoreMediaData else {
            tracks[index].dropped += 1
            return
        }
        guard input.append(buffer) else {
            fail(writer.error.map(RecorderError.from) ?? .writerFailed("\(tracks[index].name) append"))
            return
        }
        tracks[index].buffers += 1
        tracks[index].samples += frames
        let duration = buffer.duration.isValid ? buffer.duration : CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(asbd.mSampleRate))
        lastPTS = max(lastPTS, pts + duration)
    }

    static func describe(_ asbd: AudioStreamBasicDescription) -> String {
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let planar = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        return "\(Int(asbd.mSampleRate)) Hz, \(asbd.mChannelsPerFrame) ch, \(asbd.mBitsPerChannel)-bit \(isFloat ? "float" : "int")\(planar ? " planar" : "")"
    }

    /// The buffer's samples averaged across channels, for the levels.
    static func monoSamples(_ buffer: CMSampleBuffer, _ asbd: AudioStreamBasicDescription) -> [Float]? {
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let bits = asbd.mBitsPerChannel
        let planar = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let channels = max(1, Int(asbd.mChannelsPerFrame))
        let perBuffer = planar ? 1 : channels
        let frames = buffer.numSamples
        var mono = [Float](repeating: 0, count: frames)
        var used = 0
        let ok: Bool? = try? buffer.withAudioBufferList { list, _ in
            for audioBuffer in list {
                guard let data = audioBuffer.mData else { continue }
                for channel in 0..<perBuffer {
                    for frame in 0..<frames {
                        let i = frame * perBuffer + channel
                        let value: Float
                        if isFloat && bits == 32 {
                            value = data.assumingMemoryBound(to: Float32.self)[i]
                        } else if !isFloat && bits == 16 {
                            value = Float(data.assumingMemoryBound(to: Int16.self)[i]) / 32768
                        } else if !isFloat && bits == 32 {
                            value = Float(data.assumingMemoryBound(to: Int32.self)[i]) / 2_147_483_648
                        } else {
                            return false
                        }
                        mono[frame] += value
                    }
                    used += 1
                }
            }
            return true
        }
        guard ok == true, used > 0 else { return nil }
        if used > 1 { for i in mono.indices { mono[i] /= Float(used) } }
        return mono
    }

    // MARK: Keyframes

    private func sampleKeyframes() {
        // Video time now: the last written frame's time plus the wall time since, so a still window keeps counting.
        guard !finished, failure == nil, let last = lastVideoSeconds, let wall = lastFrameWall else { return }
        let seconds = last + Date().timeIntervalSince(wall)
        if let latest = latestWindow {
            if latest.fresh {
                windowLuma = LumaFrame(pixelBuffer: latest.buffer)
                latestWindow?.fresh = false
            }
            if let luma = windowLuma, let decision = windowDetector.observe(luma, at: seconds, visible: meetVisible) {
                keyframes.write(latest.buffer, at: seconds, source: .window, decision: decision)
            } else if windowDetector.capped {
                keyframes.markCapped(.window)
            }
        }
        if let latest = latestDisplay {
            if latest.fresh {
                displayLuma = LumaFrame(pixelBuffer: latest.buffer)
                latestDisplay?.fresh = false
            }
            if let luma = displayLuma, let decision = displayDetector.observe(luma, at: seconds) {
                keyframes.write(latest.buffer, at: seconds, source: .display, decision: decision)
            } else if displayDetector.capped {
                keyframes.markCapped(.display)
            }
        }
    }

    // MARK: SCStreamDelegate

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async {
            guard !self.finished else { return }
            switch Self.route(stream, window: self.stream, display: self.displayStream) {
            case .window:
                self.stream = nil
                self.log.emit("stream_error", error.logInfo)
                self.fail(RecorderError.from(error))
            case .display:
                self.displayStream = nil
                self.latestDisplay = nil
                self.log.emit("display_capture_error", error.logInfo)
            case .unknown:
                self.log.emit("stale_stream_error", error.logInfo)
            }
        }
    }

    public func streamDidBecomeInactive(_ stream: SCStream) {
        log.emit("stream_inactive")
    }

    public func streamDidBecomeActive(_ stream: SCStream) {
        log.emit("stream_active")
    }

    private func fail(_ error: RecorderError) {
        guard !finished, failure == nil else { return }
        failure = error
        log.emit("rec_error", ["error": error.description, "retry": error.retry])
        onFailure?(error)
    }

    // MARK: Stats and stop

    private func stats(final: Bool = false) {
        let now = Date()
        let cpu = cpuSeconds()
        let elapsed = now.timeIntervalSince(wallLast)
        guard elapsed > 0.5 else { return }
        let percent = (cpu - cpuLast) / elapsed * 100
        cpuLast = cpu
        wallLast = now
        let bytes = Self.fileSize(folder.video)
        let free = Self.freeBytes(folder.url)
        let recorded = sessionStart.map { (lastPTS - $0).seconds } ?? 0
        log.emit(final ? "stats_final" : "stats", [
            "bytes": bytes, "mb_per_hour": JSON.number(recorded > 0 ? Double(bytes) / 1e6 / (recorded / 3600) : 0, 1),
            "cpu_pct": JSON.number(percent, 1), "frames_written": framesWritten, "frames_dropped": framesDropped,
            "frame_status": statusCounts, "t_s": JSON.number(recorded, 1), "free_bytes": free ?? -1,
            "call_samples": tracks.first?.samples ?? 0, "mic_samples": tracks.last?.samples ?? 0,
            "call_dropped": tracks.first?.dropped ?? 0, "mic_dropped": tracks.last?.dropped ?? 0,
            "keyframes_window": windowDetector.kept, "keyframes_display": displayDetector.kept,
            "keyframe_jumps": windowDetector.jumps, "busy_share": JSON.number(windowDetector.busyShare, 2),
        ])
        if !final {
            try? JSON.write(levelsFile(), to: folder.levels)
            if let free, free < Settings.minimumFreeBytes { fail(.diskFull) }
        }
    }

    private func levelsFile() -> LevelsFile {
        LevelsFile(call: tracks[0].level, mic: tracks[1].level)
    }

    /// Stops the streams and closes the file (also after a failure, so it ends as a normal MP4 when it can).
    public func stop(reason: String) async -> RecordingResult {
        // A display toggle in flight closes its own stream before the rest is stopped; one stuck in SCK is left behind.
        let chain: Task<Void, Never>? = queue.sync {
            displayWanted = false
            displayClosed = true
            return displayChain
        }
        if let chain, !(await Self.wait(for: chain, atMost: Settings.displayToggleWaitSeconds)) {
            log.emit("warning", ["what": "display toggle still running at stop"])
        }
        let streams: [SCStream] = queue.sync {
            timers.forEach { $0.cancel() }
            timers = []
            let streams = [stream, displayStream].compactMap { $0 }
            stream = nil
            displayStream = nil
            return streams
        }
        for stream in streams {
            do { try await stream.stopCapture() } catch { log.emit("warning", ["what": "stopCapture"].merging(error.logInfo) { a, _ in a }) }
        }
        let hadSession: Bool = queue.sync {
            stats(final: true)
            finished = true
            latestWindow = nil
            latestDisplay = nil
            for i in tracks.indices { tracks[i].level.flush() }
            return sessionStart != nil
        }
        if hadSession, writer.status == .writing {
            videoInput.markAsFinished()
            tracks.forEach { $0.input.markAsFinished() }
            writer.endSession(atSourceTime: lastPTS)
            await writer.finishWriting()
        } else if writer.status == .writing {
            writer.cancelWriting()
        }
        return queue.sync {
            let duration = hadSession ? (lastPTS - sessionStart!).seconds : 0
            let bytes = Self.fileSize(folder.video)
            let wall = Date().timeIntervalSince(wallStart)
            var failure = failure
            if writer.status == .failed, failure == nil { failure = writer.error.map(RecorderError.from) }
            log.emit("rec_stop", [
                "folder": folder.url.lastPathComponent, "reason": reason, "duration_s": JSON.number(duration, 1),
                "bytes": bytes, "mb_per_hour": JSON.number(duration > 0 ? Double(bytes) / 1e6 / (duration / 3600) : 0, 1),
                "cpu_avg_pct": JSON.number(wall > 0 ? (cpuSeconds() - cpuStart) / wall * 100 : 0, 1),
                "writer": writer.status == .completed ? "completed" : "status \(writer.status.rawValue): \(writer.error.map { "\($0)" } ?? "no error")",
                "hardware_encoder_required": hardwareOnly, "frames_written": framesWritten, "frames_dropped": framesDropped,
                "frame_status": statusCounts, "gaps_over_1s": gaps,
                "audio": Dictionary(uniqueKeysWithValues: tracks.map { ($0.name, ["samples": $0.samples, "buffers": $0.buffers, "dropped": $0.dropped, "format": $0.format] as [String: Any]) }),
            ])
            return RecordingResult(
                durationS: duration, videoStart: videoStart, bytes: bytes, size: size,
                hasAudio: tracks.contains { $0.samples > 0 }, failure: failure, levels: levelsFile())
        }
    }

    public func finishKeyframes(durationS: Double, sourceResolution: String?, hasAudio: Bool) throws -> FramesManifest {
        try keyframes.finish(durationS: durationS, sourceResolution: sourceResolution, hasAudio: hasAudio)
    }

    static func name(_ status: SCFrameStatus) -> String {
        switch status {
        case .complete: "complete"
        case .idle: "idle"
        case .blank: "blank"
        case .suspended: "suspended"
        case .started: "started"
        case .stopped: "stopped"
        @unknown default: "unknown"
        }
    }

    /// Waits for `task` at most `seconds`; true when it ended in time. The task itself is not cancelled.
    static func wait(for task: Task<Void, Never>, atMost seconds: Double) async -> Bool {
        let resumed = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let resume: @Sendable (Bool) -> Void = { ended in
                let first = resumed.withLock { done in
                    defer { done = true }
                    return !done
                }
                if first { continuation.resume(returning: ended) }
            }
            Task {
                await task.value
                resume(true)
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                resume(false)
            }
        }
    }

    static func fileSize(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    static func freeBytes(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
    }
}

func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
        + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
}
