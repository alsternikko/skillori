import Foundation

/// Where a tracked skill came from, in a form that can be asked about its current content.
/// GitHub repositories only so far: public ones, and private ones the reader can see when signed in with `gh`.
public struct UpstreamSource: Hashable, Sendable {
    public let owner: String
    public let repository: String
    /// Branch, tag or commit. Nil means the repository's default branch.
    public let ref: String?

    public init(owner: String, repository: String, ref: String? = nil) {
        self.owner = owner
        self.repository = repository
        self.ref = ref
    }

    /// Reads what `npx skills` records: a clone URL when there is one, otherwise `owner/repo`.
    /// Anything that is not plainly a GitHub repository gives nil, never a guess. A bare
    /// `owner/repo` is only read as GitHub when the recorded source type allows it, so a local
    /// folder or another host is never sent to GitHub by name.
    public init?(source: String, sourceURL: String?, ref: String? = nil, sourceType: String? = nil) {
        let parts: [Substring]
        if let sourceURL, !sourceURL.isEmpty {
            guard let url = URL(string: sourceURL), url.scheme == "https",
                  url.host?.lowercased() == "github.com" else { return nil }
            parts = url.path.split(separator: "/")
        } else {
            if let sourceType, !sourceType.isEmpty, sourceType.lowercased() != "github" { return nil }
            parts = source.split(separator: "/", omittingEmptySubsequences: false)
        }
        guard parts.count == 2 else { return nil }
        let owner = String(parts[0])
        var repository = String(parts[1])
        if repository.hasSuffix(".git") { repository.removeLast(4) }
        guard Self.isName(owner), Self.isName(repository) else { return nil }
        self.init(owner: owner, repository: repository, ref: ref?.isEmpty == false ? ref : nil)
    }

    public var name: String { "\(owner)/\(repository)" }

    /// Reads what a person types or pastes when pointing at a source: `owner/repo`, a GitHub
    /// address, or the address of a folder inside a repository (`…/tree/<branch>/<folder>`).
    /// A branch name with a slash in it cannot be told from a folder, so it is not supported here.
    public static func parse(_ text: String) -> (source: UpstreamSource, subpath: String?)? {
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.hasSuffix("/") { input.removeLast() }
        guard !input.isEmpty else { return nil }
        if !input.contains("://"), !input.lowercased().hasPrefix("github.com/") {
            // `owner/repo/folder`, as the installer takes it, names a folder in the repository.
            var parts = input.split(separator: "/").map(String.init)
            if parts.last == "SKILL.md" { parts.removeLast() }
            guard parts.count > 2, parts.dropFirst(2).allSatisfy(isName) else {
                return UpstreamSource(source: parts.joined(separator: "/"), sourceURL: nil).map { ($0, nil) }
            }
            return UpstreamSource(source: "\(parts[0])/\(parts[1])", sourceURL: nil)
                .map { ($0, parts.dropFirst(2).joined(separator: "/")) }
        }
        if !input.contains("://") { input = "https://" + input }
        guard let url = URL(string: input), url.scheme == "https", url.host?.lowercased() == "github.com" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        var ref: String?
        var subpath: String?
        if parts.count >= 4, parts[2] == "tree" || parts[2] == "blob" {
            ref = parts[3]
            var rest = Array(parts.dropFirst(4))
            if rest.last == "SKILL.md" { rest.removeLast() }
            subpath = rest.isEmpty ? nil : rest.joined(separator: "/")
        } else if parts.count > 2 {
            return nil
        }
        guard let source = UpstreamSource(source: "\(parts[0])/\(parts[1])", sourceURL: nil, ref: ref) else { return nil }
        return (source, subpath)
    }

    /// The page a person can open to look at the source themselves.
    public func webURL(subpath: String? = nil) -> URL? {
        var text = "https://github.com/\(owner)/\(repository)"
        if let subpath, !subpath.isEmpty { text += "/tree/\(ref ?? "HEAD")/\(subpath)" }
        return URL(string: text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? text)
    }

    /// The source's history for one folder, newest first.
    public func historyURL(subpath: String?) -> URL? {
        var text = "https://github.com/\(owner)/\(repository)/commits/\(ref ?? "HEAD")"
        if let subpath, !subpath.isEmpty { text += "/\(subpath)" }
        return URL(string: text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? text)
    }

    private static func isName(_ text: String) -> Bool {
        !text.isEmpty && text != "." && text != ".."
            && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }
    }
}

/// What asking the source said about one skill.
public enum UpstreamState: Sendable, Equatable, Codable {
    /// Why a skill could not be compared with its source.
    public enum Reason: String, Sendable, Codable, Error {
        /// The source answered "not found": private, renamed or removed. They look the same from outside.
        case notFound
        /// The source exists but no longer has this skill's folder.
        case folderGone
        /// Too many questions for now; the source says when to ask again.
        case rateLimited
        /// No answer: offline, timed out, or the connection failed.
        case offline
        /// The question was withdrawn before an answer came. Says nothing about the source.
        case cancelled
        /// Not a kind of source Skillori can ask yet.
        case unsupported
        /// The installer left no baseline to compare with.
        case noBaseline
        /// The source answered with something unexpected.
        case failed
    }

    /// The folder in the source has the same content as the installed baseline.
    case upToDate
    /// The folder in the source has other content than the installed baseline.
    case updateAvailable(upstreamHash: String)
    case cannotCheck(Reason)
}

/// One answer, and when it was given.
public struct UpstreamReading: Sendable, Equatable, Codable {
    public var state: UpstreamState
    public var checkedAt: Date
    /// What the source said along with a "gone", such as where its installer moved to.
    public var notice: SourceNotice?

    public init(state: UpstreamState, checkedAt: Date, notice: SourceNotice? = nil) {
        self.state = state
        self.checkedAt = checkedAt
        self.notice = notice
    }
}

/// One answer to a question, with what the source said along with it.
public struct UpstreamAnswer: Sendable, Equatable {
    public let state: UpstreamState
    public let notice: SourceNotice?

    public init(state: UpstreamState, notice: SourceNotice? = nil) {
        self.state = state
        self.notice = notice
    }
}

/// The folders of a source and the git tree id of each, as the source has them now.
public struct SourceTree: Sendable, Equatable {
    public let rootHash: String
    public let folders: [String: String]
    /// Folders that hold a `SKILL.md`, sorted. The empty string stands for the top of the source.
    public let skillFolders: [String]
    /// The source cut the listing short, so a missing folder proves nothing.
    public let truncated: Bool
    /// Every file in the source, by path: its blob id and git mode (`100644`, `100755`, `120000`).
    public let files: [String: SourceFile]

    public init(rootHash: String, folders: [String: String], skillFolders: [String] = [], truncated: Bool = false,
                files: [String: SourceFile] = [:]) {
        self.rootHash = rootHash
        self.folders = folders
        self.skillFolders = skillFolders
        self.truncated = truncated
        self.files = files
    }

    /// The tree id of a folder; the empty string or nil is the top of the source.
    public func hash(of subpath: String?) -> String? {
        let path = (subpath ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty ? rootHash : folders[path]
    }
}

/// One file in a source: its git blob id and mode.
public struct SourceFile: Sendable, Equatable {
    public let id: String
    public let mode: String

    public init(id: String, mode: String) {
        self.id = id
        self.mode = mode
    }
}

/// One file that an update would add, change or remove, told from file ids alone: nothing is
/// downloaded or opened to say it.
public struct FileChange: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case added, changed, removed }
    public let path: String
    public let kind: Kind
    /// The file can be run: marked executable, or a script by its name.
    public let runnable: Bool
    /// Only the executable bit changed.
    public let modeOnly: Bool
    /// The source's file, by its git id; nil for one only this Mac has.
    public var upstreamID: String? = nil
    /// Git modes, `100644`, `100755` or `120000` (a link), on each side; nil where there is no file.
    public var upstreamMode: String? = nil
    public var localMode: String? = nil
    /// Whether the file can run once the update is in: a removed one can't.
    public var runsAfter: Bool { kind != .removed && FileChange.isRunnable(path: path, executable: upstreamMode == "100755") }
    public var id: String { path }

    /// File names that are programs, whatever their mode.
    static let scriptExtensions: Set<String> = ["sh", "bash", "zsh", "fish", "py", "rb", "pl", "js", "mjs", "cjs",
                                                "ts", "php", "ps1", "bat", "cmd", "applescript", "scpt", "swift", "go", "lua"]

    static func isRunnable(path: String, executable: Bool) -> Bool {
        executable || scriptExtensions.contains((path as NSString).pathExtension.lowercased())
    }
}

public enum FileChanges {
    /// What would change if the folder on this Mac were replaced by the folder in the source.
    /// Runnable files come first, then by path.
    public static func compare(local: [GitTreeHash.Entry], upstream tree: SourceTree, subpath: String?) -> [FileChange] {
        let prefix = (subpath ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var remote: [String: SourceFile] = [:]
        for (path, file) in tree.files {
            if prefix.isEmpty { remote[path] = file }
            else if path.hasPrefix(prefix + "/") { remote[String(path.dropFirst(prefix.count + 1))] = file }
        }
        var here: [String: GitTreeHash.Entry] = [:]
        for entry in local where entry.kind != .directory { here[entry.path] = entry }

        var changes: [FileChange] = []
        for (path, file) in remote {
            let executable = file.mode == "100755"
            guard let mine = here[path] else {
                changes.append(FileChange(path: path, kind: .added, runnable: FileChange.isRunnable(path: path, executable: executable),
                                          modeOnly: false, upstreamID: file.id, upstreamMode: file.mode))
                continue
            }
            let sameContent = mine.matches(file.id)
            let sameMode = (mine.kind == .executable) == executable && (mine.kind == .symlink) == (file.mode == "120000")
            if !sameContent || !sameMode {
                changes.append(FileChange(path: path, kind: .changed,
                                          runnable: FileChange.isRunnable(path: path, executable: executable || mine.kind == .executable),
                                          modeOnly: sameContent, upstreamID: file.id, upstreamMode: file.mode, localMode: mine.mode))
            }
        }
        for (path, mine) in here where remote[path] == nil {
            changes.append(FileChange(path: path, kind: .removed,
                                      runnable: FileChange.isRunnable(path: path, executable: mine.kind == .executable), modeOnly: false,
                                      localMode: mine.mode))
        }
        return changes.sorted { a, b in a.runnable != b.runnable ? a.runnable : a.path < b.path }
    }
}

public enum UpstreamComparer {
    /// Compares the baseline the installer recorded with the same folder in the source.
    /// The ids are git tree ids, so equal ids mean identical content. `sameAs` are other ids the
    /// same files may have in the source, such as with CRLFs read as LF.
    public static func state(baseline: String?, sameAs: [String] = [], subpath: String?, in tree: SourceTree) -> UpstreamState {
        guard let baseline, !baseline.isEmpty else { return .cannotCheck(.noBaseline) }
        guard let current = tree.hash(of: subpath) else {
            return .cannotCheck(tree.truncated ? .failed : .folderGone)
        }
        return current == baseline || sameAs.contains(current) ? .upToDate : .updateAvailable(upstreamHash: current)
    }
}

/// One change in a repository's history, as GitHub lists it: what its author called it, and when.
public struct SourceChange: Equatable, Sendable {
    /// The first line of the change's message, as plain text.
    public let summary: String
    public let date: Date
    public let url: URL?
    /// Where the change put the folder, when it renamed it rather than took it away.
    public var movedTo: String?
    /// The change's id, to ask for what it did.
    var sha: String?

    public init(summary: String, date: Date, url: URL?, movedTo: String? = nil) {
        self.summary = summary
        self.date = date
        self.url = url
        self.movedTo = movedTo
    }

    /// Where a change's files say the folder at `subpath` went: the new folder of a file that
    /// was in it and that the change renamed. Nil when they were removed, not moved.
    static func movedFolder(of subpath: String, in data: Data) -> String? {
        struct Detail: Decodable {
            struct File: Decodable {
                let filename: String
                let status: String
                let previous_filename: String?
            }
            let files: [File]?
        }
        guard let files = try? JSONDecoder().decode(Detail.self, from: data).files else { return nil }
        let prefix = subpath + "/"
        for file in files where file.status == "renamed" {
            guard let old = file.previous_filename, old.hasPrefix(prefix) else { continue }
            // The same place inside the new folder as inside the old one.
            let inside = String(old.dropFirst(prefix.count))
            // Moved to the top of the repository: the folder is the repository itself.
            if file.filename == inside { return "" }
            guard file.filename.hasSuffix("/" + inside) else { continue }
            let folder = String(file.filename.dropLast(inside.count + 1))
            if !folder.isEmpty, folder != subpath { return folder }
        }
        return nil
    }

    /// The first change in GitHub's list of commits.
    static func latest(in data: Data) -> SourceChange? {
        struct Item: Decodable {
            struct Commit: Decodable {
                struct Person: Decodable { let date: Date? }
                let message: String
                let author: Person?
                let committer: Person?
            }
            let commit: Commit
            let html_url: String?
            let sha: String?
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let first = try? decoder.decode([Item].self, from: data).first,
              let date = first.commit.author?.date ?? first.commit.committer?.date else { return nil }
        let line = first.commit.message.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let summary = OfferedSkill.Detail.clean(line, limit: 120)
        guard !summary.isEmpty else { return nil }
        // Only a link to the change on GitHub itself.
        let url = first.html_url.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host == "github.com" ? $0 : nil }
        var change = SourceChange(summary: summary, date: date, url: url)
        change.sha = first.sha
        return change
    }
}

/// Asks GitHub for a repository's folders. One question per repository answers for every skill in it.
///
/// The request carries the repository's name and nothing else: no account, no token, nothing
/// about the reader or the files on this Mac. Only when GitHub answers "not found", which is
/// also how it answers about a private repository, and the reader is signed in to GitHub on
/// this Mac, is the same question asked again as them (see `GitHubSignIn`).
public struct GitHubTrees: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    private let transport: Transport
    private let budget: GitHubBudget
    private let signIn: GitHubSignIn?

    /// `budget` is what this asker remembers of GitHub's answers. The app passes `.shared`, so
    /// every check builds on the last; a fresh one remembers nothing, which tests want.
    /// `signIn` is where the reader's own GitHub sign-in comes from; without one, only the
    /// public question is asked.
    public init(transport: @escaping Transport = GitHubTrees.network, budget: GitHubBudget = GitHubBudget(),
                signIn: GitHubSignIn? = nil) {
        self.transport = transport
        self.budget = budget
        self.signIn = signIn
    }

    /// How the app asks: building on every earlier answer, and as the reader where GitHub
    /// shows a repository only to them.
    public static var app: GitHubTrees { GitHubTrees(budget: .shared, signIn: .shared) }

    /// One session for every request: no cookies, no stored credentials, nothing kept on disk.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    public static let network: Transport = { request in
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    public static func request(for source: UpstreamSource) -> URLRequest? {
        // A ref goes into the path, so it may not climb out of the trees endpoint.
        if let ref = source.ref, ref.split(separator: "/", omittingEmptySubsequences: false)
            .contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(source.owner)/\(source.repository)/git/trees/\(source.ref ?? "HEAD")"
        components.queryItems = [URLQueryItem(name: "recursive", value: "1")]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Skillori", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    /// GitHub answers both its hourly limit and its secondary limits with 403 or 429. The
    /// secondary ones carry `retry-after` and usually still have requests left in the hour.
    static func isRateLimit(_ response: HTTPURLResponse) -> Bool {
        if response.statusCode == 429 { return true }
        if response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" { return true }
        return response.value(forHTTPHeaderField: "retry-after") != nil
    }

    /// When GitHub said to wait, the time it said to wait until.
    static func retryDate(_ response: HTTPURLResponse, now: Date = Date()) -> Date {
        if let seconds = response.value(forHTTPHeaderField: "retry-after").flatMap(TimeInterval.init) {
            return now.addingTimeInterval(seconds)
        }
        if response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0",
           let reset = response.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(TimeInterval.init) {
            return Date(timeIntervalSince1970: reset)
        }
        // GitHub's advice when it gives no time: wait at least a minute.
        return now.addingTimeInterval(60)
    }

    /// The files and folders of a repository. `reusing` is how many seconds old a public answer
    /// may be to be taken again without asking, for a view that opens right after another one
    /// asked. Left at zero, as in a check, GitHub is always asked.
    public func tree(of source: UpstreamSource, reusing age: TimeInterval = 0) async -> Result<SourceTree, UpstreamState.Reason> {
        guard let request = Self.request(for: source) else { return .failure(.unsupported) }
        let name = source.name.lowercased()
        // A repository that answered only to the reader before is asked as them straight away,
        // so the public question isn't spent on a "not found" every time. The reader's limit is
        // their own, so a wait GitHub asked for on public questions doesn't hold this one up.
        if let signIn, await signIn.isPrivate(name), let answer = await signedIn(request, signIn) {
            return answer.flatMap(Self.tree(from:))
        }
        if age > 0, let url = request.url?.absoluteString, let known = await budget.recent(url, within: age) {
            return Self.tree(from: known.data)
        }
        // GitHub said to wait: asking anyway only makes the wait longer.
        if await budget.mustWait() { return .failure(.rateLimited) }
        let open = await fetch(request)
        guard case .failure(.notFound) = open, let signIn else { return open.flatMap(Self.tree(from:)) }
        guard let answer = await signedIn(request, signIn) else { return .failure(.notFound) }
        if case .success = answer { await signIn.markPrivate(name) }
        return answer.flatMap(Self.tree(from:))
    }

    /// Whether the repository answered only to the reader.
    func isPrivate(_ source: UpstreamSource) async -> Bool { await signIn?.isPrivate(source.name.lowercased()) ?? false }

    /// One file: from the open address, or as the reader for a repository only they can see. A
    /// public one never gets the reader's sign-in, not even when the file is gone.
    func file(_ open: URLRequest, _ asReader: URLRequest, isPrivate: Bool) async -> Data? {
        if isPrivate {
            guard let signIn else { return nil }
            return try? await signedIn(asReader, signIn)?.get()
        }
        guard let (data, response) = try? await transport(open), response.statusCode == 200 else { return nil }
        return data
    }

    /// The latest change to a folder at a source, from its history. For a skill that is gone,
    /// that is the change that took it away. Asked as the reader only for a repository only
    /// they can see; nothing is asked while GitHub has said to wait.
    public func lastChange(of subpath: String, in source: UpstreamSource, isPrivate: Bool = false) async -> SourceChange? {
        guard let request = Self.historyRequest(subpath, in: source),
              let data = await ask(request, isPrivate: isPrivate), var change = SourceChange.latest(in: data) else { return nil }
        // Whether it took the folder away or put it somewhere else.
        if let sha = change.sha, let detail = Self.commitRequest(sha, in: source),
           let files = await ask(detail, isPrivate: isPrivate, isFixed: true) {
            change.movedTo = SourceChange.movedFolder(of: subpath, in: files)
        }
        return change
    }

    private func ask(_ request: URLRequest, isPrivate: Bool, isFixed: Bool = false) async -> Data? {
        try? await answer(to: request, isPrivate: isPrivate, isFixed: isFixed).get()
    }

    /// One question, as the reader only for a repository only they can see. Nothing is asked
    /// while GitHub has said to wait. `isFixed` is for a question about one commit, whose answer
    /// never changes: a public one GitHub answered before is not asked again. Asking with its
    /// ETag would cost as much as a new question, since GitHub counts those too when signed out.
    func answer(to request: URLRequest, isPrivate: Bool, isFixed: Bool = false) async -> Result<Data, UpstreamState.Reason> {
        if isPrivate {
            // Without a sign-in nothing was asked, so this says nothing about what is there.
            guard let signIn, let answer = await signedIn(request, signIn) else { return .failure(.failed) }
            return answer
        }
        if isFixed, let url = request.url?.absoluteString, let known = await budget.cached(url) { return .success(known.data) }
        if await budget.mustWait() { return .failure(.rateLimited) }
        return await fetch(request)
    }

    static func commitRequest(_ sha: String, in source: UpstreamSource) -> URLRequest? {
        guard (7...64).contains(sha.count), sha.allSatisfy(\.isHexDigit),
              let url = URL(string: "https://api.github.com/repos/\(source.owner)/\(source.repository)/commits/\(sha)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Skillori", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    /// The latest changes to a folder. With `allowsTop`, the empty string asks for the whole repository's.
    static func historyRequest(_ subpath: String, in source: UpstreamSource, count: Int = 1, allowsTop: Bool = false) -> URLRequest? {
        guard !subpath.isEmpty || allowsTop, subpath.isEmpty || !subpath.split(separator: "/", omittingEmptySubsequences: false)
            .contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        components.path = "/repos/\(source.owner)/\(source.repository)/commits"
        components.queryItems = (subpath.isEmpty ? [] : [URLQueryItem(name: "path", value: subpath)])
            + [URLQueryItem(name: "per_page", value: "\(count)")]
            + (source.ref.map { [URLQueryItem(name: "sha", value: $0)] } ?? [])
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Skillori", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    /// The same question as the reader, or nil when there is no sign-in to ask with.
    private func signedIn(_ request: URLRequest, _ signIn: GitHubSignIn) async -> Result<Data, UpstreamState.Reason>? {
        guard let token = await signIn.token() else { return nil }
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var refused = false
        let answer = await fetch(request, asReader: true, refused: &refused)
        // A token GitHub no longer takes: read it again next time, it may have been renewed.
        if refused { await signIn.forget() }
        return answer
    }

    /// One question. A public answer is remembered by its ETag, so it can be asked again
    /// conditionally; an answer given to the reader is not. What is told from one, which skills the
    /// repository has, stays in memory, and only marks that name nothing are saved (`SourceCatalog`).
    private func fetch(_ request: URLRequest) async -> Result<Data, UpstreamState.Reason> {
        var refused = false
        return await fetch(request, asReader: false, refused: &refused)
    }

    /// `refused` is set when GitHub didn't take the reader's sign-in.
    private func fetch(_ request: URLRequest, asReader: Bool, refused: inout Bool) async -> Result<Data, UpstreamState.Reason> {
        var request = request
        let url = request.url!.absoluteString
        let cached = asReader ? nil : await budget.cached(url)
        if let cached { request.setValue(cached.etag, forHTTPHeaderField: "If-None-Match") }
        // If this one goes unanswered, or the repository is gone, the last answer is not `recent`.
        if !asReader { await budget.forgetTime(of: url) }
        var data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport(request)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch let error as URLError where error.code == .cancelled {
            return .failure(.cancelled)
        } catch {
            return .failure(.offline)
        }
        switch response.statusCode {
        case 200:
            if !asReader, let etag = response.value(forHTTPHeaderField: "etag") { await budget.store(url, etag: etag, data: data) }
        case 304 where cached != nil:
            // Unchanged since the last answer, so its files needn't be sent again. Asked signed
            // out, it still counts against GitHub's hourly limit (measured 2026-12-22).
            data = cached!.data
            await budget.confirm(url)
        case 401 where asReader:
            refused = true
            return .failure(.notFound)
        case 404: return .failure(.notFound)
        case 403, 429:
            guard Self.isRateLimit(response) else { return .failure(.notFound) }
            // The reader's own limit is not the public one: it doesn't hold up public questions.
            if !asReader { await budget.wait(until: Self.retryDate(response)) }
            return .failure(.rateLimited)
        default: return .failure(.failed)
        }
        return .success(data)
    }

    static func tree(from data: Data) -> Result<SourceTree, UpstreamState.Reason> {
        struct Listing: Decodable {
            struct Item: Decodable { let path: String; let type: String; let sha: String; let mode: String? }
            let sha: String
            let tree: [Item]
            let truncated: Bool?
        }
        guard let listing = try? JSONDecoder().decode(Listing.self, from: data) else { return .failure(.failed) }
        let folders = Dictionary(listing.tree.filter { $0.type == "tree" }.map { ($0.path, $0.sha) },
                                 uniquingKeysWith: { first, _ in first })
        let skillFolders = listing.tree
            .filter { $0.type == "blob" && ($0.path == "SKILL.md" || $0.path.hasSuffix("/SKILL.md")) }
            .map { ($0.path as NSString).deletingLastPathComponent }
            .sorted()
        let files = Dictionary(listing.tree.filter { $0.type == "blob" }.map { ($0.path, SourceFile(id: $0.sha, mode: $0.mode ?? "100644")) },
                               uniquingKeysWith: { first, _ in first })
        // Asked by branch or commit, GitHub answers with the commit's id as `sha`, not the root
        // tree's. The root tree's id is worked out from its own entries, as git would.
        let top = listing.tree.filter { !$0.path.contains("/") && $0.type != "commit" }
            .map { (mode: $0.mode ?? ($0.type == "tree" ? "040000" : "100644"), name: $0.path, id: $0.sha) }
        let root = (listing.truncated ?? false) ? nil : GitTreeHash.treeID(of: top)
        return .success(SourceTree(rootHash: root ?? listing.sha, folders: folders, skillFolders: skillFolders,
                                   truncated: listing.truncated ?? false, files: files))
    }
}

/// What GitHub has said about how much to ask: answers it gave with an ETag, so the same
/// question can be asked conditionally, and a time not to ask before after it said to wait.
///
/// With a `directory`, both are also kept on disk, so a restart builds on them. That saves
/// fetching the same lists again, but no questions: signed out, one answered "unchanged"
/// counts against GitHub's hourly limit like any other. Only two things save questions: an
/// answer about a single commit, which never changes, and one given moments ago (`recent`).
/// Only public repositories' answers are kept, the same ones anyone can read on GitHub.
public actor GitHubBudget {
    public static let shared = GitHubBudget(directory: GitHubBudget.defaultDirectory)

    /// The app's own caches folder.
    public static var defaultDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Skillori", isDirectory: true)
            .appendingPathComponent("GitHub", isDirectory: true)
    }

    public struct Cached: Sendable {
        public let etag: String
        public let data: Data
    }

    private var answers: [String: Cached] = [:]
    /// When GitHub last gave or confirmed each answer. Not saved: after a restart, it is asked.
    private var times: [String: Date] = [:]
    private var order: [String] = []
    private var bytes = 0
    private let maxBytes: Int
    private let directory: URL?
    /// GitHub asked not to be asked again before this.
    public private(set) var retryAt: Date?

    public init(maxBytes: Int = 32_000_000, directory: URL? = nil) {
        self.maxBytes = maxBytes
        self.directory = directory
        if let directory,
           let text = try? String(contentsOf: directory.appendingPathComponent(Self.retryFile), encoding: .utf8),
           let seconds = TimeInterval(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            let date = Date(timeIntervalSince1970: seconds)
            if date > Date() { retryAt = date }
        }
    }

    func cached(_ url: String) -> Cached? {
        if let answer = answers[url] { return answer }
        guard let file = file(for: url), let saved = try? Data(contentsOf: file),
              let newline = saved.firstIndex(of: UInt8(ascii: "\n")),
              let etag = String(data: saved[..<newline], encoding: .utf8), !etag.isEmpty else { return nil }
        let answer = Cached(etag: etag, data: Data(saved[saved.index(after: newline)...]))
        remember(url, answer)
        return answer
    }

    /// An answer GitHub gave or confirmed at most `age` seconds ago.
    func recent(_ url: String, within age: TimeInterval, now: Date = Date()) -> Cached? {
        // A time ahead of now means the clock was set back: how old the answer is can't be told.
        guard let time = times[url], (0...age).contains(now.timeIntervalSince(time)) else { return nil }
        return cached(url)
    }

    func confirm(_ url: String) { times[url] = Date() }

    func forgetTime(of url: String) { times[url] = nil }

    func store(_ url: String, etag: String, data: Data) {
        guard data.count <= maxBytes else { return }
        remember(url, Cached(etag: etag, data: data))
        confirm(url)
        guard let file = file(for: url), !etag.contains("\n") else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (Data((etag + "\n").utf8) + data).write(to: file, options: .atomic)
        trimDisk()
    }

    func wait(until date: Date) {
        retryAt = max(retryAt ?? date, date)
        guard let directory, let retryAt else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? "\(retryAt.timeIntervalSince1970)".write(to: directory.appendingPathComponent(Self.retryFile), atomically: true, encoding: .utf8)
    }

    func mustWait(now: Date = Date()) -> Bool {
        guard let retryAt else { return false }
        if retryAt <= now {
            self.retryAt = nil
            if let directory { try? FileManager.default.removeItem(at: directory.appendingPathComponent(Self.retryFile)) }
            return false
        }
        return true
    }

    // MARK: Kept

    private static let retryFile = "retry-at"

    private func remember(_ url: String, _ answer: Cached) {
        if let old = answers[url] {
            bytes -= old.data.count
            order.removeAll { $0 == url }
        }
        answers[url] = answer
        order.append(url)
        bytes += answer.data.count
        while bytes > maxBytes, let oldest = order.first {
            order.removeFirst()
            bytes -= answers.removeValue(forKey: oldest)?.data.count ?? 0
        }
    }

    /// One file per question, named for it without saying what it is.
    private func file(for url: String) -> URL? {
        guard let directory else { return nil }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in url.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return directory.appendingPathComponent(String(format: "%016llx", hash) + ".answer")
    }

    /// Keeps the files on disk under the same limit as in memory, the oldest going first.
    private func trimDisk() {
        guard let directory else { return }
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)
            .filter({ $0.pathExtension == "answer" }) else { return }
        let sized = files.map { url -> (url: URL, size: Int, date: Date) in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return (url, values?.fileSize ?? 0, values?.contentModificationDate ?? .distantPast)
        }.sorted { $0.date < $1.date }
        var total = sized.reduce(0) { $0 + $1.size }
        for file in sized where total > maxBytes {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }
}

/// One tracked skill to ask about.
public struct UpstreamQuestion: Sendable {
    public let key: String
    public let source: SkillSource?
    public let subpath: String?
    public let baseline: String?
    /// Other ids the baseline's files may have in the source (see `UpstreamComparer`).
    public let sameAs: [String]

    public init(key: String, source: SkillSource?, subpath: String?, baseline: String?, sameAs: [String] = []) {
        self.key = key
        self.source = source
        self.subpath = subpath
        self.baseline = baseline
        self.sameAs = sameAs
    }
}

/// Which skills a check is about: all of them, or those with these keys (`UpstreamQuestion.key`).
public enum CheckScope: Equatable, Sendable {
    case everything
    case only(Set<String>)

    /// Nil keys mean everything.
    public init(_ keys: Set<String>?) { self = keys.map(CheckScope.only) ?? .everything }

    public var keys: Set<String>? { if case .only(let keys) = self { keys } else { nil } }

    /// What one check has to ask to stand in for both.
    public func joined(with other: CheckScope?) -> CheckScope {
        guard let other else { return self }
        guard case .only(let mine) = self, case .only(let theirs) = other else { return .everything }
        return .only(mine.union(theirs))
    }
}

public enum UpstreamChecker {
    /// Answers every question, asking each source once.
    /// How many sources are asked at the same time.
    public static let maxConcurrent = 4

    public static func check(_ questions: [UpstreamQuestion], using trees: GitHubTrees = GitHubTrees.app,
                             installers: InstallerScripts = InstallerScripts()) async -> [String: UpstreamState] {
        await answers(to: questions, using: trees, installers: installers).mapValues(\.state)
    }

    /// Answers every question, asking each source once, with what a gone source said.
    public static func answers(to questions: [UpstreamQuestion], using trees: GitHubTrees = GitHubTrees.app,
                               installers: InstallerScripts = InstallerScripts()) async -> [String: UpstreamAnswer] {
        await survey(questions, using: trees, installers: installers).answers
    }

    /// The answers, and the list of files each repository that answered gave: what else it has
    /// can be told from that without another question.
    public struct Survey: Sendable {
        public var answers: [String: UpstreamAnswer] = [:]
        public var trees: [UpstreamSource: SourceTree] = [:]
        /// Those of them that answered only to the reader.
        public var privateSources: Set<UpstreamSource> = []
    }

    public static func survey(_ questions: [UpstreamQuestion], using trees: GitHubTrees = GitHubTrees.app,
                              installers: InstallerScripts = InstallerScripts()) async -> Survey {
        var listed: [UpstreamSource: SourceTree] = [:]
        var answers: [String: UpstreamAnswer] = [:]
        var bySource: [SkillSource: [UpstreamQuestion]] = [:]
        for question in questions {
            if let source = question.source {
                bySource[source, default: []].append(question)
            } else {
                answers[question.key] = UpstreamAnswer(state: .cannotCheck(.unsupported))
            }
        }
        @Sendable func ask(_ source: SkillSource) async -> (tree: Result<SourceTree, UpstreamState.Reason>, notice: SourceNotice?) {
            switch source {
            case .github(let repository): (await trees.tree(of: repository), nil)
            case .installer(let script): await installers.read(script)
            // Never asked: what it installs is behind the reader's own key.
            case .package: (.failure(.unsupported), nil)
            }
        }
        await withTaskGroup(of: (SkillSource, (tree: Result<SourceTree, UpstreamState.Reason>, notice: SourceNotice?)).self) { group in
            // A few at a time: GitHub counts concurrent requests too, and once it says to wait,
            // the rest are answered from that without being sent.
            var pending = bySource.keys.sorted { $0.name < $1.name }[...]
            for _ in 0..<min(maxConcurrent, pending.count) {
                let source = pending.removeFirst()
                group.addTask { (source, await ask(source)) }
            }
            for await (source, result) in group {
                if let next = pending.popFirst() {
                    group.addTask { (next, await ask(next)) }
                }
                if case .github(let repository) = source, case .success(let tree) = result.tree { listed[repository] = tree }
                for question in bySource[source] ?? [] {
                    switch result.tree {
                    case .success(let tree):
                        answers[question.key] = UpstreamAnswer(state: UpstreamComparer.state(baseline: question.baseline, sameAs: question.sameAs,
                                                                                             subpath: question.subpath, in: tree))
                    case .failure(let reason):
                        answers[question.key] = UpstreamAnswer(state: .cannotCheck(reason), notice: result.notice)
                    }
                }
            }
        }
        var privateSources = Set<UpstreamSource>()
        for source in listed.keys where await trees.isPrivate(source) { privateSources.insert(source) }
        return Survey(answers: answers, trees: listed, privateSources: privateSources)
    }
}

/// A folder in a source that a skill on this Mac might have come from.
public struct SourceCandidate: Sendable, Equatable, Identifiable {
    public enum Match: Int, Sendable, Comparable {
        /// Byte for byte the same content as the skill on this Mac.
        case identical
        /// A skill folder with the same name; the content differs.
        case sameName
        /// Some other skill in the source.
        case other

        public static func < (a: Match, b: Match) -> Bool { a.rawValue < b.rawValue }
    }

    /// The folder inside the source; empty for the top of it.
    public let subpath: String
    public let hash: String
    public let match: Match
    public var id: String { subpath }

    public init(subpath: String, hash: String, match: Match) {
        self.subpath = subpath
        self.hash = hash
        self.match = match
    }
}

public enum SourceMatcher {
    /// The skill folders of a source, best match first: identical content, then the same
    /// name, then the rest in order. Nothing is guessed: a name match is only a name match.
    /// `sameAs` are other ids the local files may have in the source (see `UpstreamComparer`).
    public static func candidates(localHash: String?, sameAs: [String] = [], names: [String], in tree: SourceTree) -> [SourceCandidate] {
        let wanted = Set(names.map { $0.lowercased() })
        return tree.skillFolders.compactMap { folder -> SourceCandidate? in
            guard let hash = tree.hash(of: folder) else { return nil }
            let last = (folder as NSString).lastPathComponent.lowercased()
            let match: SourceCandidate.Match = hash == localHash || sameAs.contains(hash) ? .identical : wanted.contains(last) ? .sameName : .other
            return SourceCandidate(subpath: folder, hash: hash, match: match)
        }
        .sorted { a, b in a.match != b.match ? a.match < b.match : a.subpath < b.subpath }
    }
}
