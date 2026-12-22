import Foundation

/// What a source's history says about a copy that differs from the source as it is now.
public enum CopyOrigin: Equatable, Sendable {
    /// The copy is the source's files as a change on this date left them.
    case older(Date)
    /// The skill's whole history at the source was seen, and the copy is none of the versions in it.
    case noVersion(of: Int)
    /// The source answered, but its history doesn't settle it: it is longer than Skillori looks,
    /// or the skill came to its folder in a way that can't be followed.
    case unclear
}

/// One commit in a list from GitHub: what is needed to look at the files it left.
struct ListedCommit: Equatable {
    let sha: String
    /// The id of the whole repository's tree at this commit.
    let tree: String
    let parents: [String]
    let date: Date

    /// GitHub's list of commits, newest first. Nil when it isn't one.
    static func list(in data: Data) -> [ListedCommit]? {
        struct Item: Decodable {
            struct Object: Decodable { let sha: String }
            struct Commit: Decodable {
                struct Person: Decodable { let date: Date? }
                let author: Person?
                let committer: Person?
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
                ListedCommit(sha: item.sha, tree: item.commit.tree.sha, parents: item.parents.map(\.sha), date: $0)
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

extension LocalSkill {
    enum Likeness { case same, near, other }

    /// Names a copy can lack without anyone having changed it: what `npx skills` leaves out when
    /// it installs, and what is never counted as a skill's content here.
    private static let leftOut: Set<String> = GitTreeHash.ignoredNames.union(["metadata.json", "__pycache__", "__pypackages__"])

    /// Whether the files here are those at the top of `tree`. `near` is a difference no one has to
    /// have made by hand: which files can run, as after a copy that dropped the executable bit, or
    /// Codex's own rewrite of the skill file. It is too little to call the copy changed, or the same.
    func likeness(to tree: SourceTree) -> Likeness {
        var best = Likeness.other
        let skillFiles = Set(skillFileIDs.map(\.id))
        for files in [entries, unstamped?.entries].compactMap({ $0 }) {
            let changes = FileChanges.compare(local: files, upstream: tree, subpath: nil).filter { change in
                change.kind != .added || !change.path.split(separator: "/").contains { Self.leftOut.contains(String($0)) }
            }
            if changes.isEmpty { return .same }
            if changes.allSatisfy({ $0.modeOnly || ($0.path == "SKILL.md" && $0.upstreamID.map(skillFiles.contains) == true) }) { best = .near }
        }
        return best
    }
}

extension GitHubTrees {
    /// The most versions looked at for one copy; each is one question.
    static let maxVersions = 10

    /// Whether a copy that differs from its source is an older version of it, told by comparing
    /// it with the files the latest commits to the skill's folder left, newest first. Follows the
    /// skill to the folder it was in before a rename.
    ///
    /// Nil when GitHub didn't answer everything asked: nothing can be said, and it can be asked
    /// again. What a commit left never changes, so an answer about one is asked for only once.
    public func origin(of local: LocalSkill, at subpath: String?, in source: UpstreamSource, isPrivate: Bool = false) async -> CopyOrigin? {
        var folder = (subpath ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var place = source
        var left = Self.maxVersions
        var versions = Set<String>()
        var isCurrent = true
        while true {
            // The list itself has the id of the whole repository's tree, so a skill at the top
            // can be told from a long list without asking about each commit.
            guard let request = Self.historyRequest(folder, in: place, count: folder.isEmpty ? 100 : left + 1, allowsTop: true),
                  case .success(let data) = await answer(to: request, isPrivate: isPrivate, isFixed: !isCurrent),
                  let commits = ListedCommit.list(in: data), !commits.isEmpty else { return nil }
            if folder.isEmpty, let index = commits.firstIndex(where: { local.isSource($0.tree) }) {
                return isCurrent && index == 0 ? .unclear : .older(commits[index].date)
            }
            let isWhole = commits.count <= left
            // The oldest commit with the skill in this folder, with no commit without it since.
            var arrival: ListedCommit?
            var isBroken = false, isAbsent = false, isNear = false
            for commit in commits.prefix(left) {
                left -= 1
                guard let request = Self.folderRequest(folder, at: commit.sha, in: source) else { return nil }
                let version: SourceTree
                switch await answer(to: request, isPrivate: isPrivate, isFixed: true).flatMap(Self.tree(from:)) {
                case .success(let tree): version = tree
                // The commit that took the folder away, before it came back.
                case .failure(.notFound) where !(isCurrent && commit == commits.first): isAbsent = true; continue
                case .failure: return nil
                }
                if version.truncated { return .unclear }
                guard version.files["SKILL.md"] != nil else { isAbsent = true; continue }
                if isAbsent { isBroken = true }
                switch local.likeness(to: version) {
                // The source as it is now: the copy or the source changed since they were compared.
                case .same: return isCurrent && commit == commits.first ? .unclear : .older(commit.date)
                case .near: isNear = true
                case .other: break
                }
                versions.insert(version.rootHash)
                arrival = commit
            }
            guard isWhole, !isBroken, !isNear, let arrival else { return .unclear }
            // The repository's first commit: there was nothing before it.
            if arrival.parents.isEmpty { return .noVersion(of: versions.count) }
            guard arrival.parents.count == 1 else { return .unclear }
            guard let detail = Self.commitRequest(arrival.sha, in: source),
                  case .success(let files) = await answer(to: detail, isPrivate: isPrivate, isFixed: true) else { return nil }
            switch SkillArrival(of: folder.isEmpty ? "SKILL.md" : folder + "/SKILL.md", in: files) {
            case .added: return .noVersion(of: versions.count)
            case .unclear: return .unclear
            case .moved(let old):
                guard left > 0 else { return .unclear }
                folder = old
                place = UpstreamSource(owner: source.owner, repository: source.repository, ref: arrival.parents[0])
                isCurrent = false
            }
        }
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
