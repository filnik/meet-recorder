import Foundation
import Testing

@testable import MeetRecorderNotes

struct RequestTests {
    @Test func writtenRequestHasTheContractKeysAndReadsBack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(CallFile.request)
        let created = try #require(NotesJSON.date("2026-12-07T10:31:00.000+01:00"))
        let request = NotesRequest(
            questions: ["Data del rilascio?"], projectRoot: "/p/helios-product", accountConfigDir: nil, created: created)
        try request.write(to: url)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(Set(object.keys) == ["version", "questions", "project_root", "account_config_dir", "created"])
        #expect(object["account_config_dir"] is NSNull)
        #expect(CallFolderReader.decode(NotesRequest.self, url) == request)
    }
}
