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
    /// The stretches of the video with the presented screen or window instead of the Meet window.
    public var presented: [CallMeta.Interval]
}

/// The Meet window, or the screen or window being presented, into `call.mp4`: HEVC (hardware), two AAC mono tracks
/// (call, then mic), fragmented every 10 s so the file stays readable if the app dies. Also measures the levels and
/// feeds the keyframe detector.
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
    /// Called on the capture queue when the user stops the capture of what is presented from macOS's menu.
    var onPresentedRefused: (@Sendable () -> Void)?

    private let window: SCWindow
    private let log: EventLog
    private let keyframes: KeyframeWriter
    private let queue = DispatchQueue(label: "dev.neednerd.meetrecorder.capture", qos: .userInitiated)

    // Everything below is touched only on `queue`.
    private var stream: SCStream?
    /// The Meet window that `stream` is asked to follow.
    private var followed: CGWindowID?
    private var displayStream: SCStream?
    /// What `displayStream` shows.
    private var displaySource: PresentedSource?
    private var displayWanted: PresentedSource?
    private var displayClosed = false
    private var displayRetries = 0
    private var source = VideoSource()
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

        let config = Self.videoConfiguration(size: outSize)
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

    private static func videoConfiguration(size: (width: Int, height: Int)) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = size.width
        config.height = size.height
        config.scalesToFit = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: Settings.framesPerSecond)
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = true
        return config
    }

    private func timer(every seconds: Double, _ action: @escaping @Sendable (Recorder) -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + seconds, repeating: seconds)
        timer.setEventHandler { [weak self] in if let self { action(self) } }
        timer.resume()
        return timer
    }

    /// Records `window` from now on, in the same video: the meeting's tab was moved into it.
    public func follow(_ window: SCWindow) {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let id = window.windowID
        queue.sync { followed = id }
        Task {
            for _ in 0...Settings.captureRetries {
                guard let stream = queue.sync(execute: { followed == id && !finished ? self.stream : nil }) else { return }
                do {
                    try await stream.updateContentFilter(filter)
                    log.emit("window_followed", ["window": Int(id)])
                    return
                } catch {
                    log.emit(
                        "warning", ["what": "updateContentFilter", "window": Int(id)].merging(error.logInfo) { a, _ in a })
                }
                try? await Task.sleep(for: .seconds(Settings.captureRetrySeconds))
            }
        }
    }

    // MARK: "Registra anche lo schermo o la finestra che presento"

    /// A second stream on the presented display or window: its frames replace the Meet window's in the video until
    /// `nil`. Changes run one after the other, each against the latest wish; none is waited for, so a stuck SCK cannot
    /// hold the polling.
    public func setPresented(_ source: PresentedSource?) {
        queue.sync {
            guard source != displayWanted else { return }
            displayWanted = source
            displayRetries = 0
            changeDisplay()
        }
    }

    private func changeDisplay() {
        let previous = displayChain
        displayChain = Task {
            await previous?.value
            await applyPresented()
        }
    }

    /// What is recorded in place of the Meet window, if it may still be: nil from the start of the stop.
    private var displayToShow: PresentedSource? { displayClosed || finished ? nil : displayWanted }

    private func applyPresented() async {
        let (wanted, shown, current) = queue.sync { (displayToShow, displaySource, displayStream) }
        if let current {
            guard wanted != shown else { return }
            await closeDisplay(current)
        }
        guard let wanted else { return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let filter = Self.filter(wanted, in: content) else {
                log.emit("display_capture_error", ["desc": "no \(wanted.kind) \(wanted.id)"])
                queue.sync { retryDisplay(wanted) }
                return
            }
            // The size and format of the window's frames, so one writer input takes both.
            let config = Self.videoConfiguration(size: queue.sync { size })
            config.ignoreShadowsSingleWindow = true
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            let starts: Bool = queue.sync {
                guard displayToShow == wanted else { return false }
                // Known before the first frame can arrive, so its frames are never taken for the window's.
                (displayStream, displaySource) = (stream, wanted)
                return true
            }
            guard starts else { return }
            try await stream.startCapture()
            guard queue.sync(execute: { displayToShow == wanted && displayStream === stream }) else {
                await closeDisplay(stream)
                return
            }
            log.emit("display_capture", ["on": true, wanted.kind: wanted.id, "output": [config.width, config.height]])
        } catch {
            queue.sync { displayFailed(wanted, error) }
        }
    }

    /// On `queue`: the presented stream did not start, or stopped on its own.
    private func displayFailed(_ source: PresentedSource, _ error: Error) {
        log.emit("display_capture_error", error.logInfo)
        if displaySource == source, displayStream != nil { displayEnded() }
        if Self.isUserStop(error) {
            // The stop of a stream no longer wanted says nothing about the share that came after it.
            guard displayWanted == source else { return }
            displayWanted = nil
            onPresentedRefused?()
        } else {
            retryDisplay(source)
        }
    }

    static func isUserStop(_ error: Error) -> Bool { (error as? SCStreamError)?.code == .userStopped }

    /// On `queue`.
    private func retryDisplay(_ source: PresentedSource) {
        guard displayToShow == source, displayRetries < Settings.captureRetries else { return }
        displayRetries += 1
        queue.asyncAfter(deadline: .now() + Settings.captureRetrySeconds * Double(displayRetries)) {
            if self.displayToShow == source, self.displayStream == nil { self.changeDisplay() }
        }
    }

    /// The app's own windows (the pill) are never recorded: SCK ignores `sharingType = .none` for its own process.
    private static func filter(_ source: PresentedSource, in content: SCShareableContent) -> SCContentFilter? {
        switch source {
        case .display(let id):
            let own = content.applications.filter { $0.processID == getpid() }
            return content.displays.first { $0.displayID == id }
                .map { SCContentFilter(display: $0, excludingApplications: own, exceptingWindows: []) }
        case .window(let id):
            return content.windows.first { $0.windowID == id && $0.owningApplication?.processID != getpid() }
                .map { SCContentFilter(desktopIndependentWindow: $0) }
        }
    }

    private func closeDisplay(_ stream: SCStream) async {
        queue.sync { if displayStream === stream { displayEnded() } }
        try? await stream.stopCapture()
        log.emit("display_capture", ["on": false])
    }

    private func displayEnded() {
        displayStream = nil
        showWindow()
    }

    private func showWindow() {
        latestDisplay = nil
        source.endDisplay()
        returnToWindow()
    }

    /// Back to the Meet window, with its last picture again: a still window sends no new frame. While the writer is busy
    /// it is tried again at every buffer, sound included.
    private func returnToWindow() {
        guard source.owesWindow, !finished, failure == nil, let latestWindow, videoInput.isReadyForMoreMediaData else { return }
        let now = CMClockGetTime(stream?.synchronizationClock ?? CMClockGetHostTimeClock())
        if let sample = Self.sample(latestWindow.buffer, at: now) { write(sample, from: .window) }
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
        returnToWindow()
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
        write(buffer, from: .window)
    }

    private func write(_ buffer: CMSampleBuffer, from origin: FramesManifest.Source) {
        let pts = buffer.presentationTimeStamp
        guard let start = sessionStart, pts >= start else { return }
        let seconds = (pts - start).seconds
        guard videoInput.isReadyForMoreMediaData else {
            framesDropped += 1
            return
        }
        guard source.takes(origin, at: seconds) else { return }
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
        // The wish changes at once, the stream closes a moment later.
        guard let (status, _) = Self.frameStatus(buffer), displaySource == displayToShow else { return }
        if Self.isPaused(status, displaySource) { return showWindow() }
        guard status == .complete || status == .started, let image = buffer.imageBuffer else { return }
        latestDisplay = (image, true)
        var pts = buffer.presentationTimeStamp
        if let from = displayStream?.synchronizationClock, let to = stream?.synchronizationClock {
            pts = from.convertTime(pts, to: to)
        }
        if let sample = Self.sample(image, at: pts) { write(sample, from: .display) }
    }

    /// A presented window that is minimized: the video shows Meet until its next picture.
    static func isPaused(_ status: SCFrameStatus, _ source: PresentedSource?) -> Bool {
        guard case .window = source else { return false }
        return status == .suspended || status == .blank
    }

    static func sample(_ image: CVPixelBuffer, at pts: CMTime) -> CMSampleBuffer? {
        guard let format = try? CMVideoFormatDescription(imageBuffer: image) else { return nil }
        return try? CMSampleBuffer(
            imageBuffer: image, formatDescription: format,
            sampleTiming: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid))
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
        // The presented screen first: only one frame is kept for each second.
        if let latest = latestDisplay, displaySource == displayToShow {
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
                if let source = self.displaySource { self.displayFailed(source, error) }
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
            displayWanted = nil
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
            let presented = source.presented(until: duration)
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
                hasAudio: tracks.contains { $0.samples > 0 }, failure: failure, levels: levelsFile(),
                presented: presented)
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
