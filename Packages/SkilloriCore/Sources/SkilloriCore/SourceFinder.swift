import Foundation

/// Finds where a skill with no installer record came from, and says how sure that is.
///
/// Candidates come from three places: a skill registry that records where its skills live
/// (mdskills.ai), the repositories the reader already installs from, and a few large public
/// collections. Each candidate is then compared with the files on this Mac: the folder as it
/// is now, the skill file alone (some installers copy only SKILL.md), the skill file as Codex's
/// import from Claude rewrites it, and earlier versions of the skill file in the source's
/// history. Nothing is guessed: a name match is reported as only a name match.
///
/// Every request carries a skill's name or a repository's name and nothing else.

/// One place a skill registry says a skill lives.
public struct RegistryHit: Sendable, Equatable {
    public let registry: String
    public let source: UpstreamSource
    public let subpath: String
}

/// Asks the mdskills.ai registry where a skill lives. Its records name the GitHub repository
/// and the folder, which is what its own installer leaves out.
public struct SkillRegistry: Sendable {
    public typealias Transport = GitHubTrees.Transport
    private let transport: Transport

    public init(transport: @escaping Transport = GitHubTrees.network) {
        self.transport = transport
    }

    public static func request(for name: String) -> URLRequest? {
        guard !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }),
              name != ".", name != "..",
              let url = URL(string: "https://www.mdskills.ai/api/skills/\(name)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Skillori", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    public func lookup(_ name: String) async -> RegistryHit? {
        if case .success(let hit) = await find(name) { return hit }
        return nil
    }

    /// Nil when the registry does not know the skill; a failure when it could not be asked.
    public func find(_ name: String) async -> Result<RegistryHit?, UpstreamState.Reason> {
        guard let request = Self.request(for: name) else { return .success(nil) }
        let data: Data
        do {
            let (body, response) = try await transport(request)
            switch response.statusCode {
            case 200: data = body
            case 404: return .success(nil)
            case 429: return .failure(.rateLimited)
            default: return .failure(.failed)
            }
        } catch {
            return .failure(.offline)
        }
        return .success(Self.read(data))
    }

    static func read(_ data: Data) -> RegistryHit? {
        struct Answer: Decodable {
            struct Skill: Decodable {
                let owner: String?
                let repo: String?
                let skill_path: String?
                let github_url: String?
            }
            let skill: Skill?
        }
        guard let skill = (try? JSONDecoder().decode(Answer.self, from: data))?.skill else { return nil }
        var source: UpstreamSource?
        var subpath = ""
        if let owner = skill.owner, let repo = skill.repo {
            source = UpstreamSource(source: "\(owner)/\(repo)", sourceURL: nil)
        }
        if let path = skill.skill_path?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) {
            // Sometimes a file (SKILL.md, README.md); the skill is the folder that holds it.
            subpath = path.lowercased().hasSuffix(".md") ? (path as NSString).deletingLastPathComponent : path
        }
        if source == nil, let url = skill.github_url, let (parsed, folder) = UpstreamSource.parse(url) {
            source = UpstreamSource(owner: parsed.owner, repository: parsed.repository)
            if subpath.isEmpty { subpath = folder ?? "" }
        }
        guard let source, !subpath.contains("..") else { return nil }
        return RegistryHit(registry: "mdskills.ai", source: source, subpath: subpath)
    }
}

/// How a skill on this Mac relates to a folder in a source.
public enum SourceEvidence: Sendable, Equatable {
    /// The whole folder has the same content as the source has now.
    case identical
    /// The skill file is the source's current one; files the source has besides it are missing here.
    case sameSkillFile(missing: Int)
    /// The skill file is one the source had earlier.
    case olderVersion(date: Date?, commit: String, missing: Int)
    /// Every file but the skill file is the source's, and the skill file is none it has had: it
    /// may be edited here, or come from somewhere that is ahead of the source.
    case otherFilesSame(matching: Int, missing: Int)
    /// Only the folder name is the same.
    case sameName

    /// Lower is stronger.
    var rank: Int {
        switch self {
        case .identical: 0
        case .sameSkillFile: 1
        case .olderVersion: 2
        case .otherFilesSame: 3
        case .sameName: 4
        }
    }

    /// The evidence proves where the skill came from, rather than suggesting it.
    public var isConfirmed: Bool {
        switch self {
        case .identical, .sameSkillFile, .olderVersion: true
        case .otherFilesSame, .sameName: false
        }
    }
}

/// A source for one skill, with what speaks for it.
public struct SourceProposal: Sendable, Equatable, Identifiable {
    public let source: UpstreamSource
    public let subpath: String
    public let evidence: SourceEvidence
    /// Matched only after undoing Codex's import rewriting "Claude" as "Codex".
    public let rewritten: Bool
    /// Matched only after taking off the stamps this installer adds: `ls-graphics-connect`.
    public let unstamped: String?
    /// The folder is no longer in the source; the match is with its history.
    public let folderGone: Bool
    /// Where the candidate came from: a registry, "your sources", or a known collection.
    public let via: String
    /// The folder's content id in the source now, when it is still there.
    public let upstreamHash: String?
    public var id: String { source.name + "#" + subpath }

    public init(source: UpstreamSource, subpath: String, evidence: SourceEvidence, rewritten: Bool = false,
                unstamped: String? = nil, folderGone: Bool = false, via: String, upstreamHash: String?) {
        self.source = source
        self.subpath = subpath
        self.evidence = evidence
        self.rewritten = rewritten
        self.unstamped = unstamped
        self.folderGone = folderGone
        self.via = via
        self.upstreamHash = upstreamHash
    }
}

/// What a skill on this Mac looks like, for the comparison.
public struct LocalSkill: Sendable {
    public let name: String
    public let treeID: String
    public let entries: [GitTreeHash.Entry]
    public let skillFile: Data?
    /// The skill as its source has it, when an installer stamped its files: the stamps taken off.
    public let unstamped: Unstamped?
    /// The tree with CRLFs read as LF, when a file has one (see `GitTreeHash.Result`).
    public var lineEndingTreeIDs: [String] { GitTreeHash.lineEndingTreeIDs(of: entries) }

    /// The tree ids the source may have for this skill, the likeliest first: without an
    /// installer's stamps, as the files are, and with CRLFs read as LF.
    public var sourceTreeIDs: [String] {
        var ids: [String] = []
        let all = [unstamped?.treeID, treeID].compactMap { $0 } + (unstamped?.lineEndingTreeIDs ?? []) + lineEndingTreeIDs
        for id in all where !ids.contains(id) { ids.append(id) }
        return ids
    }

    /// Whether a folder in the source with tree id `id` holds this skill as it is here.
    public func isSource(_ id: String?) -> Bool {
        guard let id else { return false }
        return id == treeID || GitTreeHash.hasLineEndingTree(id, in: entries) || unstamped?.matches(id) == true
    }

    /// The files without an installer's stamps (see `InstallerStamp`).
    public struct Unstamped: Sendable, Equatable {
        /// The installer the stamps name: `ls-graphics-connect`.
        public let tool: String
        public let treeID: String
        public let entries: [GitTreeHash.Entry]
        public let skillFile: Data?
        /// The tree with CRLFs read as LF, as `GitTreeHash.Result.lineEndingTreeIDs`.
        public var lineEndingTreeIDs: [String] { GitTreeHash.lineEndingTreeIDs(of: entries) }

        /// Whether the source's folder `id` holds these files, as they are or with CRLFs read as LF.
        public func matches(_ id: String) -> Bool {
            id == treeID || GitTreeHash.hasLineEndingTree(id, in: entries)
        }

        public init(tool: String, treeID: String, entries: [GitTreeHash.Entry], skillFile: Data?) {
            self.tool = tool
            self.treeID = treeID
            self.entries = entries
            self.skillFile = skillFile
        }
    }

    public init(name: String, treeID: String, entries: [GitTreeHash.Entry], skillFile: Data?, unstamped: Unstamped? = nil) {
        self.name = name
        self.treeID = treeID
        self.entries = entries
        self.skillFile = skillFile
        self.unstamped = unstamped
    }

    public init(name: String, folder: URL) throws {
        let hashed = try GitTreeHash.hashDirectory(at: folder)
        let skillFile = FileManager.default.contents(atPath: folder.appendingPathComponent("SKILL.md").path)
        self.init(name: name, treeID: hashed.treeID, entries: hashed.entries, skillFile: skillFile,
                  unstamped: Self.unstamped(hashed.entries, in: folder, skillFile: skillFile))
    }

    /// The installer whose stamps the files carry, if they carry any.
    public var stampTool: String? { unstamped?.tool }

    /// The files with the stamps of one installer taken off. Nil when no file has one, or the
    /// files name more than one installer, which no installer would write.
    static func unstamped(_ entries: [GitTreeHash.Entry], in folder: URL, skillFile: Data?) -> Unstamped? {
        var tools: Set<String> = []
        var bodies: [String: Data] = [:]
        let changed = entries.map { entry -> GitTreeHash.Entry in
            guard entry.kind == .file || entry.kind == .executable, entry.size <= InstallerStamp.maxBytes,
                  let data = FileManager.default.contents(atPath: folder.appendingPathComponent(entry.path).path),
                  // A file written with LF and its stamp, then checked out with CRLF, has the
                  // stamp only once its CRLFs are read as LF.
                  let stamp = InstallerStamp(data) ?? GitTreeHash.lineFeedsOnly(data).flatMap(InstallerStamp.init)
            else { return entry }
            tools.insert(stamp.tool)
            bodies[entry.path] = stamp.body
            return GitTreeHash.Entry(path: entry.path, kind: entry.kind, size: stamp.body.count,
                                     objectID: GitTreeHash.objectID(type: "blob", body: stamp.body).hex,
                                     lineEndingObjectID: GitTreeHash.lineFeedsOnly(stamp.body).map { GitTreeHash.objectID(type: "blob", body: $0).hex })
        }
        guard tools.count == 1, let tool = tools.first, let tree = GitTreeHash.treeID(ofFiles: changed) else { return nil }
        return Unstamped(tool: tool, treeID: tree, entries: changed, skillFile: bodies["SKILL.md"] ?? skillFile)
    }

    /// Blob ids the skill file may have had in its source: as it is, with Codex's rewrite undone,
    /// and without an installer's stamp.
    var skillFileIDs: [(id: String, rewritten: Bool, unstamped: Bool)] {
        var ids: [(id: String, rewritten: Bool, unstamped: Bool)] = []
        for (file, unstamped) in [(skillFile, false), (unstamped?.skillFile, true)] {
            guard let file, !(unstamped && file == skillFile) else { continue }
            ids.append((GitTreeHash.objectID(type: "blob", body: file).hex, false, unstamped))
            if let text = String(data: file, encoding: .utf8), text.contains("Codex") {
                let undone = Data(text.replacingOccurrences(of: "Codex", with: "Claude").utf8)
                ids.append((GitTreeHash.objectID(type: "blob", body: undone).hex, true, unstamped))
            }
        }
        return ids
    }
}

/// Large public collections worth asking by name when nothing better is known.
public enum KnownCollections {
    public static let repositories: [UpstreamSource] = [
        UpstreamSource(owner: "anthropics", repository: "skills"),
        UpstreamSource(owner: "openai", repository: "skills"),
        UpstreamSource(owner: "vercel-labs", repository: "agent-skills"),
    ]
}

/// The repositories one search has read, so each is asked once however many skills it is
/// compared with. GitHub counts every request against its hourly limit, unchanged answers too.
actor TreeMemory {
    private var trees: [UpstreamSource: Result<SourceTree, UpstreamState.Reason>] = [:]

    func tree(of source: UpstreamSource, asking ask: GitHubTrees) async -> Result<SourceTree, UpstreamState.Reason> {
        if let known = trees[source] { return known }
        let answer = await ask.tree(of: source)
        // A withdrawn question says nothing; ask again next time.
        if answer != .failure(.cancelled) { trees[source] = answer }
        return answer
    }
}

/// Keep one finder for a whole search: it remembers each repository it has read.
public struct SourceFinder: Sendable {
    public typealias FileFetcher = @Sendable (_ source: UpstreamSource, _ ref: String, _ path: String) async -> Data?
    public typealias HistoryFetcher = @Sendable (_ source: UpstreamSource, _ path: String) async -> Result<[(sha: String, date: Date?)], UpstreamState.Reason>

    private let trees: GitHubTrees
    private let registry: SkillRegistry
    private let fetchFile: FileFetcher
    private let history: HistoryFetcher
    private let memory = TreeMemory()
    /// How many earlier versions of one skill file are read at most.
    public static let maxVersions = 30

    public init(trees: GitHubTrees = GitHubTrees.app, registry: SkillRegistry = SkillRegistry(),
                fetchFile: @escaping FileFetcher = SourceFinder.rawFile, history: @escaping HistoryFetcher = SourceFinder.commits) {
        self.trees = trees
        self.registry = registry
        self.fetchFile = fetchFile
        self.history = history
    }

    /// What a search for one skill found, and why it may have found less than it could.
    public struct Search: Sendable, Equatable {
        public let proposals: [SourceProposal]
        /// A source that could not be asked (offline, asked to wait). Set only when nothing
        /// confirmed was found, since only then could the missing answer have changed the result.
        public let problem: UpstreamState.Reason?

        public init(proposals: [SourceProposal], problem: UpstreamState.Reason?) {
            self.proposals = proposals
            self.problem = problem
        }
    }

    /// Sources for one skill, strongest first.
    public func proposals(for skill: LocalSkill, yourSources: [UpstreamSource] = []) async -> [SourceProposal] {
        await search(for: skill, yourSources: yourSources).proposals
    }

    /// Sources for one skill, strongest first. `yourSources` are repositories other skills on
    /// this Mac come from; `pageSources` are repositories a page the skill came from names, asked
    /// first and said to be found `pageVia`. Asking stops at the first confirmed match, to keep requests few.
    public func search(for skill: LocalSkill, yourSources: [UpstreamSource] = [], pageSources: [UpstreamSource] = [],
                       pageVia: String = "its site") async -> Search {
        var problem: UpstreamState.Reason?
        func note(_ reason: UpstreamState.Reason) {
            if reason == .rateLimited || reason == .offline || reason == .failed { problem = problem ?? reason }
        }
        var candidates: [(source: UpstreamSource, subpath: String, via: String)] = []
        switch await registry.find(skill.name) {
        case .success(let hit?): candidates.append((hit.source, hit.subpath, hit.registry))
        case .success(nil): break
        case .failure(let reason): note(reason)
        }
        let wanted = Self.nameVariants(skill.name)
        var seenRepositories = Set(candidates.map(\.source.name))
        for (repositories, via) in [(pageSources, pageVia), (yourSources, "your sources"), (KnownCollections.repositories, "known collection")] {
            for repository in repositories where !seenRepositories.contains(repository.name) {
                seenRepositories.insert(repository.name)
                let tree: SourceTree
                switch await memory.tree(of: repository, asking: trees) {
                case .success(let answer): tree = answer
                case .failure(let reason): note(reason); continue
                }
                for folder in tree.skillFolders where wanted.contains((folder as NSString).lastPathComponent.lowercased()) {
                    candidates.append((repository, folder, via))
                }
            }
        }

        var found: [SourceProposal] = []
        var seen: Set<String> = []
        for candidate in candidates where seen.insert(candidate.source.name + "#" + candidate.subpath).inserted {
            let proposal: SourceProposal
            switch await check(skill, in: candidate.source, subpath: candidate.subpath, via: candidate.via) {
            case .success(let answer?): proposal = answer
            case .success(nil): continue
            case .failure(let reason): note(reason); continue
            }
            found.append(proposal)
            if proposal.evidence.isConfirmed, !proposal.folderGone { break }
        }
        // A folder still in its source comes first: one that is gone can explain, but not be followed.
        let sorted = found.sorted { ($0.folderGone ? 1 : 0, $0.evidence.rank) < ($1.folderGone ? 1 : 0, $1.evidence.rank) }
        let confirmed = sorted.contains { $0.evidence.isConfirmed && !$0.folderGone }
        return Search(proposals: sorted, problem: confirmed ? nil : problem)
    }

    /// The name, and the name without a suffix collections add when they copy a skill.
    static func nameVariants(_ name: String) -> Set<String> {
        let lower = name.lowercased()
        var names: Set<String> = [lower]
        for suffix in ["-official", "-skill"] where lower.hasSuffix(suffix) && lower.count > suffix.count {
            names.insert(String(lower.dropLast(suffix.count)))
        }
        return names
    }

    /// Compares a skill with one folder of a source.
    public func verify(_ skill: LocalSkill, in source: UpstreamSource, subpath: String, via: String) async -> SourceProposal? {
        if case .success(let answer) = await check(skill, in: source, subpath: subpath, via: via) { return answer }
        return nil
    }

    /// Compares a skill with one folder of a source; a failure means the source could not be asked.
    func check(_ skill: LocalSkill, in source: UpstreamSource, subpath: String, via: String) async -> Result<SourceProposal?, UpstreamState.Reason> {
        let tree: SourceTree
        switch await memory.tree(of: source, asking: trees) {
        case .success(let answer): tree = answer
        case .failure(let reason): return .failure(reason)
        }
        let folderHash = tree.hash(of: subpath)
        let prefix = subpath.isEmpty ? "" : subpath + "/"
        let upstreamFiles = tree.files.filter { $0.key.hasPrefix(prefix) }
        let localPaths = Set(skill.entries.filter { $0.kind != .directory }.map(\.path))
        let missing = upstreamFiles.keys.filter { !localPaths.contains(String($0.dropFirst(prefix.count))) }.count
        let tool = skill.unstamped?.tool

        func proposal(_ evidence: SourceEvidence, rewritten: Bool = false, unstamped: Bool = false) -> SourceProposal {
            SourceProposal(source: source, subpath: subpath, evidence: evidence, rewritten: rewritten,
                           unstamped: unstamped ? tool : nil, folderGone: folderHash == nil, via: via, upstreamHash: folderHash)
        }

        if let folderHash, folderHash == skill.treeID || GitTreeHash.hasLineEndingTree(folderHash, in: skill.entries) {
            return .success(proposal(.identical))
        }
        if let folderHash, let unstamped = skill.unstamped, unstamped.matches(folderHash) {
            return .success(proposal(.identical, unstamped: true))
        }
        let ids = skill.skillFileIDs
        if let current = upstreamFiles[prefix + "SKILL.md"]?.id, let match = ids.first(where: { $0.id == current }) {
            return .success(proposal(.sameSkillFile(missing: missing), rewritten: match.rewritten, unstamped: match.unstamped))
        }
        // Every other file the same, as the source has it now: worth saying, not proof. Two at
        // least, since a lone file such as a licence is the same in many places.
        let others = (skill.unstamped?.entries ?? skill.entries).filter { $0.kind != .directory && $0.path != "SKILL.md" }
        let othersSame = folderHash != nil && others.count >= 2
            && others.allSatisfy { $0.matches(upstreamFiles[prefix + $0.path]?.id) }
        let othersUnstamped = othersSame && tool != nil
            && !skill.entries.filter { $0.kind != .directory && $0.path != "SKILL.md" }.allSatisfy { $0.matches(upstreamFiles[prefix + $0.path]?.id) }
        let sameName = folderHash != nil && Self.nameVariants(skill.name).contains((subpath as NSString).lastPathComponent.lowercased())
        if !ids.isEmpty {
            switch await history(source, prefix + "SKILL.md") {
            case .success(let versions):
                for version in versions.prefix(Self.maxVersions) {
                    guard let data = await fetchFile(source, version.sha, prefix + "SKILL.md") else { continue }
                    let id = GitTreeHash.objectID(type: "blob", body: data).hex
                    if let match = ids.first(where: { $0.id == id }) {
                        return .success(proposal(.olderVersion(date: version.date, commit: version.sha, missing: missing),
                                                 rewritten: match.rewritten, unstamped: match.unstamped))
                    }
                }
            case .failure(let reason) where reason == .rateLimited || reason == .offline:
                // The history could not be read, so "only the name" may be selling it short.
                if !sameName && !othersSame { return .failure(reason) }
                return .success(othersSame ? proposal(.otherFilesSame(matching: others.count, missing: missing), unstamped: othersUnstamped)
                                : proposal(.sameName))
            case .failure:
                break
            }
        }
        if othersSame { return .success(proposal(.otherFilesSame(matching: others.count, missing: missing), unstamped: othersUnstamped)) }
        return .success(sameName ? proposal(.sameName) : nil)
    }

    // MARK: Network

    /// One file at one commit, from GitHub's raw file host, which does not count against the API limit.
    public static let rawFile: FileFetcher = { source, ref, path in
        guard ref.allSatisfy({ $0.isHexDigit }), !path.split(separator: "/").contains(".."),
              let url = URL(string: "https://raw.githubusercontent.com/\(source.owner)/\(source.repository)/\(ref)/"
                            + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Skillori", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await GitHubTrees.network(request), response.statusCode == 200 else { return nil }
        return data
    }

    /// The commits that changed one file, newest first: one API request.
    public static let commits: HistoryFetcher = { source, path in
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(source.owner)/\(source.repository)/commits"
        components.queryItems = [URLQueryItem(name: "path", value: path), URLQueryItem(name: "per_page", value: "\(maxVersions)")]
        guard let url = components.url else { return .failure(.unsupported) }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Skillori", forHTTPHeaderField: "User-Agent")
        let data: Data
        do {
            let (body, response) = try await GitHubTrees.network(request)
            switch response.statusCode {
            case 200: data = body
            case 404: return .failure(.notFound)
            case 403, 429: return .failure(.rateLimited)
            default: return .failure(.failed)
            }
        } catch {
            return .failure(.offline)
        }
        return readCommits(data)
    }

    static func readCommits(_ data: Data) -> Result<[(sha: String, date: Date?)], UpstreamState.Reason> {
        struct Item: Decodable {
            struct Commit: Decodable {
                struct Person: Decodable { let date: String? }
                let committer: Person?
            }
            let sha: String
            let commit: Commit?
        }
        guard let items = try? JSONDecoder().decode([Item].self, from: data) else { return .failure(.failed) }
        let dates = ISO8601DateFormatter()
        return .success(items.map { ($0.sha, $0.commit?.committer?.date.flatMap(dates.date(from:))) })
    }
}
