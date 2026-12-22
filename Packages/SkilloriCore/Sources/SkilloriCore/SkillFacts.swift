import Foundation

/// Text from the internet, or from a file, made fit to show in Skillori's own window: one line,
/// no hidden characters, no piles of accents, and cut with an ellipsis.
public enum ShownText {
    public static func clean(_ text: String, limit: Int) -> String {
        let (seen, isCut) = visible(text, limit: limit * 8 + 64)
        let plain = seen.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return plain.count > limit || isCut ? plain.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : plain
    }

    /// Text in quotation marks that it can't end by itself, so it never passes for Skillori's own words.
    public static func quoted(_ text: String, limit: Int) -> String {
        "“" + String(clean(text, limit: limit).map { "“”„‟\"＂〝〞〟".contains($0) ? "'" : $0 }) + "”"
    }

    /// The text without hidden characters and piles of accents, line breaks kept. Hidden ones
    /// don't count towards `limit`, or a row of them could hide what follows; `isCut` is whether
    /// anything was left unread.
    static func visible(_ text: String, limit: Int) -> (text: String, isCut: Bool) {
        var kept = String.UnicodeScalarView()
        var marks = 0, count = 0, looked = 0
        for scalar in text.unicodeScalars {
            looked += 1
            guard count < limit, looked <= 200_000 else { return (String(kept), true) }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                marks = 0
                if scalar == "\n" || scalar == "\r" { kept.append(scalar); count += 1; continue }
                if kept.last != " " { kept.append(" "); count += 1 }
            case .nonspacingMark, .enclosingMark:
                marks += 1
                if marks <= 4 { kept.append(scalar); count += 1 }
            default: kept.append(scalar); marks = 0; count += 1
            }
        }
        return (String(kept), false)
    }
}

/// A commit's message as its author wrote it, made ready to read: the wrapped lines joined, and
/// what is there for tools taken out. Nothing is reworded. The text comes from the internet, so
/// it is only ever shown as plain text.
public struct CommitNote: Sendable, Equatable {
    /// What the author marked it as, with the first word of the title: `fix: …`, `feat(x): …`.
    public enum Kind: Sendable, Equatable { case new, fix, docs, upkeep }

    /// One piece of the text under the title.
    public enum Part: Sendable, Equatable {
        case paragraph(String)
        case point(String)
    }

    public let kind: Kind?
    /// Marked with `!`: something that worked before may not any more.
    public let isBreaking: Bool
    /// Empty when the author wrote nothing.
    public let title: String
    public let parts: [Part]
    /// The message has more than is kept here.
    public let isCut: Bool
    /// Marked as a release, a build or the like, with nothing more said about it.
    public var isUpkeep: Bool { kind == .upkeep && parts.isEmpty && !isBreaking }

    static let maxParts = 12, maxTitle = 200, maxPart = 600
    /// The most of a message that is looked at: anyone can write anything in one.
    static let maxScalars = 20_000, maxLines = 400, maxLine = 1_000

    /// `skill` is the skill's name or folder, which a title may start with: `find-references: …`.
    public init(message: String, skill: String) {
        let looked = ShownText.visible(message, limit: Self.maxScalars)
        var isCut = looked.isCut
        var lines = looked.text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
            if line.count > Self.maxLine { isCut = true }
            return line.prefix(Self.maxLine).trimmingCharacters(in: .whitespaces)
        }
        if lines.count > Self.maxLines { isCut = true; lines.removeLast(lines.count - Self.maxLines) }
        lines = Array(lines.drop(while: \.isEmpty))
        let subject = ShownText.clean(lines.first ?? "", limit: Self.maxTitle)
        var heading = Self.heading(subject, skill: skill)
        let found = Self.parts(Self.withoutTrailers(Array(lines.dropFirst())))
        if found.isCut { isCut = true }
        var parts = found.parts.filter { part in
            // A squashed pull request lists its commits, and the first is often the title again.
            let text = Self.text(part)
            return text != subject && Self.heading(text, skill: skill).title != heading.title
        }
        // GitHub's own words for a merge; what the author called it comes under them.
        if subject.hasPrefix("Merge pull request ") || subject.hasPrefix("Merge branch ") {
            if subject.hasPrefix("Merge pull"), case .paragraph(let own)? = parts.first {
                heading = Self.heading(own, skill: skill)
                parts.removeFirst()
            } else {
                heading.kind = .upkeep
            }
        }
        (kind, isBreaking, title) = (heading.kind, heading.isBreaking, heading.title)
        self.parts = Array(parts.prefix(Self.maxParts))
        self.isCut = isCut || parts.count > Self.maxParts
    }

    private static func text(_ part: Part) -> String {
        switch part {
        case .paragraph(let text), .point(let text): text
        }
    }

    // MARK: The title

    private static func heading(_ subject: String, skill: String) -> (kind: Kind?, isBreaking: Bool, title: String) {
        var text = Substring(subject)
        var kind: Kind?, isBreaking = false, isShortened = false
        if let match = text.firstMatch(of: /^([A-Za-z]{1,12})(?:\(([^()]{0,80})\))?(!?):\s+/) {
            let known: Kind? = switch match.output.1.lowercased() {
            case "feat", "feature": .new
            case "fix", "bugfix", "hotfix": .fix
            case "docs", "doc": .docs
            case "chore", "ci", "build", "test", "tests", "style", "release": .upkeep
            default: nil
            }
            if let known {
                kind = known
                isBreaking = match.output.3 == "!"
                // What it is about stays, unless that is the skill itself.
                let scope = match.output.2.map(String.init) ?? ""
                let rest = text[match.range.upperBound...]
                if scope.isEmpty || scope.lowercased() == skill.lowercased() {
                    text = rest
                    isShortened = true
                } else {
                    text = Substring(scope + ": " + rest)
                }
            }
        }
        if let colon = text.firstIndex(of: ":"), text[..<colon].lowercased() == skill.lowercased() {
            text = text[text.index(after: colon)...]
            isShortened = true
        }
        // The number of the pull request, and an emoji set before the words.
        if text.last == ")", let open = text.lastIndex(of: "("), text[open...].dropFirst().first == "#",
           text[open...].dropFirst(2).dropLast().allSatisfy(\.isNumber), text[open...].count > 3 {
            text = text[..<open]
        }
        var words = text.trimmingCharacters(in: .whitespaces)
        let plain = String(words.drop { $0.isWhitespace || $0.unicodeScalars.first?.properties.isEmojiPresentation == true })
        if !plain.isEmpty { words = plain }
        guard !words.isEmpty else { return (kind, isBreaking, subject) }
        // A word that lost what stood before it now starts the sentence. Names such as iOS or npm: keep their letters.
        let first = words.prefix { !$0.isWhitespace }
        if isShortened, first.allSatisfy({ $0.isLowercase || $0 == "," || $0 == "-" }) { words = words.prefix(1).uppercased() + words.dropFirst() }
        return (kind, isBreaking, words)
    }

    // MARK: The text under it

    private static func parts(_ lines: [String]) -> (parts: [Part], isCut: Bool) {
        var parts: [Part] = []
        var isOpen = false, isCode = false
        func isRule(_ line: String) -> Bool { line.count > 2 && line.allSatisfy { $0 == "-" || $0 == "=" || $0 == "*" } }
        for line in lines {
            // A fence, not a line with its code on it.
            if line.hasPrefix("~~~") || (line.hasPrefix("```") && !line.drop { $0 == "`" }.contains("`")) { isCode.toggle(); isOpen = false; continue }
            if line.isEmpty || (!isCode && isRule(line)) { isOpen = false; continue }
            // Lines of code stand on their own.
            if isCode { parts.append(.paragraph(line)); continue }
            if let point = point(line) {
                parts.append(.point(point))
                isOpen = true
            } else if isOpen, let last = parts.last {
                switch last {
                case .point(let start): parts[parts.count - 1] = .point(start + " " + line)
                case .paragraph(let start): parts[parts.count - 1] = .paragraph(start + " " + line)
                }
            } else {
                parts.append(.paragraph(line))
                isOpen = true
            }
        }
        var isCut = false
        let clean = parts.compactMap { part -> Part? in
            let plain = ShownText.clean(text(part), limit: maxPart)
            if plain.hasSuffix("…"), !text(part).hasSuffix("…") { isCut = true }
            guard !plain.isEmpty else { return nil }
            if case .point = part { return .point(plain) }
            return .paragraph(plain)
        }
        return (clean, isCut)
    }

    /// The text of a list's line, without its mark; a number stays, since the text may refer to it.
    private static func point(_ line: String) -> String? {
        if let mark = line.first, "-*•+".contains(mark), line.dropFirst().first == " " { return String(line.dropFirst(2)) }
        let number = line.prefix { $0.isNumber }
        let rest = line.dropFirst(number.count)
        guard (1...2).contains(number.count), rest.first == "." || rest.first == ")", rest.dropFirst().first == " " else { return nil }
        return line
    }

    /// The lines without those for tools: who else wrote it wherever that stands, and the others
    /// only as a block of their own at the end, so a sentence is never cut in two.
    private static func withoutTrailers(_ lines: [String]) -> [String] {
        var kept = lines.filter { line in
            let lower = line.lowercased()
            return !((lower.hasPrefix("co-authored-by:") || lower.hasPrefix("signed-off-by:")) && line.contains("<") && line.hasSuffix(">"))
        }
        while true {
            while kept.last?.isEmpty == true { kept.removeLast() }
            guard !kept.isEmpty else { return kept }
            let start = (kept.lastIndex(where: \.isEmpty) ?? -1) + 1
            guard kept[start...].allSatisfy(isTrailer) else { return kept }
            kept.removeSubrange(start...)
        }
    }

    private static func isTrailer(_ line: String) -> Bool {
        let lower = line.lowercased()
        if ["co-authored-by:", "signed-off-by:", "reviewed-by:", "acked-by:", "tested-by:", "reported-by:", "approved-by:", "change-id:",
            "claude-session:"].contains(where: lower.hasPrefix) { return true }
        // Signed by a tool, perhaps after an emoji. In a list it is something the author says.
        let words = lower.drop { !$0.isLetter }
        if point(line) == nil, words.hasPrefix("generated with [") || words.hasPrefix("generated by [") { return true }
        // An issue's number or address alone.
        let pair = lower.split(whereSeparator: \.isWhitespace)
        guard pair.count == 2, ["ref", "refs", "close", "closes", "fix", "fixes", "resolves"].contains(pair[0].trimmingCharacters(in: [":"])) else { return false }
        return pair[1].hasPrefix("#") || pair[1].hasPrefix("https://")
    }
}

/// What differs between two versions of a skill, told from the files alone. Each fact is
/// something the files show. What they leave out, such as whether a change is safe, isn't said.
public struct SkillFacts: Sendable, Equatable {
    public struct Change<Value: Sendable & Equatable>: Sendable, Equatable {
        public let before: Value
        public let after: Value
    }
    /// A setting at the top of `SKILL.md`, such as which tools the skill may use; nil where it isn't set.
    public struct Setting: Sendable, Equatable {
        public let name: String
        public let before: String?
        public let after: String?
    }

    /// When an agent uses the skill: the description in `SKILL.md`, where it differs.
    public var description: Change<String>?
    /// The other settings that differ, by name.
    public var settings: [Setting] = []
    /// The part above the instructions differs in some way, and in some way the settings here don't tell.
    public var topDiffers = false
    public var topDiffersOtherwise = false
    /// Words in the instructions, without the settings, where they differ.
    public var words: Change<Int>?
    /// Headings only the newer or only the older instructions have.
    public var newSections: [String] = []
    public var goneSections: [String] = []
    /// Addresses in the newer files that no file in the older skill mentions.
    public var newHosts: [String] = []
    /// There may be such addresses, but not every older file could be searched.
    public var hostsUnknown = false
    /// The source's `SKILL.md`, or this Mac's, differs but could not be read.
    public var missesSource = false
    public var missesLocal = false
    /// Files that differ and weren't read, so what is in them isn't known.
    public var unread = 0

    public init() {}

    /// `before` and `after` are the two versions of `SKILL.md`; nil for one that wasn't read.
    /// `newTexts` are the newer versions of the files that differ, and `knownNames` every word in
    /// the older skill that could be an address; nil when a file there couldn't be searched.
    public init(before: String?, after: String?, newTexts: [String], knownNames: Set<String>?) {
        if let before, let after {
            let (old, new) = (Self.split(before), Self.split(after))
            topDiffers = old.top != new.top
            if topDiffers { readTop(before, after, Self.settings(old.top), Self.settings(new.top)) }
            if old.body != new.body { words = Change(before: Self.wordCount(old.body), after: Self.wordCount(new.body)) }
            let (here, there) = (Self.sections(old.body), Self.sections(new.body))
            let (known, kept) = (Set(here), Set(there))
            newSections = there.filter { !known.contains($0) }
            goneSections = here.filter { !kept.contains($0) }
        }
        let named = newTexts.reduce(into: Set<String>()) { $0.formUnion(Self.hosts(in: $1)) }
        if let knownNames {
            newHosts = named.filter { !knownNames.contains($0) && !knownNames.contains("www." + $0) }.sorted()
        } else {
            hostsUnknown = !named.isEmpty
        }
    }

    private mutating func readTop(_ before: String, _ after: String, _ old: [String: String], _ new: [String: String]) {
        func shown(_ text: String?, _ limit: Int) -> String { ShownText.clean(text ?? "", limit: limit) }
        // Compared whole; where only a part past the cut or a hidden character differs, that is said instead.
        let (was, now) = (SkillFrontmatter.parse(before).description, SkillFrontmatter.parse(after).description)
        if shown(was, 1_200) != shown(now, 1_200) { description = Change(before: shown(was, 1_200), after: shown(now, 1_200)) }
        var isTold = false
        for name in Set(old.keys).union(new.keys).sorted() where old[name] != new[name] {
            guard !name.isEmpty, name.count <= 40, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
                topDiffersOtherwise = true
                continue
            }
            if name == "description" {
                if description != nil { isTold = true; continue }
                // Written in another way, with the same words.
                if was == now { topDiffersOtherwise = true; continue }
            }
            isTold = true
            settings.append(Setting(name: name, before: old[name], after: new[name]))
        }
        if !isTold { topDiffersOtherwise = true }
    }

    /// The settings at the top as they are written, by name: each with every line that belongs to
    /// it, also lists that aren't indented. What belongs to none is under the empty name. Unlike
    /// `SkillFrontmatter`, nothing is left out, so no difference goes unseen.
    static func settings(_ top: String) -> [String: String] {
        var settings: [String: [String]] = [:]
        var name = ""
        for line in top.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text == "---" { continue }
            if let first = line.first, !first.isWhitespace, first != "-", first != "#", let colon = line.firstIndex(of: ":") {
                name = unquoted(line[..<colon].trimmingCharacters(in: .whitespaces))
                let value = unquoted(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
                settings[name, default: []] += value.isEmpty ? [] : [value]
            } else {
                settings[text.hasPrefix("#") ? "" : name, default: []].append(text)
            }
        }
        return settings.mapValues { $0.joined(separator: " ") }
    }

    private static func unquoted(_ text: String) -> String {
        guard text.count > 1, let mark = text.first, mark == "\"" || mark == "'", text.last == mark else { return text }
        return String(text.dropFirst().dropLast())
    }

    /// How much longer the instructions are, in whole percent; negative when shorter. Nil when
    /// they are about as long, or there was nothing to compare with.
    public var lengthChange: Int? {
        guard let words, words.before > 0 else { return nil }
        let percent = Int((Double(words.after - words.before) / Double(words.before) * 100).rounded())
        return percent == 0 ? nil : percent
    }

    /// The settings at the top, and the text after them.
    static func split(_ text: String) -> (top: String, body: String) {
        // An invisible mark at the start is no part of either.
        let text = text.unicodeScalars.first == "\u{FEFF}" ? String(text.unicodeScalars.dropFirst()) : text
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return ("", lines.joined(separator: "\n"))
        }
        return (lines[...end].joined(separator: "\n"), lines[(end + 1)...].joined(separator: "\n"))
    }

    /// Words as the language has them: Chinese and Japanese put no spaces between theirs.
    static func wordCount(_ text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in count += 1 }
        return count
    }

    /// The headings, in order and without their numbers: a section that moved is not a new one.
    static func sections(_ body: String) -> [String] {
        var sections: [String] = []
        var seen = Set<String>()
        var fence: (mark: Character, length: Int)?
        for line in body.split(whereSeparator: \.isNewline) {
            // A heading or a fence is short, and a line can be a megabyte.
            let text = line.prefix(300).trimmingCharacters(in: .whitespaces)
            if let mark = text.first, mark == "`" || mark == "~" {
                let length = text.prefix { $0 == mark }.count, rest = text.dropFirst(length)
                if let open = fence {
                    if mark == open.mark, length >= open.length, rest.isEmpty { fence = nil }
                    continue
                } else if length >= 3, mark == "~" || !rest.contains("`") {
                    fence = (mark, length)
                    continue
                }
            }
            guard fence == nil, text.first == "#" else { continue }
            let level = text.prefix { $0 == "#" }.count
            var title = text.dropFirst(level)
            guard level <= 6, title.first?.isWhitespace == true else { continue }
            title = title.drop(while: \.isWhitespace)
            let number = title.prefix { $0.isNumber }
            if !number.isEmpty, number.count < 4, let mark = title.dropFirst(number.count).first, ".):".contains(mark),
               title.dropFirst(number.count + 1).first?.isWhitespace == true { title = title.dropFirst(number.count + 2) }
            while let last = title.last, last == "#" || last.isWhitespace { title = title.dropLast() }
            let clean = ShownText.clean(String(title), limit: 80)
            if !clean.isEmpty, seen.insert(clean).inserted { sections.append(clean) }
        }
        return sections
    }

    // MARK: Web addresses

    /// The hosts of the web addresses in a text, without `www.`, those kept for examples, and
    /// this Mac and its own network.
    public static func hosts(in text: String) -> Set<String> {
        var hosts = Set<String>()
        for match in text.matches(of: /https?:\/\/([^\s\/?#\\"'`<>]{1,300})/.ignoresCase()) {
            // What stands before an @ is a name to sign in with, whatever it looks like.
            let place = (match.output.1.split(separator: "@", omittingEmptySubsequences: false).last ?? "").lowercased()
            let run = place.prefix { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }
            // Part of the name is filled in when it is used, so what it is can't be told.
            if let next = place.dropFirst(run.count).first, "${%*[".contains(next) { continue }
            var parts = run.split(separator: ".").map(String.init)
            // Chinese and Japanese go on right after an address, without a space.
            if let top = parts.last, top.first?.isASCII == true { parts[parts.count - 1] = String(top.prefix(while: \.isASCII)) }
            var host = parts.joined(separator: ".").trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
            if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
            parts = host.split(separator: ".").map(String.init)
            guard parts.count > 1, let top = parts.last, !["example", "test", "invalid", "localhost", "local"].contains(top),
                  parts[parts.count - 2] != "example", !isOwnNetwork(parts) else { continue }
            // The names of XML's own formats, which look like addresses and are never opened.
            let rest = text[match.range.upperBound...]
            if host == "w3.org", rest.hasPrefix("/1999/") || rest.hasPrefix("/2000/") { continue }
            hosts.insert(host)
        }
        return hosts
    }

    private static func isOwnNetwork(_ parts: [String]) -> Bool {
        let numbers = parts.compactMap { Int($0) }
        guard parts.count == 4, numbers.count == 4 else { return false }
        return [0, 10, 127].contains(numbers[0]) || (numbers[0] == 192 && numbers[1] == 168) || (numbers[0] == 169 && numbers[1] == 254)
            || (numbers[0] == 172 && (16...31).contains(numbers[1]))
    }

    /// Every word in a text that could be the name of a host, with or without `https://`.
    static func names(in text: String) -> Set<String> {
        var names = Set<String>()
        for word in text.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }) where word.contains(".") {
            names.insert(word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".-_")))
        }
        return names
    }

    /// Files with no text in them.
    private static let wordless: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "avif", "ico", "icns", "heic", "woff", "woff2", "ttf", "otf",
                                                "zip", "gz", "tgz", "pdf", "mp3", "mp4", "mov", "webm", "wav"]
    public static func isWordless(_ path: String) -> Bool { wordless.contains((path as NSString).pathExtension.lowercased()) }

    /// Every such word in a skill's folder; nil when a file there couldn't be searched.
    static func names(inFolder folder: URL) -> Set<String>? {
        guard let entries = try? GitTreeHash.hashDirectory(at: folder).entries else { return nil }
        var names = Set<String>()
        for entry in entries where (entry.kind == .file || entry.kind == .executable) && !isWordless(entry.path) {
            guard entry.size <= FileDiff.maxBytes, let data = FileManager.default.contents(atPath: folder.appendingPathComponent(entry.path).path),
                  !data.contains(0) else { return nil }
            names.formUnion(self.names(in: String(decoding: data, as: UTF8.self)))
        }
        return names
    }
}

extension SkillFacts {
    /// The files whose newer version there is something to read in, the instructions first.
    public static func readable(_ changes: [FileChange]) -> [FileChange] {
        let files = changes.filter { $0.kind != .removed && !$0.modeOnly && $0.upstreamMode != "120000" && !isWordless($0.path) }
        return files.filter { $0.path == "SKILL.md" } + files.filter { $0.path != "SKILL.md" }
    }

    /// Reads the skill in `folder` against the newer files in `answers`, by path.
    public init(changes: [FileChange], answers: [String: Data], folder: URL) {
        var texts: [String: String] = [:]
        for (path, data) in answers where data.count <= FileDiff.maxBytes && !data.contains(0) { texts[path] = String(decoding: data, as: UTF8.self) }
        let readable = Self.readable(changes), after = texts["SKILL.md"]
        let before = after == nil ? nil : FileManager.default.contents(atPath: folder.appendingPathComponent("SKILL.md").path)
            .map { String(decoding: $0, as: UTF8.self) }
        self.init(before: before, after: after, newTexts: Array(texts.values), knownNames: Self.names(inFolder: folder))
        let instructions = readable.first { $0.path == "SKILL.md" }
        missesSource = instructions != nil && after == nil
        missesLocal = instructions?.kind == .changed && after != nil && before == nil
        unread = readable.count { $0.path != "SKILL.md" && texts[$0.path] == nil }
    }

    /// Each fact in a sentence: of an update, or of a copy against its source. Only what was
    /// seen: a file that wasn't read is said to be so. What the files themselves say is in quotation marks.
    public func sentences(for changes: [FileChange], isUpdate: Bool) -> [String] {
        var lines = instructionSentences(changes.first { $0.path == "SKILL.md" }, isUpdate: isUpdate)
        if !newSections.isEmpty { lines.append((isUpdate ? "New sections: " : "Sections only at the source: ") + Self.quoted(newSections)) }
        if !goneSections.isEmpty { lines.append((isUpdate ? "Sections that go away: " : "Sections only in your copy: ") + Self.quoted(goneSections)) }

        let others = changes.filter { $0.path != "SKILL.md" }
        func add(_ words: String, _ files: [FileChange]) {
            if !files.isEmpty { lines.append("\(words): " + Self.quoted(files.map(\.path))) }
        }
        let added = others.filter { $0.kind == .added }, removed = others.filter { $0.kind == .removed }, changed = others.filter { $0.kind == .changed }
        if isUpdate {
            func stops(_ file: FileChange) -> Bool { file.runnable && !file.runsAfter }
            add("New, and can run", added.filter(\.runsAfter))
            add("New", added.filter { !$0.runsAfter })
            add("Goes away", removed)
            add("Changes, and can run", changed.filter(\.runsAfter))
            add("Changes, and can no longer run", changed.filter(stops))
            add("Changes", changed.filter { !$0.runsAfter && !stops($0) })
        } else {
            add("Only at the source, and can run", added.filter(\.runnable))
            add("Only at the source", added.filter { !$0.runnable })
            add("Only in your copy, and can run", removed.filter(\.runnable))
            add("Only in your copy", removed.filter { !$0.runnable })
            add("Differs, and can run here or at the source", changed.filter(\.runnable))
            add("Differs", changed.filter { !$0.runnable })
        }
        if !newHosts.isEmpty {
            lines.append((isUpdate ? "Names web addresses your copy doesn’t: " : "Web addresses only the source names: ") + Self.quoted(newHosts))
        } else if hostsUnknown {
            lines.append("Web addresses weren’t compared: a file in your copy can’t be searched.")
        }
        if unread > 0 { lines.append(unread == 1 ? "One file couldn’t be read as text for this summary." : "\(unread) files weren’t read for this summary.") }
        return lines
    }

    /// Always at least one sentence, so a change to what the agent is told never goes unsaid.
    private func instructionSentences(_ change: FileChange?, isUpdate: Bool) -> [String] {
        guard let change, !change.modeOnly else { return ["The instructions in SKILL.md stay the same."].map { isUpdate ? $0 : "The instructions in SKILL.md are the same." } }
        if change.kind == .removed { return [isUpdate ? "SKILL.md, the instructions, goes away." : "SKILL.md, the instructions, is only in your copy."] }
        if change.upstreamMode == "120000" { return ["At the source, SKILL.md is a link to another file, which Skillori doesn’t follow."] }
        if missesSource { return ["The instructions differ, but Skillori couldn’t read the source’s SKILL.md now."] }
        if change.kind == .added { return [isUpdate ? "SKILL.md, the instructions, is new: your copy has none." : "SKILL.md, the instructions, is only at the source."] }
        if missesLocal { return ["The instructions differ, but Skillori couldn’t read SKILL.md in your copy."] }

        var lines: [String] = []
        if let words {
            let size = "\(words.before.formatted()) → \(words.after.formatted()) words"
            if let percent = lengthChange {
                lines.append("The instructions \(isUpdate ? "get" : "at the source are") \(abs(percent))% \(percent > 0 ? "longer" : "shorter") (\(size)).")
            } else if words.before == 0, words.after > 0 {
                lines.append("Your copy has no instructions under its settings; the source has \(words.after.formatted()) words.")
            } else {
                lines.append("The instructions \(isUpdate ? "change" : "differ") but are about as long (\(size)).")
            }
        } else if topDiffers {
            lines.append("In SKILL.md only the settings at the top \(isUpdate ? "change" : "differ"), not the instructions.")
        }
        func quoted(_ value: String) -> String { value.isEmpty ? "nothing" : ShownText.quoted(value, limit: 120) }
        for setting in settings.prefix(8) {
            let values = switch (setting.before, setting.after) {
            // A long value may differ only past where it is cut.
            case (let before?, let after?) where quoted(before) != quoted(after): "\(quoted(before)) → \(quoted(after))"
            case (_?, _?): isUpdate ? "changes" : "differs"
            case (nil, let after?): (isUpdate ? "new, " : "only at the source, ") + quoted(after)
            case (let before?, nil): (isUpdate ? "goes away, was " : "only in your copy, ") + quoted(before)
            case (nil, nil): ""
            }
            lines.append("The setting \(setting.name): \(values)")
        }
        if settings.count > 8 { lines.append("\(settings.count - 8) more settings differ.") }
        if topDiffersOtherwise { lines.append("Something else at the top of SKILL.md differs. The lines show it.") }
        return lines.isEmpty ? ["SKILL.md differs in ways not described here. The lines show them."] : lines
    }

    private static func quoted(_ names: [String]) -> String {
        let shown = names.prefix(names.count > 6 ? 5 : 6).map { ShownText.quoted($0, limit: 120) }.joined(separator: ", ")
        return names.count > 6 ? shown + " and \(names.count - 5) more" : shown
    }
}

extension FileChange {
    /// Names `npx skills` leaves out when it installs: an update never brings them.
    private static let leftOut: Set<String> = ["metadata.json", "__pycache__", "__pypackages__"]
    public var isLeftOutByInstaller: Bool { kind == .added && path.split(separator: "/").contains { Self.leftOut.contains(String($0)) } }
}
