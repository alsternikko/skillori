import Foundation

/// What a source's history says about a copy that differs from the source as it is now.
public enum CopyOrigin: Equatable, Sendable {
    /// The copy is an earlier version, from a commit with this date.
    case older(Date)
    /// The skill's whole history at the source was seen, and the copy is none of the versions in it.
    case noVersion(of: Int)
    /// The source answered, but its history doesn't settle it: it is longer than Skillori looks,
    /// or the skill came to its folder in a way that can't be followed.
    case unclear
}

/// What to look for in a source's history.
public enum SkillContent: Sendable {
    /// A skill's files on this Mac, also as they were before CRLFs, an installer's stamps or
    /// what the installer leaves out.
    case files(LocalSkill)
    /// The git tree id of the skill's folder, as the installer records it. Compared as it is.
    case tree(String)
}

/// What a source's history says about one version of a skill.
public struct SkillHistory: Equatable, Sendable {
    /// The latest commit that left the skill's folder with this content; nil when none seen did.
    public let match: SourceCommit?
    /// The commits to the skill's folder that the content doesn't have, newest first, also from
    /// folders it was in before. Told by what each commit builds on, not by dates: a commit can be
    /// written long before it reaches the source. Without a match, every commit seen.
    public let newer: [SourceCommit]
    /// With a match: `newer` leaves nothing out. Without one: every version the source has had was
    /// compared, so the content is none of them.
    public let isComplete: Bool
    /// How many different versions were compared.
    public let versions: Int
    /// No version is the same, but one differs only in ways no one has to have made by hand.
    let isNear: Bool

    /// What this says about a copy that differs from the source.
    public var origin: CopyOrigin {
        // The source as it is now: the copy or the source changed since they were compared.
        if let match { return newer.isEmpty ? .unclear : .older(match.date) }
        return isComplete && !isNear ? .noVersion(of: versions) : .unclear
    }
}

/// One commit in a source's history.
public struct SourceCommit: Equatable, Sendable, Identifiable {
    public let sha: String
    /// When it was written, which may be long before it reached the source.
    public let date: Date
    /// All of its message, as its author wrote it: text from the internet, to be cleaned before it is shown.
    public let message: String
    /// The id of the whole repository's tree at this commit.
    let tree: String
    let parents: [String]
    public var id: String { sha }

    /// GitHub's list of commits, newest first. Nil when it isn't one.
    static func list(in data: Data) -> [SourceCommit]? {
        struct Item: Decodable {
            struct Object: Decodable { let sha: String }
            struct Commit: Decodable {
                struct Person: Decodable { let date: Date? }
                let author: Person?
                let committer: Person?
                let message: String
                let tree: Object
            }
            let sha: String
            let parents: [Object]
            let commit: Commit
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let items = try? decoder.decode([Item].self, from: data) else { return nil }
        let commits = items.compactMap { item in
            (item.commit.author?.date ?? item.commit.committer?.date).map {
                SourceCommit(sha: item.sha, date: $0, message: item.commit.message, tree: item.commit.tree.sha, parents: item.parents.map(\.sha))
            }
        }
        return commits.count == items.count ? commits : nil
    }
}

/// How a skill came to be in its folder, told from the files of the commit that first has it there.
enum SkillArrival: Equatable {
    case added
    /// Renamed from this folder; the empty string is the top of the repository.
    case moved(from: String)
    case unclear

    /// GitHub lists at most this many files per page of a commit; past it a rename may be left out.
    static let listedFiles = 300

    init(of skillFile: String, in data: Data) {
        struct Detail: Decodable {
            struct File: Decodable {
                let filename: String
                let status: String
                let previous_filename: String?
            }
            let files: [File]?
        }
        self = .unclear
        guard let files = try? JSONDecoder().decode(Detail.self, from: data).files,
              let file = files.first(where: { $0.filename == skillFile }) else { return }
        func isSkillFile(_ path: String) -> Bool { (path as NSString).lastPathComponent == "SKILL.md" }
        switch file.status {
        case "renamed":
            guard let old = file.previous_filename, isSkillFile(old) else { return }
            self = .moved(from: (old as NSString).deletingLastPathComponent)
        case "added":
            // A skill taken away in the same commit may be this one, moved and rewritten too
            // much for GitHub to call it a rename.
            guard files.count < Self.listedFiles,
                  !files.contains(where: { $0.status == "removed" && isSkillFile($0.filename) }) else { return }
            self = .added
        default: return
        }
    }
}

extension SkillContent {
    enum Likeness { case same, near, other }

    func likeness(to tree: SourceTree) -> Likeness {
        switch self {
        case .files(let skill): skill.likeness(to: tree)
        case .tree(let id): id == tree.rootHash ? .same : .other
        }
    }

    func isTree(_ id: String) -> Bool {
        switch self {
        case .files(let skill): skill.isSource(id)
        case .tree(let own): own == id
        }
    }
}

extension LocalSkill {

    /// Names a copy can lack, or have, without anyone having changed it: what `npx skills` leaves
    /// out when it installs, and what running the skill's own scripts leaves behind.
    private static let leftOut: Set<String> = GitTreeHash.ignoredNames.union(["metadata.json"]).union(madeByRunning)
    private static let madeByRunning: Set<String> = ["__pycache__", "__pypackages__"]

    /// Names earlier versions of `npx skills` left out: README.md until February 2026, those that
    /// start with `_` until March, and with `.` until April. A copy without them may be untouched.
    private static func wasLeftOut(_ name: Substring) -> Bool { name == "README.md" || name.hasPrefix("_") || name.hasPrefix(".") }

    /// Whether the files here are those at the top of `tree`. `near` is a difference no one has to
    /// have made by hand: which files can run, as after a copy that dropped the executable bit,
    /// Codex's own rewrite of the skill file, what an older installer left out, or a link the
    /// installer copied as the file it leads to. It is too little to call the copy changed, or the same.
    func likeness(to tree: SourceTree) -> SkillContent.Likeness {
        var best = SkillContent.Likeness.other
        let skillFiles = Set(skillFileIDs.map(\.id))
        let links = tree.files.filter { $0.value.mode == "120000" }.map(\.key)
        for files in [entries, unstamped?.entries].compactMap({ $0 }) {
            let changes = FileChanges.compare(local: files, upstream: tree, subpath: nil).filter { change in
                let names = change.path.split(separator: "/").map(String.init)
                return switch change.kind {
                case .added: !names.contains(where: Self.leftOut.contains)
                case .removed: !names.contains(where: Self.madeByRunning.contains)
                case .changed: true
                }
            }
            if changes.isEmpty { return .same }
            if changes.allSatisfy({ change in
                change.modeOnly || (change.path == "SKILL.md" && change.upstreamID.map(skillFiles.contains) == true)
                    || (change.kind == .added && change.path.split(separator: "/").contains(where: Self.wasLeftOut))
                    || links.contains { change.path == $0 || change.path.hasPrefix($0 + "/") }
            }) { best = .near }
        }
        return best
    }
}

extension GitHubTrees {
    /// The most versions looked at for one skill; each is one question.
    static let maxVersions = 10
    /// How many commits GitHub lists at most in one answer.
    static let listedCommits = 100

    /// Finds `content` among the versions of a skill its source has had, by comparing it with the
    /// files the latest commits to the skill's folder left, newest first. Follows the skill to the
    /// folder it was in before a rename.
    ///
    /// Nil when GitHub didn't answer everything asked: nothing can be said, and it can be asked
    /// again. What a commit left never changes, so an answer about one is asked for only once.
    /// Takes up to a dozen questions of the 60 an hour, so it is not for a background check.
    public func history(of content: SkillContent, at subpath: String?, in source: UpstreamSource, isPrivate: Bool = false) async -> SkillHistory? {
        var folder = (subpath ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var ref = source.ref
        var left = Self.maxVersions
        var versions = Set<String>()
        // The commits after the folder now looked at, once the skill was followed to an older one.
        var after: [SourceCommit] = []
        var isCurrent = true
        var isNear = false
        // A merge brought in changes made where the list doesn't look.
        var isLossy = false
        while true {
            guard let commits = await commits(to: folder, from: ref, in: source, isPrivate: isPrivate, isFixed: !isCurrent),
                  !commits.isEmpty else { return nil }
            func found(_ index: Int) async -> SkillHistory {
                let match = commits[index]
                // The folder as it is now: nothing is newer.
                if isCurrent, index == 0 { return SkillHistory(match: match, newer: [], isComplete: true, versions: max(versions.count, 1), isNear: false) }
                // The list goes by date, so a commit written before the match but merged after it
                // is further down. What the match builds on tells them apart.
                var newer = Array(commits.prefix(index)), isComplete = commits.count < Self.listedCommits
                if index + 1 < commits.count {
                    if let base = await self.commits(to: folder, from: match.sha, in: source, isPrivate: isPrivate, isFixed: true) {
                        let had = Set(base.map(\.sha))
                        newer = commits.filter { !had.contains($0.sha) && $0.sha != match.sha }
                    } else {
                        isComplete = false
                    }
                }
                if isComplete, !isLossy { isComplete = await joinsAnotherFolder(newer, folder: folder, in: source, isPrivate: isPrivate) == false }
                return SkillHistory(match: match, newer: after + newer, isComplete: isComplete && !isLossy, versions: max(versions.count, 1), isNear: false)
            }
            func none(isComplete: Bool) -> SkillHistory {
                SkillHistory(match: nil, newer: after + commits, isComplete: isComplete && !isLossy, versions: versions.count, isNear: isNear)
            }
            // The list itself has the id of the whole repository's tree, so a skill at the top
            // can be told from a long list without asking about each commit.
            if folder.isEmpty, let index = commits.firstIndex(where: { content.isTree($0.tree) }) { return await found(index) }
            let isWhole = commits.count <= left
            // The oldest commit with the skill in this folder, with no commit without it since.
            var arrival: Int?
            var arrivedAs: String?
            var isBroken = false, isAbsent = false
            for (index, commit) in commits.prefix(left).enumerated() {
                left -= 1
                guard let request = Self.folderRequest(folder, at: commit.sha, in: source) else { return nil }
                let version: SourceTree
                switch await answer(to: request, isPrivate: isPrivate, isFixed: true).flatMap(Self.tree(from:)) {
                case .success(let tree): version = tree
                // The commit that took the folder away, before it came back.
                case .failure(.notFound) where !(isCurrent && index == 0): isAbsent = true; continue
                case .failure: return nil
                }
                if version.truncated { return none(isComplete: false) }
                guard version.files["SKILL.md"] != nil else { isAbsent = true; continue }
                if isAbsent { isBroken = true }
                versions.insert(version.rootHash)
                switch content.likeness(to: version) {
                case .same: return await found(index)
                case .near: isNear = true
                case .other: break
                }
                arrival = index
                arrivedAs = version.files["SKILL.md"]?.id
            }
            guard isWhole, !isBroken, let arrival else { return none(isComplete: false) }
            guard let joins = await joinsAnotherFolder(Array(commits.prefix(arrival + 1)), folder: folder, in: source, isPrivate: isPrivate) else { return nil }
            if joins { isLossy = true }
            let first = commits[arrival]
            // The repository's first commit: there was nothing before it.
            if first.parents.isEmpty { return none(isComplete: true) }
            guard first.parents.count == 1 else { return none(isComplete: false) }
            guard let detail = Self.commitRequest(first.sha, in: source),
                  case .success(let files) = await answer(to: detail, isPrivate: isPrivate, isFixed: true) else { return nil }
            switch SkillArrival(of: folder.isEmpty ? "SKILL.md" : folder + "/SKILL.md", in: files) {
            case .added:
                // It may have been copied here from a folder that went away later, with its history.
                guard let request = Self.folderRequest("", at: first.parents[0], in: source),
                      case .success(let before) = await answer(to: request, isPrivate: isPrivate, isFixed: true).flatMap(Self.tree(from:)) else { return nil }
                return none(isComplete: !before.truncated && !Self.hasTwin(of: folder, skillFile: arrivedAs, in: before))
            case .unclear: return none(isComplete: false)
            case .moved(let old):
                guard left > 0 else { return none(isComplete: false) }
                // At the top, the commits before it came there are other files' own.
                after += commits.prefix(arrival + 1)
                // There, every commit is listed, so what a merge brought in can't be told apart.
                if folder.isEmpty, commits.prefix(arrival + 1).contains(where: { $0.parents.count > 1 }) { isLossy = true }
                folder = old
                ref = first.parents[0]
                isCurrent = false
            }
        }
    }

    /// Whether one of these commits merged a side that has the skill somewhere else, as when it was
    /// moved on a branch: what changed there isn't in the folder's own list. Nil without an answer.
    private func joinsAnotherFolder(_ commits: [SourceCommit], folder: String, in source: UpstreamSource, isPrivate: Bool) async -> Bool? {
        // At the top the list has every commit there is.
        if folder.isEmpty { return false }
        let merges = commits.filter { $0.parents.count > 1 }
        // Not worth more questions: then it isn't known.
        if merges.count > 2 { return true }
        for parent in merges.flatMap(\.parents) {
            guard let request = Self.folderRequest(folder, at: parent, in: source) else { return nil }
            switch await answer(to: request, isPrivate: isPrivate, isFixed: true).flatMap(Self.tree(from:)) {
            case .success(let tree): if tree.files["SKILL.md"] == nil { return true }
            case .failure(.notFound): return true
            case .failure: return nil
            }
        }
        return false
    }

    /// Whether another folder holds a skill of the same name, or the very same skill file.
    static func hasTwin(of folder: String, skillFile: String?, in tree: SourceTree) -> Bool {
        let name = (folder as NSString).lastPathComponent.lowercased()
        return tree.files.contains { path, file in
            guard (path as NSString).lastPathComponent == "SKILL.md" else { return false }
            let other = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent.lowercased()
            return file.id == skillFile || (!name.isEmpty && other == name)
        }
    }

    /// The commits that changed a folder, newest first, from a branch or commit back.
    private func commits(to folder: String, from ref: String?, in source: UpstreamSource, isPrivate: Bool, isFixed: Bool) async -> [SourceCommit]? {
        let place = UpstreamSource(owner: source.owner, repository: source.repository, ref: ref)
        guard let request = Self.historyRequest(folder, in: place, count: Self.listedCommits, allowsTop: true),
              case .success(let data) = await answer(to: request, isPrivate: isPrivate, isFixed: isFixed) else { return nil }
        return SourceCommit.list(in: data)
    }

    /// The files in a folder as a commit left them; the empty string is the top of the repository.
    static func folderRequest(_ folder: String, at sha: String, in source: UpstreamSource) -> URLRequest? {
        guard (7...64).contains(sha.count), sha.allSatisfy(\.isHexDigit),
              folder.isEmpty || !folder.split(separator: "/", omittingEmptySubsequences: false)
                  .contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        // `commit:path` is git's own way to name a folder at a commit.
        return request(for: UpstreamSource(owner: source.owner, repository: source.repository, ref: folder.isEmpty ? sha : "\(sha):\(folder)"))
    }
}
