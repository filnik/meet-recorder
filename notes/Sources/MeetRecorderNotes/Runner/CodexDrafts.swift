import CoreFoundation
import CryptoKit
import Darwin
import Foundation

struct CodexDrafts {
    let directory: URL
    var result: URL { directory.appendingPathComponent(".codex-result.json") }
    private var checkpoint: URL { directory.appendingPathComponent(".codex-checkpoint.json") }
    private var hasTickets: Bool { FileManager.default.fileExists(atPath: directory.appendingPathComponent("tickets.json").path) }

    init(call: URL) {
        directory = call.resolvingSymlinksInPath().appendingPathComponent("notes-draft", isDirectory: true)
    }

    func prepare() throws {
        let files = FileManager.default
        var metadata = stat()
        if lstat(directory.path, &metadata) != 0, errno == ENOENT {
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
        }
        guard lstat(directory.path, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        for file in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try files.removeItem(at: file)
        }
        for name in CodexCommands.draftNames {
            let path = directory.appendingPathComponent(name).path
            let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
            close(fd)
        }
    }

    func accept(schema: String, id: String) throws -> Data {
        guard CodexCommands.regularSingleLink(result) else { throw CocoaError(.fileReadCorruptFile) }
        let answer = try Data(contentsOf: result)
        try Self.validate(answer, schema: schema)
        let document = try NotesDocument.decode(answer)
        let tickets = document.tickets
        guard tickets.create == 0, tickets.update == 0, tickets.comment == 0,
              tickets.items.isEmpty, document.files.tickets == nil, !hasTickets else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for name in CodexCommands.draftNames {
            let file = directory.appendingPathComponent(name)
            guard CodexCommands.regularSingleLink(file) else { throw CocoaError(.fileReadCorruptFile) }
            if (try file.resourceValues(forKeys: [.fileSizeKey])).fileSize == 0 {
                try FileManager.default.removeItem(at: file)
            }
        }
        let snapshot = Snapshot(id: id, hashes: try hashes())
        try JSONEncoder().encode(snapshot).write(to: checkpoint, options: .atomic)
        return answer
    }

    func previous(schema: String, id: String?) -> (answer: Data, sessionId: String?)? {
        guard !hasTickets, let id, CodexCommands.regularSingleLink(checkpoint), CodexCommands.regularSingleLink(result),
              let data = try? Data(contentsOf: checkpoint), let saved = try? JSONDecoder().decode(Snapshot.self, from: data),
              saved.id == id, (try? hashes()) == saved.hashes, let answer = try? Data(contentsOf: result),
              (try? Self.validate(answer, schema: schema)) != nil else { return nil }
        return (answer, id)
    }

    private struct Snapshot: Codable {
        let id: String
        let hashes: [String: String]
    }

    private func hashes() throws -> [String: String] {
        var hashes: [String: String] = [:]
        for file in [result] + CodexCommands.draftNames.map({ directory.appendingPathComponent($0) }) {
            if !FileManager.default.fileExists(atPath: file.path) { continue }
            guard CodexCommands.regularSingleLink(file) else { throw CocoaError(.fileReadCorruptFile) }
            hashes[file.lastPathComponent] = SHA256.hash(data: try Data(contentsOf: file)).description
        }
        return hashes
    }

    static func validate(_ answer: Data, schema: String) throws {
        let document = try JSONSerialization.jsonObject(with: answer)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: schema)))
        guard let rules = json as? [String: Any], matches(document, rules) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        _ = try NotesDocument.decode(answer)
    }

    /// The JSON Schema keywords used by the bundled notes.schema.json.
    private static func matches(_ value: Any, _ rules: [String: Any]) -> Bool {
        let types = rules["type"] as? [String] ?? (rules["type"] as? String).map { [$0] } ?? []
        guard types.contains(where: { type in
            switch type {
            case "object": value is [String: Any]
            case "array": value is [Any]
            case "null": value is NSNull
            case "string": value is String
            case "number", "integer":
                if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                    type == "number" || number.doubleValue.rounded() == number.doubleValue
                } else { false }
            case "boolean": (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } == true
            default: false
            }
        }) else { return false }
        if let values = rules["enum"] as? [NSObject], let value = value as? NSObject, !values.contains(value) {
            return false
        }
        if let object = value as? [String: Any], let properties = rules["properties"] as? [String: [String: Any]] {
            let required = rules["required"] as? [String] ?? []
            return required.allSatisfy { object[$0] != nil } && object.allSatisfy { key, item in
                properties[key].map { matches(item, $0) } ?? (rules["additionalProperties"] as? Bool != false)
            }
        }
        if let array = value as? [Any], let items = rules["items"] as? [String: Any] {
            return array.allSatisfy { matches($0, items) }
        }
        return true
    }
}
