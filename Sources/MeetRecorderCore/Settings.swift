import Foundation

/// Every tunable number of the app, in one place.
public enum Settings {
    // Detection
    public static let pollSeconds = 2.0
    public static let startAfterSeconds = 5.0
    public static let stopAfterSeconds = 20.0
    public static let defaultTitlePattern = "Meet|meet\\.google"
    public static let titlePatternKey = "titlePattern"
    public static let chromeBundlePrefix = "com.google.Chrome"
    /// Failed recordings in a row after which the detector waits for the call to end.
    public static let maxFailuresInRow = 3

    // Capture
    public static let videoLongSide = 1920
    public static let framesPerSecond: Int32 = 10
    public static let videoBitsPerSecond = 1_200_000
    public static let videoKeyFrameSeconds = 10
    public static let audioSampleRate = 48_000
    public static let audioBitsPerSecond = 64_000
    public static let fragmentSeconds = 10.0
    public static let statsSeconds = 30.0
    /// Below this much free space the recording stops on its own, while the file can still be closed.
    public static let minimumFreeBytes: Int64 = 1_000_000_000

    // Levels
    public static let levelInterval = 0.1

    // Keyframes
    public static let keyframeLongSide = 1600
    public static let keyframeMinSeconds = 3.0
    public static let keyframePeriodicSeconds = 60.0
    public static let keyframeCap = 240
    public static let keyframeSampleSeconds = 0.5
    public static let displayStreamFramesPerSecond: Int32 = 2
    public static let sheetColumns = 4
    public static let sheetRows = 4
    public static let tileWidth = 480
    public static let tileHeight = 270

    // Folders
    public static let retentionDays = 7.0
    public static let retentionSweepSeconds = 6 * 3600.0
    public static let whisperSampleRate = 16_000.0

    public static var meetRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Meet", isDirectory: true)
    }

    public static var logDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MeetRecorder", isDirectory: true)
    }
}
