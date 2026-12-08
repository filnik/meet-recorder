import Foundation
import Testing

@testable import MeetRecorderNotes

enum Fixture {
    static func url(_ name: String) -> URL {
        Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")!
    }

    static func lines(_ name: String) throws -> [String] {
        try String(contentsOf: url(name), encoding: .utf8).split(separator: "\n").map(String.init)
    }

    static func summary(_ name: String) throws -> StreamSummary {
        var summary = StreamSummary()
        for line in try lines(name) {
            ClaudeStream.parse(line: line).forEach { summary.add($0) }
        }
        return summary
    }
}

struct StreamParsingTests {
    @Test func twoResultsAndOnlyTheLastCarriesTheNotes() throws {
        let summary = try Fixture.summary("two-results.jsonl")
        #expect(summary.results.count == 2)
        #expect(summary.results[0].structuredOutput == nil)
        #expect(summary.sessionId == "5b1d7c2e-4f3a-4e8b-9c21-7a6d0e3f8b14")
        let notes = try NotesDocument.decode(try #require(summary.structuredOutput))
        #expect(notes.call.title == "Orbit Daily")
        #expect(summary.toolUses == 4)
    }

    @Test func allowedWarningIsNotARejection() throws {
        let summary = try Fixture.summary("two-results.jsonl")
        #expect(summary.lastRateLimit?.status == "allowed_warning")
        #expect(summary.rejectedRateLimit == nil)
    }

    @Test func rateLimitRejectionCarriesItsResetTime() throws {
        let summary = try Fixture.summary("rate-limit.jsonl")
        let rejected = try #require(summary.rejectedRateLimit)
        #expect(rejected.resetsAt == Date(timeIntervalSince1970: 1_796_738_400))
        #expect(rejected.kind == "five_hour")
        #expect(summary.finalResult?.isError == true)
        #expect(summary.finalResult?.apiErrorStatus == 429)
    }

    @Test func toolUseBlocksKeepNameAndInput() {
        let line = #"""
            {"type":"assistant","message":{"content":[{"type":"text","text":"ok"},{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"python3 verify_quotes.py --strict a.md b.srt","description":"Verifica"}},{"type":"tool_use","id":"t2","name":"Write","input":{"file_path":"/p/meetings/m.md","content":"x"}}]}}
            """#
        #expect(
            ClaudeStream.parse(line: line) == [
                .toolUse(ToolUse(name: "Bash", command: "python3 verify_quotes.py --strict a.md b.srt", description: "Verifica")),
                .toolUse(ToolUse(name: "Write", filePath: "/p/meetings/m.md")),
            ])
    }

    @Test func noiseAndBrokenLinesAreIgnored() {
        #expect(ClaudeStream.parse(line: "whisper_init: loading model").isEmpty)
        #expect(ClaudeStream.parse(line: #"{"type":"user","message":{}}"#) == [.other])
        #expect(ClaudeStream.parse(line: #"{"type":"result","is_error":false,"structured_output":null}"#)
            == [.result(ClaudeResult(isError: false, subtype: nil, sessionId: nil, text: nil, structuredOutput: nil, apiErrorStatus: nil))])
    }

    @Test func lineSplitterJoinsChunksAndKeepsTheTail() {
        var splitter = LineSplitter()
        #expect(splitter.append(Data("{\"a\":".utf8)).isEmpty)
        #expect(splitter.append(Data("1}\r\n{\"b\"".utf8)) == ["{\"a\":1}"])
        #expect(splitter.append(Data(":2}\n".utf8)) == ["{\"b\":2}"])
        #expect(splitter.append(Data("tail".utf8)).isEmpty)
        #expect(splitter.finish() == "tail")
    }
}
