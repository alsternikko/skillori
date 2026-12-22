import CryptoKit
import Foundation

/// Computes the git tree object id (SHA-1 object format) for a directory, without running git.
///
/// This matches `git write-tree` for the same content and the directory SHA that GitHub's
/// contents API reports, which is also what `npx skills` stores as `skillFolderHash`.
/// See docs/beslut/0004-innehallshash-git-trad.md.
///
/// Nothing in the directory is executed or interpreted. Symbolic links inside the tree are
/// hashed as links (mode 120000) and never followed.
public enum GitTreeHash {
    public struct Entry: Sendable, Equatable {
        public enum Kind: String, Sendable { case file, executable, symlink, directory }
        public let path: String
        public let kind: Kind
        public let size: Int
        public let objectID: String
        /// The blob id with CRLFs read as LF, when the file has one (see `Result`).
        public var lineEndingObjectID: String? = nil

        /// The git mode for this kind of entry.
        public var mode: String {
            switch kind {
            case .file: "100644"
            case .executable: "100755"
            case .symlink: "120000"
            case .directory: "040000"
            }
        }

        /// Whether a file in the source with blob id `id` has this file's content.
        public func matches(_ id: String?) -> Bool {
            guard let id else { return false }
            return id == objectID || id == lineEndingObjectID
        }
    }

    public struct Result: Sendable {
        public let treeID: String
        /// Every file and symlink, depth first, with paths relative to the hashed directory.
        public let entries: [Entry]
        /// The tree ids the folder has when files with CRLF are read with LF, as git stores a file
        /// its attributes check out with CRLF (`*.cmd text eol=crlf`). A source may also keep
        /// some files with CRLF (`*.ps1 -text`), so each such file is tried both ways: all of
        /// them as LF first. Empty when no file has a CRLF. Worked out each time it is read.
        public var lineEndingTreeIDs: [String] { GitTreeHash.lineEndingTreeIDs(of: entries) }

        /// Whether the folder is the tree `id`, as written or with CRLFs read as LF.
        public func matches(_ id: String?) -> Bool {
            guard let id else { return false }
            return id == treeID || GitTreeHash.hasLineEndingTree(id, in: entries)
        }

        /// `matches(id)`, and when the folder isn't `id`, the tree ids it has with CRLFs read as
        /// LF, found in the same walk. The walk stops at `id`, so a match costs what `matches` does.
        public func match(_ id: String?) -> (matches: Bool, lineEndingTreeIDs: [String]) {
            if let id, id == treeID { return (true, []) }
            var ids: [String] = []
            var found = false
            GitTreeHash.eachLineEndingTree(of: entries) { tree in
                found = tree == id
                if !found { ids.append(tree) }
                return found
            }
            return found ? (true, []) : (false, ids)
        }
    }

    public enum HashError: Error, Sendable {
        case unreadable(String)
        case limitExceeded(String)
    }

    /// Names that are never part of a skill's content identity.
    /// `.DS_Store` is Finder metadata that never exists upstream; counting it would mark
    /// every skill opened in Finder as locally modified.
    public static let ignoredNames: Set<String> = [".git", ".DS_Store"]

    public struct Limits: Sendable {
        public var maxFiles = 5_000
        public var maxTotalBytes = 200 * 1024 * 1024
        public var maxDepth = 32
        public init() {}
    }

    public static func hashDirectory(at url: URL, limits: Limits = Limits()) throws -> Result {
        var state = WalkState()
        let id = try hashTree(at: url, relative: "", depth: 0, limits: limits, state: &state)
        // A directory with no hashable content still has the well-known empty tree id.
        return Result(treeID: (id ?? emptyTreeID).hex, entries: state.entries)
    }

    /// The most files with CRLF that are each tried both ways: 2^n trees. Past it, only the tree
    /// with all of them as LF is tried, which is what a source with one `eol=crlf` rule has.
    static let maxLineEndingFiles = 8

    /// The tree ids of `files` with some or all of the files that have a CRLF read as LF, all
    /// of them first. Empty when no file has one.
    static func lineEndingTreeIDs(of files: [Entry]) -> [String] {
        var ids: [String] = []
        eachLineEndingTree(of: files) { ids.append($0); return false }
        return ids
    }

    /// Whether `id` is one of `lineEndingTreeIDs(of: files)`. Stops at the first that is, so
    /// the usual answer, all of them as LF, costs one tree.
    static func hasLineEndingTree(_ id: String, in files: [Entry]) -> Bool {
        var found = false
        eachLineEndingTree(of: files) { found = $0 == id; return found }
        return found
    }

    /// Hands each id of `lineEndingTreeIDs(of:)` to `body`, in order, until it returns true.
    private static func eachLineEndingTree(of files: [Entry], _ body: (String) -> Bool) {
        let converted = files.indices.filter { files[$0].lineEndingObjectID != nil }
        guard !converted.isEmpty else { return }
        func tree(lf: (Int) -> Bool) -> String? {
            treeID(ofFiles: files.indices.map { index in
                let entry = files[index]
                guard lf(index), let id = entry.lineEndingObjectID else { return entry }
                return Entry(path: entry.path, kind: entry.kind, size: entry.size, objectID: id)
            })
        }
        guard converted.count <= maxLineEndingFiles else {
            if let id = tree(lf: { _ in true }) { _ = body(id) }
            return
        }
        let all = (1 << converted.count) - 1
        var seen: Set<String> = []
        // All of them as LF first, then every other choice.
        for mask in stride(from: all, through: 1, by: -1) {
            let chosen = Set(converted.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
            guard let id = tree(lf: { chosen.contains($0) }), seen.insert(id).inserted else { continue }
            if body(id) { return }
        }
    }

    /// The bytes with each CRLF made LF, as git's text conversion stores them. Nil for a file
    /// with no CRLF, and for one with a NUL byte, which git takes for binary.
    static func lineFeedsOnly(_ body: Data) -> Data? {
        guard body.contains(0x0D), !body.contains(0) else { return nil }
        var out = Data(capacity: body.count)
        var converted = false
        var index = body.startIndex
        while index < body.endIndex {
            let byte = body[index]
            let next = body.index(after: index)
            if byte == 0x0D, next < body.endIndex, body[next] == 0x0A {
                converted = true
            } else {
                out.append(byte)
            }
            index = next
        }
        return converted ? out : nil
    }

    static let emptyTreeID = objectID(type: "tree", body: Data())

    // MARK: - Internals

    private struct WalkState {
        var entries: [Entry] = []
        var totalBytes = 0
    }

    private struct RawEntry {
        let name: String
        let mode: String
        let isTree: Bool
        let id: Data
    }

    /// Returns nil when the directory has no hashable entries (git omits empty trees).
    private static func hashTree(
        at url: URL, relative: String, depth: Int, limits: Limits, state: inout WalkState
    ) throws -> Data? {
        guard depth <= limits.maxDepth else { throw HashError.limitExceeded("depth at \(relative)") }
        let fm = FileManager.default
        let names: [String]
        do {
            names = try fm.contentsOfDirectory(atPath: url.path)
        } catch {
            throw HashError.unreadable(url.path)
        }

        var raw: [RawEntry] = []
        for diskName in names where !ignoredNames.contains(diskName) {
            let child = url.appendingPathComponent(diskName, isDirectory: false)
            // macOS file APIs may hand back decomposed (NFD) names. Git on macOS
            // (core.precomposeunicode, the default) and GitHub record precomposed (NFC) names,
            // so the tree must be built from NFC or every non-ASCII name breaks the hash.
            let name = diskName.precomposedStringWithCanonicalMapping
            let childRelative = relative.isEmpty ? name : relative + "/" + name
            var st = stat()
            guard lstat(child.path, &st) == 0 else { throw HashError.unreadable(child.path) }
            let type = st.st_mode & S_IFMT

            switch type {
            case S_IFDIR:
                if let id = try hashTree(at: child, relative: childRelative, depth: depth + 1, limits: limits, state: &state) {
                    raw.append(RawEntry(name: name, mode: "40000", isTree: true, id: id))
                }
            case S_IFLNK:
                let target = try fm.destinationOfSymbolicLink(atPath: child.path)
                let body = Data(target.utf8)
                let id = objectID(type: "blob", body: body)
                raw.append(RawEntry(name: name, mode: "120000", isTree: false, id: id))
                state.entries.append(Entry(path: childRelative, kind: .symlink, size: body.count, objectID: id.hex))
            case S_IFREG:
                let size = Int(st.st_size)
                state.totalBytes += size
                guard state.totalBytes <= limits.maxTotalBytes else { throw HashError.limitExceeded("size at \(childRelative)") }
                guard state.entries.count < limits.maxFiles else { throw HashError.limitExceeded("file count at \(childRelative)") }
                guard let body = fm.contents(atPath: child.path) else { throw HashError.unreadable(child.path) }
                // Git records only whether the owner execute bit is set.
                let executable = (st.st_mode & S_IXUSR) != 0
                let id = objectID(type: "blob", body: body)
                let lfID = lineFeedsOnly(body).map { objectID(type: "blob", body: $0) }
                raw.append(RawEntry(name: name, mode: executable ? "100755" : "100644", isTree: false, id: id))
                state.entries.append(Entry(path: childRelative, kind: executable ? .executable : .file, size: size, objectID: id.hex,
                                           lineEndingObjectID: lfID?.hex))
            default:
                // FIFOs, sockets and devices are not content. Git skips them too.
                continue
            }
        }

        guard !raw.isEmpty else { return nil }

        // Git sorts tree entries bytewise, comparing a subtree's name as if it ended in "/".
        raw.sort { a, b in
            let ka = Array(a.name.utf8) + (a.isTree ? [0x2F] : [])
            let kb = Array(b.name.utf8) + (b.isTree ? [0x2F] : [])
            return ka.lexicographicallyPrecedes(kb)
        }

        var body = Data()
        for entry in raw {
            body.append(contentsOf: Array("\(entry.mode) \(entry.name)".utf8))
            body.append(0)
            body.append(entry.id)
        }
        return objectID(type: "tree", body: body)
    }

    /// The git tree id of a tree whose entries are known by mode, name and object id, as a
    /// listing from GitHub gives them. Nil when an id is not 40 hex digits.
    static func treeID(of entries: [(mode: String, name: String, id: String)]) -> String? {
        var raw: [RawEntry] = []
        for entry in entries {
            guard let id = Data(hex: entry.id), id.count == 20 else { return nil }
            // Git writes a tree's mode without the leading zero GitHub shows ("040000").
            let mode = entry.mode == "040000" ? "40000" : entry.mode
            raw.append(RawEntry(name: entry.name, mode: mode, isTree: mode == "40000", id: id))
        }
        raw.sort { a, b in
            let ka = Array(a.name.utf8) + (a.isTree ? [0x2F] : [])
            let kb = Array(b.name.utf8) + (b.isTree ? [0x2F] : [])
            return ka.lexicographicallyPrecedes(kb)
        }
        var body = Data()
        for entry in raw {
            body.append(contentsOf: Array("\(entry.mode) \(entry.name)".utf8))
            body.append(0)
            body.append(entry.id)
        }
        return objectID(type: "tree", body: body).hex
    }

    static func objectID(type: String, body: Data) -> Data {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("\(type) \(body.count)\u{0}".utf8))
        hasher.update(data: body)
        return Data(hasher.finalize())
    }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }

    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(bytes)
    }
}
