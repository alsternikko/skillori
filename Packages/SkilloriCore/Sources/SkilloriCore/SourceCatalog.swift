import Foundation

/// A skill a source has, told from its list of files: where it lives, and what its `SKILL.md`
/// says once that has been read.
public struct OfferedSkill: Codable, Hashable, Sendable, Identifiable {
    /// The folder inside the source; empty when the repository itself is the skill.
    public let subpath: String
    /// The folder's name, or the repository's for a skill at its top.
    public let folderName: String
    /// The git blob id of its `SKILL.md`: the same id is the same text.
    public let fileID: String
    /// What its `SKILL.md` says. Nil until it has been read.
    public var detail: Detail?

    public var id: String { subpath }
    public var title: String { detail?.name ?? Detail.clean(folderName, limit: 80) }
    /// The folder the installer gives it, which follows its name in `SKILL.md`.
    public var installName: String { detail?.installName ?? Adoption.installName(folderName) }

    /// Whether this is the `SKILL.md` the source's list names, and not one from before or after it.
    public func isItsFile(_ data: Data) -> Bool { GitTreeHash.objectID(type: "blob", body: data).hex == fileID }

    /// The parts of a source's `SKILL.md` that are shown before it is added. Untrusted text: it is
    /// only ever displayed, with line breaks and control characters taken out and cut to size.
    public struct Detail: Codable, Hashable, Sendable {
        public let name: String
        /// From the whole name, which `name` may show only the start of.
        public let installName: String
        public let summary: String
        /// Marked `internal` by its author, or without the name and description the installer
        /// asks for. The installer does not offer such a skill, so neither does Skillori.
        public let isHidden: Bool
        /// Whether the installer finds the skill by `installName`. It doesn't when the name has
        /// other signs in it than letters, digits, spaces, dots and dashes.
        public let isFoundByName: Bool

        public init(name: String, summary: String, isHidden: Bool = false) {
            self.init(name: name, fullName: name, summary: summary, isHidden: isHidden)
        }

        private init(name: String, fullName: String, summary: String, isHidden: Bool) {
            self.name = name
            installName = Adoption.installName(fullName)
            isFoundByName = Adoption.lookupName(fullName) == Adoption.lookupName(installName)
            self.summary = summary
            self.isHidden = isHidden
        }

        public init(skillFile data: Data, folderName: String) {
            let text = SkillFrontmatter.parse(String(decoding: data.prefix(SkillFrontmatter.maxBytes), as: UTF8.self))
            let name = Self.clean(text.name ?? "", limit: 80), summary = Self.clean(text.description ?? "", limit: 600)
            let marked = (text.fields["metadata"] ?? "").range(of: #"\binternal:\s*true\b"#, options: .regularExpression) != nil
            self.init(name: name.isEmpty ? folderName : name, fullName: text.name ?? folderName,
                      summary: summary, isHidden: marked || name.isEmpty || summary.isEmpty)
        }

        static func clean(_ text: String, limit: Int) -> String {
            let plain = String(text.unicodeScalars.map { scalar -> Character in
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator: " "
                default: Character(scalar)
                }
            })
            return String(plain.split(separator: " ").joined(separator: " ").prefix(limit))
        }
    }

    public init(subpath: String, folderName: String, fileID: String, detail: Detail? = nil) {
        self.subpath = subpath
        self.folderName = folderName
        self.fileID = fileID
        self.detail = detail
    }
}

public enum SkillListing {
    /// The skills the installer would list for a source, in its order. Follows `discoverSkills`
    /// in `npx skills` 1.7.6: a skill at the top is the whole source; otherwise the folders made
    /// for skills are looked in, and only when they hold none, the rest of the repository.
    ///
    /// Stricter in one way: skills in an agent's own folder (`.claude/skills`) count only when
    /// the source has none elsewhere. Next to a `skills` folder they are usually what the
    /// authors use themselves, or copies of the same skills for other agents.
    ///
    /// And it misses some: folders that only a plugin manifest in the source points out are not
    /// looked in when there is a `skills` folder too, since the manifest is another question.
    public static func skills(in tree: SourceTree, of source: UpstreamSource) -> [OfferedSkill] { list(tree, of: source).skills }

    /// Where a source keeps its skills. When that changes, what was there all along comes into view.
    enum Place: String, Codable { case top, shared, agents, elsewhere }

    static func list(_ tree: SourceTree, of source: UpstreamSource) -> (skills: [OfferedSkill], place: Place) {
        let folders = tree.skillFolders
        func offered(_ folder: String) -> OfferedSkill? {
            guard let file = tree.files[folder.isEmpty ? "SKILL.md" : folder + "/SKILL.md"] else { return nil }
            return OfferedSkill(subpath: folder, folderName: folder.isEmpty ? source.repository : (folder as NSString).lastPathComponent,
                                fileID: file.id)
        }
        if folders.contains("") { return ([offered("")].compactMap { $0 }, .top) }
        let all = Set(folders)
        var place = Place.shared
        var found = search(containers: shared, in: folders, all: all)
        if found.isEmpty { (found, place) = (search(containers: agents, in: folders, all: all), .agents) }
        if found.isEmpty {
            place = .elsewhere
            found = folders.filter { folder in
                let parts = folder.split(separator: "/")
                return parts.count <= 5 && !parts.contains { skipped.contains(String($0)) }
            }
        }
        // The same skill for several agents is one skill. Elsewhere two folders can share a name
        // and be different skills, such as `react/setup` and `vue/setup`; only copies are dropped.
        var seen = Set<String>()
        let skills = found.compactMap(offered).filter { skill in
            let name = skill.folderName.lowercased()
            return seen.insert(place == .agents ? name : name + "/" + skill.fileID).inserted
        }
        return (skills, place)
    }

    private static func search(containers: [String], in folders: [String], all: Set<String>) -> [String] {
        var found: [String] = []
        for container in containers {
            let prefix = container.isEmpty ? "" : container + "/"
            for folder in folders where folder.hasPrefix(prefix) && !found.contains(folder) {
                let parts = folder.dropFirst(prefix.count).split(separator: "/").map(String.init)
                // One level down from the top, and up to three in a folder made for skills.
                guard !parts.isEmpty, parts.count <= (container.isEmpty ? 1 : 3) else { continue }
                if parts.count > 1 {
                    guard !parts.contains(where: skipped.contains) else { continue }
                    // A skill inside another skill's folder is part of that one.
                    let inside = (1..<parts.count).contains { all.contains(prefix + parts.prefix($0).joined(separator: "/")) }
                    if inside { continue }
                }
                found.append(folder)
            }
        }
        return found
    }

    private static let shared = ["", "skills", "skills/.curated", "skills/.experimental", "skills/.system"]
    private static let agents = [
        ".agents", ".claude", ".cline", ".codebuddy", ".codex", ".commandcode", ".continue", ".factory", ".github", ".goose",
        ".grok", ".iflow", ".junie", ".kilo", ".kilocode", ".kimchi", ".kiro", ".minimax", ".mux", ".neovate", ".opencode",
        ".openhands", ".pi", ".posit/assistant", ".qoder", ".roo", ".trae", ".windsurf", ".zcode", ".zencoder",
    ].map { $0 + "/skills" }
    private static let skipped: Set<String> = ["node_modules", ".git", "dist", "build", "__pycache__"]
}

/// How much the reader hears about new skills at a source. Updates of the skills they have are
/// checked whatever this says.
public enum SourceWatch: String, Codable, CaseIterable, Sendable {
    /// A notification, and a line among the things to do.
    case notify
    /// Marked on the source's page and in the library, and nothing more.
    case quiet
    /// Not counted.
    case off

    /// What a source starts with. One the reader has most of is one they follow, and they want
    /// to hear about it; one they took a few from is a shelf they picked from, which may grow
    /// all the time with things they never asked for.
    public static func usual(have: Int, of total: Int) -> SourceWatch {
        total == 0 || min(have, total) * 2 >= total ? .notify : .quiet
    }
}

/// What Skillori knows about the skills of one source the reader has skills from: those it has
/// now, and which of them came after Skillori first looked.
///
/// The first full list is the starting point and brings no news: every skill the reader passed
/// over when they chose theirs is in it. A list GitHub cut short says nothing about what is new,
/// since what is missing from one list and there in the next may have been there all along.
///
/// What has been seen is kept as marks, hashes of the names, and that is all that is saved for a
/// repository only the reader can see: its skills are listed again by the next check.
public struct SourceCatalog: Codable, Equatable, Sendable {
    public private(set) var offered: [OfferedSkill] = []
    /// Whether `offered` is a full list. Not before the first answer, and for a private
    /// repository not until it has answered since Skillori started.
    public private(set) var isListed = false
    /// The source has only given lists that were cut short.
    public private(set) var isCutShort = false
    /// Only the reader's own GitHub sign-in can see the repository.
    public private(set) var isPrivate = false
    /// When each new skill was first seen, by its marks, until the reader adds it or passes on it.
    private var fresh: [String: Date] = [:]
    /// The marks of every skill the source has had. Nil until there has been a full list to start from.
    private var known: Set<String>?
    /// The branch the list is of, and where in it the skills were.
    private var ref: String?
    private var place: SkillListing.Place?
    /// The folders of the skills in `offered` that are new, worked out from the marks when
    /// either changes: it is asked for every time a page is drawn.
    private var newFolders: Set<String> = []
    /// How much the reader chose to hear about new skills here. Nil until they choose.
    public var watch: SourceWatch?

    public init() {}

    /// A skill is marked by its name and by its folder. One that moves keeps its name and is not
    /// new; the folder tells two with the same name apart.
    private static func marks(_ skill: OfferedSkill) -> (name: String, folder: String) {
        (mark("name:" + skill.folderName.lowercased()), mark("folder:" + skill.subpath.lowercased()))
    }

    private static func mark(_ text: String) -> String {
        String(GitTreeHash.objectID(type: "blob", body: Data(text.utf8)).hex.prefix(16))
    }

    /// Takes in the source's list as it is now.
    public mutating func take(_ tree: SourceTree, of source: UpstreamSource, isPrivate: Bool = false, at date: Date) {
        self.isPrivate = isPrivate
        // A full list from before is still the best there is.
        guard !tree.truncated else { isCutShort = !isListed; return }
        let details = Dictionary(offered.map { ($0.fileID, $0.detail) }, uniquingKeysWith: { first, _ in first })
        let list = SkillListing.list(tree, of: source)
        offered = list.skills.map { skill in
            var skill = skill
            skill.detail = details[skill.fileID] ?? nil
            return skill
        }
        // Another branch, or skills kept in another place: what comes into view was there before.
        let isSameView = source.ref == ref && list.place == place
        let names = Dictionary(grouping: offered, by: { Self.marks($0).name }).mapValues(\.count)
        var current = Set<String>()
        for skill in offered {
            let (name, folder) = Self.marks(skill)
            current.formUnion([name, folder])
            guard isSameView, let known, !known.contains(folder) else { continue }
            if !known.contains(name) || names[name]! > 1 {
                fresh[name] = fresh[name] ?? date
                fresh[folder] = date
            } else if let since = fresh[name] {
                // A new skill that moved before the reader had seen it.
                fresh[folder] = since
            }
        }
        fresh = fresh.filter { current.contains($0.key) }
        known = (known ?? []).union(current)
        (ref, place) = (source.ref, list.place)
        (isListed, isCutShort) = (true, false)
        findNew()
    }

    private mutating func findNew() {
        newFolders = fresh.isEmpty ? [] : Set(offered.filter { fresh[Self.marks($0).folder] != nil }.map(\.subpath))
    }

    /// Whether the source has a skill by this name anywhere, in its folder name or its own. A
    /// skill whose folder is gone and whose name is nowhere in a full list was taken away, not moved.
    public func offers(_ name: String) -> Bool {
        let wanted = Adoption.lookupName(name)
        return offered.contains { skill in
            Adoption.lookupName(skill.folderName) == wanted || skill.detail.map { Adoption.lookupName($0.installName) == wanted
                || Adoption.lookupName($0.name) == wanted } == true
        }
    }

    /// Whether a skill's folder at the source has a name like this one: the one contains the
    /// other, as `foo` and `foo-skill` do. Not proof of a move, but reason enough not to call it removed.
    public func resembles(_ name: String) -> Bool {
        let wanted = Adoption.lookupName(name)
        guard wanted.count >= 3 else { return false }
        return offered.contains { skill in
            let folder = Adoption.lookupName(skill.folderName)
            return folder.count >= 3 && (folder.contains(wanted) || wanted.contains(folder))
        }
    }

    public var hasNews: Bool { !newFolders.isEmpty && offered.contains { newFolders.contains($0.subpath) && $0.detail?.isHidden == false } }

    /// The new skills whose `SKILL.md` has been read, without those their authors keep out of the
    /// installer's list. One that has not been read may be one of those, so it waits.
    public var news: [OfferedSkill] { unsettled.filter { $0.detail?.isHidden == false } }

    /// Every new skill, read or not.
    public var unsettled: [OfferedSkill] { newFolders.isEmpty ? [] : offered.filter { newFolders.contains($0.subpath) } }

    /// The reader has added these, or passed on them: they are news no more.
    public mutating func settle(_ skills: some Sequence<OfferedSkill>) {
        for skill in skills { fresh[Self.marks(skill).folder] = nil }
        findNew()
        let names = Set(unsettled.map { Self.marks($0).name }), folders = Set(unsettled.map { Self.marks($0).folder })
        fresh = fresh.filter { names.contains($0.key) || folders.contains($0.key) }
    }

    public mutating func describe(_ fileID: String, as detail: OfferedSkill.Detail) {
        for index in offered.indices where offered[index].fileID == fileID { offered[index].detail = detail }
        // One that is kept out of the installer's list is nothing to tell about.
        if detail.isHidden { settle(unsettled.filter { $0.fileID == fileID }) }
    }

    #if DEBUG
    /// For tests: as if the source had not had these skills so far.
    public mutating func forget(_ folderNames: [String]) {
        for skill in offered where folderNames.contains(skill.folderName) {
            let marks = Self.marks(skill)
            known?.subtract([marks.name, marks.folder])
        }
    }
    #endif

    private enum CodingKeys: String, CodingKey { case offered, isListed, isCutShort, isPrivate, fresh, known, ref, place, watch }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        offered = try values.decode([OfferedSkill].self, forKey: .offered)
        isListed = try values.decode(Bool.self, forKey: .isListed)
        isCutShort = try values.decode(Bool.self, forKey: .isCutShort)
        isPrivate = try values.decode(Bool.self, forKey: .isPrivate)
        fresh = try values.decode([String: Date].self, forKey: .fresh)
        known = try values.decodeIfPresent(Set<String>.self, forKey: .known)
        ref = try values.decodeIfPresent(String.self, forKey: .ref)
        place = try values.decodeIfPresent(SkillListing.Place.self, forKey: .place)
        watch = try? values.decodeIfPresent(SourceWatch.self, forKey: .watch)
        findNew()
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(isPrivate ? [] : offered, forKey: .offered)
        try values.encode(isListed && !isPrivate, forKey: .isListed)
        try values.encode(isCutShort, forKey: .isCutShort)
        try values.encode(isPrivate, forKey: .isPrivate)
        try values.encode(fresh, forKey: .fresh)
        try values.encodeIfPresent(known, forKey: .known)
        try values.encodeIfPresent(ref, forKey: .ref)
        try values.encodeIfPresent(place, forKey: .place)
        try values.encodeIfPresent(watch, forKey: .watch)
    }
}

extension Adoption {
    /// Adds a skill that is not on this Mac, from its folder in a source, for these agents. Nil
    /// when a name can't be an argument, when there is no agent to add it for, or when something
    /// has the folder it would get: the installer empties that folder first.
    ///
    /// The installer is told the skill's name too. It reads `SKILL.md` for itself, and if that
    /// says another name than the one checked here, it finds no match and writes nothing.
    /// `contents` gives the names in a skills folder.
    public static func addition(of skill: OfferedSkill, from source: UpstreamSource, agents: [String], home: String,
                                contents: (String) -> [String]) -> Adoption? {
        let name = skill.installName
        guard !agents.isEmpty, skill.detail.map({ !$0.isHidden && $0.isFoundByName }) ?? true else { return nil }
        let parents = folders(of: agents, home: home)
        let wanted = looseName(name)
        guard !parents.contains(where: { contents($0).contains { looseName($0) == wanted } }) else { return nil }
        let targets = agentForFolder.filter { agents.contains($0.value) }.map { "\(home)/\($0.key)/\(name)" }
        // A skill that is the whole repository is picked by its name, the others by their folder.
        let subpath = skill.subpath.isEmpty ? nil : skill.subpath
        var plan = plan(skill: name, source: source, folders: targets, home: home, taken: [], subpath: subpath)
        plan?.namesSkill = true
        // A folder that can't be an argument must not fall back to the name: that may be another skill.
        return subpath != nil && plan?.subpath == nil ? nil : plan
    }

    /// The skills folders the installer writes to for these agents, its own shared one included.
    public static func folders(of agents: [String], home: String) -> [String] {
        Set(agentForFolder.filter { agents.contains($0.value) }.keys).union([".agents/skills"]).sorted().map { home + "/" + $0 }
    }

    /// What the installer compares when it looks a skill up by name (its `normalizeSkillName`).
    static func lookupName(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "[\\s_]+", with: "-", options: .regularExpression)
    }

    /// Every name a lookup could end up writing to the same folder as, taken wide: signs the
    /// installer cuts from the ends of a folder's name don't tell two apart.
    private static func looseName(_ name: String) -> String {
        lookupName(name).replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-."))
    }

    /// The installer's agents that at least half of these skills are installed for: where a
    /// skill from the same source is expected to go. `skills` has every folder of each skill,
    /// those of separate copies together.
    public static func usualAgents(for skills: [[String]], home: String) -> [String] {
        let base = URL(fileURLWithPath: home).resolvingSymlinksInPath().path
        var counts: [String: Int] = [:]
        for folders in skills {
            let agents = Set(folders.compactMap { folder -> String? in
                let parent = URL(fileURLWithPath: settled(folder)).deletingLastPathComponent().path
                return parent.hasPrefix(base + "/") ? agentForFolder[String(parent.dropFirst(base.count + 1))] : nil
            })
            for agent in agents { counts[agent, default: 0] += 1 }
        }
        let placed = counts.values.max() ?? 0
        let usual = counts.filter { $0.value * 2 >= skills.count }
        // Spread thin, such as one skill in each of three folders: take the most common.
        return (usual.isEmpty ? counts.filter { $0.value == placed } : usual).keys.sorted()
    }
}

public enum SourceFileAnswer: Sendable, Equatable {
    case file(Data)
    /// What came back is another version of the file than the one compared.
    case changedSince
    case unavailable
}

extension GitHubTrees {
    /// A skill's `SKILL.md` as the source has it now. From GitHub's raw file host, which doesn't
    /// count against the hourly limit; as the reader when only they can see the repository.
    public func skillFile(of skill: OfferedSkill, in source: UpstreamSource, isPrivate: Bool = false) async -> Data? {
        let path = (skill.subpath.isEmpty ? "" : skill.subpath + "/") + "SKILL.md"
        guard let request = Self.fileRequest(path, in: source) else { return nil }
        return await file(request.open, request.signedIn, isPrivate: isPrivate)
    }

    /// One file of a source, kept only when it is the file with git id `id`, so a diff shows the
    /// file that was compared. GitHub's file server can lag behind its tree for a few minutes
    /// after a push; then the answer is `changedSince`.
    public func sourceFile(at path: String, id: String, in source: UpstreamSource) async -> SourceFileAnswer {
        guard let request = Self.fileRequest(path, in: source) else { return .unavailable }
        guard let data = await file(request.open, request.signedIn, isPrivate: await isPrivate(source)) else { return .unavailable }
        return GitTreeHash.objectID(type: "blob", body: data).hex == id.lowercased() ? .file(data) : .changedSince
    }

    static func fileRequest(_ path: String, in source: UpstreamSource) -> (open: URLRequest, signedIn: URLRequest)? {
        let ref = source.ref ?? "HEAD"
        guard !(ref + "/" + path).split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        var open = URLComponents()
        open.scheme = "https"
        open.host = "raw.githubusercontent.com"
        open.path = "/\(source.owner)/\(source.repository)/\(ref)/\(path)"
        var signedIn = URLComponents()
        signedIn.scheme = "https"
        signedIn.host = "api.github.com"
        signedIn.path = "/repos/\(source.owner)/\(source.repository)/contents/\(path)"
        if let ref = source.ref { signedIn.queryItems = [URLQueryItem(name: "ref", value: ref)] }
        guard let openURL = open.url, let signedInURL = signedIn.url else { return nil }
        var first = URLRequest(url: openURL), second = URLRequest(url: signedInURL)
        second.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
        first.setValue("Skillori", forHTTPHeaderField: "User-Agent")
        second.setValue("Skillori", forHTTPHeaderField: "User-Agent")
        first.cachePolicy = .reloadIgnoringLocalCacheData
        second.cachePolicy = .reloadIgnoringLocalCacheData
        return (first, second)
    }
}
