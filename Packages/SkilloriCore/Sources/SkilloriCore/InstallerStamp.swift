import CryptoKit
import Foundation

/// A line an installer adds at the end of each file it writes, so it can tell later whether
/// anyone has changed the file: `<!-- ls-graphics-connect:<sha256 of the rest> -->`. The source
/// has the files without it, so the line comes off before they are compared.
///
/// Only a line whose hash is the rest of the file counts. That proves an installer wrote it: a
/// comment that merely looks the same has nothing to match.
public struct InstallerStamp: Sendable, Equatable {
    /// Who wrote it, as the line names it: `ls-graphics-connect`.
    public let tool: String
    /// The file without the line.
    public let body: Data

    /// The largest file read for a stamp. Skill files are small; anything bigger is not looked at.
    static let maxBytes = 1024 * 1024

    private static let line = try! NSRegularExpression(pattern: #"\n<!-- ([a-z0-9][a-z0-9._-]{1,63}):([0-9a-f]{64}) -->\n?\z"#)

    /// Nil when the file ends in no such line, or the line's hash is not the rest of the file.
    public init?(_ data: Data) {
        guard data.count <= Self.maxBytes, data.count > 70, let text = String(data: data, encoding: .utf8) else { return nil }
        // Only the end can hold it: search the last few hundred characters.
        let tail = text.index(text.endIndex, offsetBy: -min(text.count, 200))
        let range = NSRange(tail..<text.endIndex, in: text)
        guard let match = Self.line.firstMatch(in: text, range: range),
              let whole = Range(match.range, in: text),
              let tool = Range(match.range(at: 1), in: text),
              let hash = Range(match.range(at: 2), in: text) else { return nil }
        // Cut the file's own bytes: the text has lost a byte order mark the hash includes.
        let mark = data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        let body = Data(data.prefix(mark + text[..<whole.lowerBound].utf8.count))
        guard Data(SHA256.hash(data: body)).hex == text[hash] else { return nil }
        self.tool = String(text[tool])
        self.body = body
    }
}

extension GitTreeHash {
    /// The tree id of a folder whose files are known by path, kind and object id, as
    /// `hashDirectory` lists them. Folders come from the paths.
    static func treeID(ofFiles files: [Entry]) -> String? {
        func mode(_ kind: Entry.Kind) -> String {
            switch kind {
            case .file: "100644"
            case .executable: "100755"
            case .symlink: "120000"
            case .directory: "40000"
            }
        }
        func build(_ files: [(path: ArraySlice<String>, entry: Entry)]) -> String? {
            var direct: [(mode: String, name: String, id: String)] = []
            var folders: [String: [(path: ArraySlice<String>, entry: Entry)]] = [:]
            for (path, entry) in files {
                guard let first = path.first else { continue }
                if path.count == 1 {
                    direct.append((mode(entry.kind), String(first), entry.objectID))
                } else {
                    folders[String(first), default: []].append((path.dropFirst(), entry))
                }
            }
            for (name, inside) in folders {
                guard let id = build(inside) else { return nil }
                direct.append(("40000", name, id))
            }
            return treeID(of: direct)
        }
        let listed = files.filter { $0.kind != .directory }
        guard !listed.isEmpty else { return emptyTreeID.hex }
        // Split on the byte "/": Swift's own split compares characters, and a name that starts
        // with a combining mark would take the slash before it into one character.
        return build(listed.map { entry in
            (ArraySlice(entry.path.utf8.split(separator: UInt8(ascii: "/")).map { String(decoding: $0, as: UTF8.self) }), entry)
        })
    }
}
