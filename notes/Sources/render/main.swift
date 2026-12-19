import AppKit
import ImageIO
@_spi(Rendering) import MeetRecorderNotes
import SwiftUI
import UniformTypeIdentifiers

/// Renders light and dark PNGs. Set MEET_RECORDER_RENDER_LANGUAGE to en or it.
@MainActor
enum Renderer {
    static func run(into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for scheme in [ColorScheme.light, .dark] {
            let suffix = scheme == .dark ? "-dark" : ""
            for (name, model) in windowStates() {
                try write(NotesWindowView(model: model), width: 760, scheme: scheme, to: folder, name: "window-\(name)\(suffix)")
            }
            let pilot = NotesWindowView(model: PilotDemo.window())
            try write(pilot, width: 720, scheme: scheme, to: folder, name: "pilot-full\(suffix)", now: PilotDemo.now)
            try write(pilot, width: 720, height: 808, scheme: scheme, to: folder, name: "pilot-minutes\(suffix)",
                      now: PilotDemo.now)
            try write(NotesWindowView(model: PilotDemo.window(transcript: true)), width: 720,
                      scheme: scheme, to: folder, name: "pilot-transcript\(suffix)", now: PilotDemo.now)
            for (name, state) in rowStates() {
                let runner = NotesRunner(previewState: state, callFolder: Mocks.folder, request: Mocks.request)
                let row = RowCard {
                    if name == "progress" { NotesStatusStrip(runner: runner, title: "Orbit Daily") }
                    NotesRunSection(runner: runner, onOpenNotes: {}, onOpenTranscript: {})
                }
                try write(row, width: 380, scheme: scheme, to: folder, name: "row-\(name)\(suffix)")
            }
        }
    }

    static func windowStates() -> [(String, NotesWindowModel)] {
        let result = orbitModel(videoAvailable: true)
        let transcript = orbitModel(videoAvailable: true)
        transcript.tab = .transcript
        transcript.search = "giovedì"
        let stress = NotesWindowModel(
            preview: Mocks.folder, notes: Mocks.nova, request: Mocks.request, meta: nil,
            keyframes: Mocks.keyframes(Mocks.novaDuration))
        stress.runRecord = record(.done)
        let partialRunner = NotesRunner(
            previewState: .failed(
                NotesFailure(
                    kind: .minuteFailed, phase: .write, transcriptReady: true,
                    logURL: Mocks.folder.appendingPathComponent("notes-run.log"))),
            callFolder: Mocks.folder, request: Mocks.request)
        let partial = NotesWindowModel(
            preview: Mocks.folder, notes: nil, request: Mocks.request, meta: Mocks.orbitMeta,
            keyframes: Mocks.keyframes(Mocks.m(46)), markers: Mocks.orbitMarkers, preparedTurns: Mocks.preparedTurns,
            cues: Mocks.cues, runner: partialRunner)
        partial.runRecord = record(.partial)
        return [
            ("result", result), ("transcript", transcript), ("stress", stress), ("partial", partial),
            ("video-gone", orbitModel(videoAvailable: false)),
        ]
    }

    static func orbitModel(videoAvailable: Bool) -> NotesWindowModel {
        let model = NotesWindowModel(
            preview: Mocks.folder, notes: Mocks.orbit, request: Mocks.request, meta: Mocks.orbitMeta,
            keyframes: Mocks.keyframes(Mocks.m(46)), markers: Mocks.orbitMarkers, cues: Mocks.cues,
            videoAvailable: videoAvailable)
        model.runRecord = record(.done)
        model.playhead = videoAvailable ? 761 : nil
        return model
    }

    static func record(_ state: NotesRunRecord.State) -> NotesRunRecord {
        NotesRunRecord(
            sessionId: "3f2a6c1e-8b7d-4e21-9a55-0c4d2e7f1b90", projectRoot: Mocks.request.projectRoot,
            accountConfigDir: Mocks.request.accountConfigDir, started: Mocks.orbitStart, ended: nil, state: state,
            error: nil, log: Mocks.folder.appendingPathComponent("notes-run.log").path)
    }

    static func rowStates() -> [(String, NotesRunState)] {
        let log = Mocks.folder.appendingPathComponent("notes-run.log")
        let started = Mocks.now.addingTimeInterval(-372)
        let reset = Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: Mocks.now)!
        func failed(_ kind: NotesFailure.Kind, _ phase: NotesPhase, _ ready: Bool = true) -> NotesRunState {
            .failed(NotesFailure(kind: kind, phase: phase, transcriptReady: ready, logURL: log))
        }
        return [
            ("progress", .running(NotesProgress(phase: .write, startedAt: started))),
            ("done", .done(NotesSummary(Mocks.orbit, fallbackTitle: "Orbit Daily"))),
            ("err-limit", failed(.usageLimit(resetsAt: reset), .write)),
            ("err-notfound", failed(.claudeNotFound, .write)),
            ("err-interrupted", failed(.interrupted, .write)),
            ("err-partial", failed(.minuteFailed, .write)),
            ("err-quotes", failed(.quotesFailed(2), .verify)),
            (
                "err-place",
                failed(
                    .placementFailed(
                        "Nel progetto c'è già meeting-2026-12-07-0945-orbit-daily.md, diverso dalla bozza e modificato dopo l'ultima copia: non lo sovrascrivo."
                    ), .place)
            ),
            ("err-transcription", failed(.transcriptionFailed("whisper-cli: modello non trovato"), .transcribe, false)),
        ]
    }

    static func write<V: View>(
        _ view: V, width: CGFloat, height: CGFloat? = nil, scheme: ColorScheme, to folder: URL, name: String,
        now: Date = Mocks.now
    ) throws {
        let content = view
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: height, alignment: .top)
            .clipped()
            .environment(\.colorScheme, scheme)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.notesSnapshot, true)
            .environment(\.notesNow, now)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        let url = folder.appendingPathComponent("\(name).png")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        print(url.path)
    }
}

/// The card of the recap row in the popover, so the row states read as on the canvas.
struct RowCard<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(dark ? Color.white.opacity(0.07) : .white))
            .padding(10)
            .background(dark ? Color(red: 40 / 255, green: 40 / 255, blue: 44 / 255) : Color(red: 240 / 255, green: 240 / 255, blue: 243 / 255))
    }
}

let language = ProcessInfo.processInfo.environment["MEET_RECORDER_RENDER_LANGUAGE"] ?? "en"
guard ["en", "it"].contains(language) else {
    FileHandle.standardError.write(Data("Use MEET_RECORDER_RENDER_LANGUAGE=en or it.\n".utf8))
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "renders")
do {
    try MainActor.assumeIsolated {
        try withNotesRenderLanguage(language) { try Renderer.run(into: output) }
    }
} catch {
    FileHandle.standardError.write(Data("render: \(error)\n".utf8))
    exit(1)
}
