import Foundation

/// What one file of an update changes, line by line: the copy on this Mac against the source's.
public enum FileDiff: Sendable, Equatable {
    /// Lines that change, with a few unchanged ones around each place. No hunks: an empty file.
    case text([TextDiff.Hunk], added: Int, removed: Int)
    /// The same bytes; only the file's mode changes.
    case modeOnly
    /// The same lines; only characters no one sees differ.
    case invisible(Invisible)
    /// Not text, such as an image.
    case notText
    /// Too long to compare here: lines, or bytes when it has few long lines.
    case tooLong(lines: Int)

    public enum Invisible: Sendable, Equatable {
        /// A byte-order mark at the start.
        case byteOrderMark
        /// A line ending after the last line.
        case finalLineEnding
        /// `\r\n` or `\r` against `\n`.
        case lineEndings
    }

    /// Either side over this many bytes is not compared.
    public static let maxBytes = 1_000_000

    /// `old` is the copy on this Mac and `new` the source's; nil for a file only the other has.
    public static func make(old: Data?, new: Data?, context: Int = 3) -> FileDiff {
        if let old, let new, old == new { return .modeOnly }
        let longest = max(old?.count ?? 0, new?.count ?? 0)
        if longest > maxBytes {
            return .tooLong(lines: max(old.map(TextDiff.lineCount) ?? 0, new.map(TextDiff.lineCount) ?? 0))
        }
        guard let before = old.map(TextDiff.lines(of:)) ?? [], let after = new.map(TextDiff.lines(of:)) ?? [] else { return .notText }
        if let old, let new, before == after { return .invisible(TextDiff.invisible(old, new)) }
        guard before.count + after.count <= TextDiff.maxLines else { return .tooLong(lines: max(before.count, after.count)) }
        let hunks = TextDiff.hunks(old: before, new: after, context: context)
        var added = 0, removed = 0
        for line in hunks.lazy.flatMap(\.lines) {
            switch line {
            case .added: added += 1
            case .removed: removed += 1
            case .same: break
            }
        }
        return .text(hunks, added: added, removed: removed)
    }
}

/// A line diff of two texts, in the shape `diff -u` gives: hunks of changed lines with some
/// context around them. Myers' algorithm, so the changes found are as few as can be.
public enum TextDiff {
    public enum Line: Sendable, Equatable {
        case same(String, old: Int, new: Int)
        case added(String, new: Int)
        case removed(String, old: Int)

        public var text: String {
            switch self {
            case .same(let text, _, _), .added(let text, _), .removed(let text, _): text
            }
        }
    }

    public struct Hunk: Sendable, Equatable, Identifiable {
        /// Where the hunk starts, counted from 1, in the copy on this Mac and in the source's.
        public let oldStart: Int
        public let newStart: Int
        public let lines: [Line]
        public var id: String { "\(oldStart)·\(newStart)" }
    }

    /// Both texts together, in lines; longer ones are not compared.
    public static let maxLines = 20_000

    /// Differences between two texts whose lines are the same.
    static func invisible(_ a: Data, _ b: Data) -> FileDiff.Invisible {
        let mark = Data([0xEF, 0xBB, 0xBF])
        if a.starts(with: mark) != b.starts(with: mark) { return .byteOrderMark }
        func endsLine(_ data: Data) -> Bool { data.last == 0x0A || data.last == 0x0D }
        if endsLine(a) != endsLine(b) { return .finalLineEnding }
        return .lineEndings
    }

    /// Line feeds in a file, for one too long to read as lines.
    static func lineCount(_ data: Data) -> Int {
        data.reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) } + (data.isEmpty || data.last == 0x0A ? 0 : 1)
    }

    /// The lines of a text file, without their endings: `\n`, `\r\n` or a lone `\r`. Nil when it
    /// isn't text: a NUL byte, or not UTF-8.
    public static func lines(of data: Data) -> [String]? {
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { return nil }
        if text.isEmpty { return [] }
        var lines: [String] = []
        var current = ""
        var afterReturn = false
        for scalar in text.unicodeScalars {
            if afterReturn {
                afterReturn = false
                if scalar == "\n" { continue }
            }
            switch scalar {
            case "\n": lines.append(current); current = ""
            case "\r": lines.append(current); current = ""; afterReturn = true
            default: current.unicodeScalars.append(scalar)
            }
        }
        // A last line without an ending is a line too; a final ending adds none.
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    public static func hunks(old: [String], new: [String], context: Int = 3) -> [Hunk] {
        let edits = script(old, new)
        // Where changes are, and the unchanged lines kept around them.
        var keep = Array(repeating: false, count: edits.count)
        for (index, edit) in edits.enumerated() {
            if case .same = edit { continue }
            for near in max(0, index - context)...min(edits.count - 1, index + context) { keep[near] = true }
        }
        var hunks: [Hunk] = []
        var current: [Line] = []
        var start: (old: Int, new: Int)?
        for (index, edit) in edits.enumerated() {
            guard keep[index] else {
                if let begun = start { hunks.append(Hunk(oldStart: begun.old, newStart: begun.new, lines: current)) }
                current = []
                start = nil
                continue
            }
            if start == nil {
                start = switch edit {
                case .same(_, let old, let new): (old, new)
                case .added(_, let new): (oldLine(before: index, in: edits), new)
                case .removed(_, let old): (old, newLine(before: index, in: edits))
                }
            }
            current.append(edit)
        }
        if let begun = start { hunks.append(Hunk(oldStart: begun.old, newStart: begun.new, lines: current)) }
        return hunks
    }

    /// The line in the old text where an addition at `index` goes: after the last old line before it.
    private static func oldLine(before index: Int, in edits: [Line]) -> Int {
        for edit in edits[..<index].reversed() {
            switch edit {
            case .same(_, let old, _), .removed(_, let old): return old + 1
            case .added: continue
            }
        }
        return 1
    }

    private static func newLine(before index: Int, in edits: [Line]) -> Int {
        for edit in edits[..<index].reversed() {
            switch edit {
            case .same(_, _, let new), .added(_, let new): return new + 1
            case .removed: continue
            }
        }
        return 1
    }

    /// The most differences searched for. Past it, or when the task is cancelled, the middle of
    /// the two texts is shown as all its old lines going and all its new ones coming: right, but
    /// not the fewest changes. Memory grows with its square.
    static let maxEdits = 2_000

    /// Every line of both texts in order: kept, removed or added. Lines are numbered from 1.
    static func script(_ a: [String], _ b: [String], maxEdits: Int = maxEdits) -> [Line] {
        // What both start and end with needs no search.
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let x = Array(a[prefix..<(a.count - suffix)]), y = Array(b[prefix..<(b.count - suffix)])

        var lines: [Line] = (0..<prefix).map { .same(a[$0], old: $0 + 1, new: $0 + 1) }
        let steps = middle(x, y, maxEdits: maxEdits)
            ?? (0..<x.count).map { Step.delete($0) } + (0..<y.count).map { Step.insert($0) }
        for step in steps {
            switch step {
            case .same(let i, let j): lines.append(.same(x[i], old: prefix + i + 1, new: prefix + j + 1))
            case .delete(let i): lines.append(.removed(x[i], old: prefix + i + 1))
            case .insert(let j): lines.append(.added(y[j], new: prefix + j + 1))
            }
        }
        for k in 0..<suffix {
            let i = a.count - suffix + k, j = b.count - suffix + k
            lines.append(.same(a[i], old: i + 1, new: j + 1))
        }
        return lines
    }

    private enum Step { case same(Int, Int), delete(Int), insert(Int) }

    /// Myers' greedy search for the shortest edit script, walked back through its trace. Each
    /// round keeps only the diagonals it reached, so the trace grows with the square of the
    /// differences, not with the length of the texts. Nil past `maxEdits` or when cancelled.
    private static func middle(_ x: [String], _ y: [String], maxEdits: Int) -> [Step]? {
        let n = x.count, m = y.count
        if n == 0 { return (0..<m).map { .insert($0) } }
        if m == 0 { return (0..<n).map { .delete($0) } }
        let max = n + m, offset = max
        var v = Array(repeating: 0, count: 2 * max + 2)
        // trace[d] holds v as it was before round d, for diagonals -d...d, at index k + d.
        var trace: [[Int]] = []
        var last = -1
        search: for d in 0...max {
            if d > maxEdits || (d % 64 == 0 && Task.isCancelled) { return nil }
            trace.append(Array(v[(offset - d)...(offset + d)]))
            for k in stride(from: -d, through: d, by: 2) {
                var i = k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) ? v[offset + k + 1] : v[offset + k - 1] + 1
                var j = i - k
                while i < n, j < m, x[i] == y[j] { i += 1; j += 1 }
                v[offset + k] = i
                if i >= n, j >= m { last = d; break search }
            }
        }
        // Back from the end, one difference at a time.
        var steps: [Step] = []
        var i = n, j = m
        for d in stride(from: last, through: 0, by: -1) {
            let row = trace[d]
            func at(_ k: Int) -> Int { row[k + d] }
            let k = i - j
            let down = k == -d || (k != d && at(k - 1) < at(k + 1))
            let previousK = down ? k + 1 : k - 1
            let previousI = d == 0 ? 0 : at(previousK), previousJ = previousI - previousK
            while i > previousI, j > previousJ { i -= 1; j -= 1; steps.append(.same(i, j)) }
            if d > 0 {
                if down { j -= 1; steps.append(.insert(j)) } else { i -= 1; steps.append(.delete(i)) }
            }
        }
        return steps.reversed()
    }
}
