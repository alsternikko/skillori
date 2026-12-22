import Foundation
import Synchronization
import Testing
@testable import SkilloriCore

@Suite struct SourceHistoryTests {
    private let source = UpstreamSource(owner: "o", repository: "skills")

    // MARK: Older, or not a version

    @Test func aCopyOfAnEarlierCommitIsAnOlderVersion() async throws {
        let repo = FakeRepository([
            .init(4, ["skills/a/SKILL.md": "four"]),
            .init(3, ["skills/a/SKILL.md": "three", "skills/a/run.sh": "x"]),
            .init(2, ["skills/a/SKILL.md": "two"]),
            .init(1, ["skills/a/SKILL.md": "one"]),
        ])
        let copy = local(["SKILL.md": "two"])
        #expect(await repo.trees().origin(of: copy, at: "skills/a", in: source) == .older(FakeRepository.date(2)))
        // Newest first, and no further than the match.
        #expect(repo.asked.map(\.short) == ["commits?path=skills/a&per_page=11", "git/trees/\(sha(4)):skills/a?recursive=1",
                                            "git/trees/\(sha(3)):skills/a?recursive=1", "git/trees/\(sha(2)):skills/a?recursive=1"])
        #expect(repo.asked.allSatisfy { $0.host == "api.github.com" })
    }

    @Test func theNewestOfTwoEqualVersionsGivesTheDate() async {
        let repo = FakeRepository([
            .init(4, ["skills/a/SKILL.md": "four"]), .init(3, ["skills/a/SKILL.md": "same"]),
            .init(2, ["skills/a/SKILL.md": "two"]), .init(1, ["skills/a/SKILL.md": "same"]),
        ])
        #expect(await repo.trees().origin(of: local(["SKILL.md": "same"]), at: "skills/a", in: source) == .older(FakeRepository.date(3)))
    }

    @Test func aCopyThatIsNoneOfAllTheVersionsIsSaidToBeNone() async {
        let repo = FakeRepository([
            .init(4, ["skills/a/SKILL.md": "one"]), .init(3, ["skills/a/SKILL.md": "two"]), .init(2, ["skills/a/SKILL.md": "one"]),
            .init(1, ["README.md": "r"]),
        ])
        // Two versions, one of them twice.
        #expect(await repo.trees().origin(of: local(["SKILL.md": "mine"]), at: "skills/a", in: source) == .noVersion(of: 2))
    }

    @Test func carriageReturnsAndWhatTheInstallerLeavesOutAreNoChange() async {
        let repo = FakeRepository([
            .init(2, ["skills/a/SKILL.md": "new"]),
            .init(1, ["skills/a/SKILL.md": "a\nb\n", "skills/a/metadata.json": "{}", "skills/a/lib/__pycache__/x.pyc": "x", "skills/a/.DS_Store": "x"]),
        ])
        #expect(await repo.trees().origin(of: local(["SKILL.md": "a\r\nb\r\n"]), at: "skills/a", in: source) == .older(FakeRepository.date(1)))
    }

    @Test func aDifferenceNoOneMadeByHandIsNotCalledAChange() async {
        let repo = FakeRepository([
            .init(2, ["skills/a/SKILL.md": "new"]), .init(1, ["skills/a/SKILL.md": "Ask Claude", "skills/a/run.sh": "x"]),
        ])
        // The executable bit is gone, or put there.
        let mode = local(["SKILL.md": "Ask Claude", "run.sh": "x"], executable: ["run.sh"])
        #expect(await repo.trees().origin(of: mode, at: "skills/a", in: source) == .unclear)
        // Codex writes its own name into the skill files it installs.
        let codex = local(["SKILL.md": "Ask Codex", "run.sh": "x"])
        #expect(await repo.trees().origin(of: codex, at: "skills/a", in: source) == .unclear)
        #expect(await repo.trees().origin(of: local(["SKILL.md": "Ask Codex", "run.sh": "y"]), at: "skills/a", in: source) == .noVersion(of: 2))
    }

    @Test func aCopyThatIsTheCurrentVersionIsNotCalledOlder() async {
        let repo = FakeRepository([.init(2, ["skills/a/SKILL.md": "new"]), .init(1, ["skills/a/SKILL.md": "old"])])
        #expect(await repo.trees().origin(of: local(["SKILL.md": "new"]), at: "skills/a", in: source) == .unclear)
    }

    // MARK: An incomplete answer

    @Test func aLongHistoryIsNotCalledSeen() async {
        let repo = FakeRepository((1...11).reversed().map { .init($0, ["skills/a/SKILL.md": "\($0)"]) })
        #expect(await repo.trees().origin(of: local(["SKILL.md": "mine"]), at: "skills/a", in: source) == .unclear)
        #expect(repo.asked.count == 11)
        // A version past the ones looked at can't be told either; the oldest looked at can.
        #expect(await repo.trees().origin(of: local(["SKILL.md": "1"]), at: "skills/a", in: source) == .unclear)
        #expect(await repo.trees().origin(of: local(["SKILL.md": "2"]), at: "skills/a", in: source) == .older(FakeRepository.date(2)))
        // Exactly as many as are looked at is all of them.
        let ten = FakeRepository((1...10).reversed().map { .init($0, ["skills/a/SKILL.md": "\($0)"]) })
        #expect(await ten.trees().origin(of: local(["SKILL.md": "mine"]), at: "skills/a", in: source) == .noVersion(of: 10))
    }

    @Test(arguments: [403, 404, 500, 0], [0, 1, 2, 3])
    func aQuestionWithoutAnAnswerSaysNothing(status: Int, question: Int) async {
        let repo = FakeRepository([
            .init(3, ["skills/a/SKILL.md": "three"]), .init(2, ["skills/a/SKILL.md": "two"]), .init(1, ["README.md": "r"]),
        ])
        repo.failing = (question, status)
        let origin = await repo.trees().origin(of: local(["SKILL.md": "mine"]), at: "skills/a", in: source)
        // Never "none of the versions". A version not found is a folder that wasn't there.
        #expect(origin == nil || origin == .unclear)
        if status != 404 { #expect(origin == nil && repo.asked.count == question + 1) }
    }

    @Test func whatACommitLeftIsAskedForOnlyOnce() async {
        let commits: [FakeRepository.Commit] = [
            .init(4, ["skills/new/SKILL.md": "four"]),
            .init(3, ["skills/new/SKILL.md": "two"], renamed: ["skills/new/SKILL.md": "old/a/SKILL.md"]),
            .init(2, ["old/a/SKILL.md": "two"]), .init(1, ["old/a/SKILL.md": "one"]),
        ]
        let budget = GitHubBudget()
        let repo = FakeRepository(commits)
        repo.failing = (5, 403)
        #expect(await repo.trees(budget: budget).origin(of: local(["SKILL.md": "mine"]), at: "skills/new", in: source) == nil)
        // Later, with a new budget for the hour: only the list, which can have grown, and what was never answered.
        let later = FakeRepository(commits)
        let fresh = GitHubBudget()
        for asked in repo.asked.prefix(5) { await fresh.store(asked.url, etag: "e", data: await budget.cached(asked.url)!.data) }
        #expect(await later.trees(budget: fresh).origin(of: local(["SKILL.md": "mine"]), at: "skills/new", in: source) == .noVersion(of: 3))
        #expect(later.asked.first?.short == "commits?path=skills/new&per_page=11")
        #expect(later.asked.dropFirst().map(\.short) == [repo.asked[5].short, "git/trees/\(sha(1)):old/a?recursive=1"])
    }

    @Test func nothingIsAskedWhileGitHubHasSaidToWait() async {
        let repo = FakeRepository([.init(1, ["skills/a/SKILL.md": "one"])])
        let budget = GitHubBudget()
        await budget.wait(until: Date().addingTimeInterval(600))
        #expect(await repo.trees(budget: budget).origin(of: local(["SKILL.md": "mine"]), at: "skills/a", in: source) == nil)
        #expect(repo.asked.isEmpty)
    }

    @Test func aFolderThatWentAndCameBackIsNotCalledSeen() async {
        let repo = FakeRepository([
            .init(4, ["skills/a/SKILL.md": "four"]), .init(3, ["README.md": "r"]), .init(2, ["skills/a/SKILL.md": "two"]), .init(1, ["README.md": "r"]),
        ])
        #expect(await repo.trees().origin(of: local(["SKILL.md": "mine"]), at: "skills/a", in: source) == .unclear)
        #expect(await repo.trees().origin(of: local(["SKILL.md": "two"]), at: "skills/a", in: source) == .older(FakeRepository.date(2)))
    }

    // MARK: Moved

    @Test func followsASkillToTheFolderItWasMovedFrom() async {
        let commits: [FakeRepository.Commit] = [
            .init(4, ["skills/new/SKILL.md": "four"]),
            .init(3, ["skills/new/SKILL.md": "two"], renamed: ["skills/new/SKILL.md": "old/a/SKILL.md"]),
            .init(2, ["old/a/SKILL.md": "two"]),
            .init(1, ["old/a/SKILL.md": "one"]),
        ]
        let repo = FakeRepository(commits)
        #expect(await repo.trees().origin(of: local(["SKILL.md": "one"]), at: "skills/new", in: source) == .older(FakeRepository.date(1)))
        #expect(repo.asked.map(\.short).contains("commits?path=old/a&per_page=9&sha=\(sha(2))"))
        #expect(await FakeRepository(commits).trees().origin(of: local(["SKILL.md": "mine"]), at: "skills/new", in: source) == .noVersion(of: 3))
    }

    @Test func aMoveThatCannotBeFollowedIsUnclear() async {
        // Another skill went in the same commit: it may be this one, rewritten.
        let rewritten = FakeRepository([
            .init(2, ["skills/new/SKILL.md": "all new"]), .init(1, ["old/a/SKILL.md": "one"]),
        ])
        #expect(await rewritten.trees().origin(of: local(["SKILL.md": "mine"]), at: "skills/new", in: source) == .unclear)
        // It came with a merge, whose other side isn't in the list.
        let merged = FakeRepository([
            .init(3, ["skills/a/SKILL.md": "one"], parents: [2, 1]), .init(2, ["README.md": "r"]), .init(1, ["README.md": "q"]),
        ])
        #expect(await merged.trees().origin(of: local(["SKILL.md": "mine"]), at: "skills/a", in: source) == .unclear)
    }

    // MARK: The top of the repository, a ref, a private repository

    @Test func aSkillAtTheTopIsToldFromTheListAlone() async {
        let repo = FakeRepository((1...40).reversed().map { .init($0, ["SKILL.md": "\($0)", "docs/x.md": "x"]) })
        #expect(await repo.trees().origin(of: local(["SKILL.md": "7", "docs/x.md": "x"]), at: nil, in: source) == .older(FakeRepository.date(7)))
        #expect(repo.asked.map(\.short) == ["commits?per_page=100"])
        #expect(await repo.trees().origin(of: local(["SKILL.md": "mine"]), at: "", in: source) == .unclear)
    }

    @Test func aSkillAtTheTopMayStartAfterTheRepositoryDid() async {
        let repo = FakeRepository([
            .init(3, ["SKILL.md": "three"]), .init(2, ["SKILL.md": "two", "README.md": "r"]), .init(1, ["README.md": "r"]),
        ])
        #expect(await repo.trees().origin(of: local(["SKILL.md": "mine"]), at: nil, in: source) == .noVersion(of: 2))
        let moved = FakeRepository([
            .init(2, ["SKILL.md": "one"], renamed: ["SKILL.md": "skill/SKILL.md"]), .init(1, ["skill/SKILL.md": "one", "skill/b.md": "b"]),
        ])
        #expect(await moved.trees().origin(of: local(["SKILL.md": "one", "b.md": "b"]), at: nil, in: source) == .older(FakeRepository.date(1)))
    }

    @Test func asksFromTheLinkedRef() async {
        let repo = FakeRepository([.init(2, ["skills/a/SKILL.md": "two"]), .init(1, ["skills/a/SKILL.md": "one"])])
        let branch = UpstreamSource(owner: "o", repository: "skills", ref: "feature/x")
        #expect(await repo.trees().origin(of: local(["SKILL.md": "one"]), at: "skills/a", in: branch) == .older(FakeRepository.date(1)))
        #expect(repo.asked.first?.short == "commits?path=skills/a&per_page=11&sha=feature/x")
    }

    @Test func aPrivateRepositoryIsAskedAsTheReaderAndAPublicOneIsNot() async {
        let commits: [FakeRepository.Commit] = [.init(2, ["skills/a/SKILL.md": "two"]), .init(1, ["skills/a/SKILL.md": "one"])]
        let copy = local(["SKILL.md": "one"])
        let hidden = FakeRepository(commits)
        #expect(await hidden.trees(signIn: GitHubSignIn { "t" }).origin(of: copy, at: "skills/a", in: source, isPrivate: true) == .older(FakeRepository.date(1)))
        #expect(hidden.asked.allSatisfy(\.signedIn) && !hidden.asked.isEmpty)
        let open = FakeRepository(commits)
        #expect(await open.trees(signIn: GitHubSignIn { "t" }).origin(of: copy, at: "skills/a", in: source) == .older(FakeRepository.date(1)))
        #expect(open.asked.allSatisfy { !$0.signedIn })
        // Without a sign-in a private one is not asked at all.
        let shut = FakeRepository(commits)
        #expect(await shut.trees().origin(of: copy, at: "skills/a", in: source, isPrivate: true) == nil)
        #expect(shut.asked.isEmpty)
    }

    @Test func aFolderCannotClimbOutOfTheQuestion() async {
        let repo = FakeRepository([.init(1, ["skills/a/SKILL.md": "one"])])
        #expect(await repo.trees().origin(of: local(["SKILL.md": "x"]), at: "../x", in: source) == nil)
        #expect(repo.asked.isEmpty)
        #expect(GitHubTrees.folderRequest("a", at: "main", in: source) == nil)
        #expect(GitHubTrees.historyRequest("", in: source) == nil)
    }

    // MARK: Helpers

    private func sha(_ number: Int) -> String { FakeRepository.sha(number) }

    private func local(_ files: [String: String], executable: Set<String> = []) -> LocalSkill {
        let entries = files.sorted { $0.key < $1.key }.map { path, text -> GitTreeHash.Entry in
            let data = Data(text.utf8)
            return GitTreeHash.Entry(path: path, kind: executable.contains(path) ? .executable : .file, size: data.count,
                                     objectID: GitTreeHash.objectID(type: "blob", body: data).hex,
                                     lineEndingObjectID: GitTreeHash.lineFeedsOnly(data).map { GitTreeHash.objectID(type: "blob", body: $0).hex })
        }
        return LocalSkill(name: "a", treeID: GitTreeHash.treeID(ofFiles: entries)!, entries: entries, skillFile: files["SKILL.md"].map { Data($0.utf8) })
    }
}

/// A repository with a straight history, newest first, that answers as GitHub does.
private final class FakeRepository: Sendable {
    struct Commit {
        let number: Int
        let files: [String: String]
        let renamed: [String: String]
        let parents: [Int]?

        init(_ number: Int, _ files: [String: String], renamed: [String: String] = [:], parents: [Int]? = nil) {
            (self.number, self.files, self.renamed, self.parents) = (number, files, renamed, parents)
        }

        func inside(_ folder: String) -> [String: String] {
            folder.isEmpty ? files : Dictionary(uniqueKeysWithValues: files.filter { $0.key.hasPrefix(folder + "/") }
                .map { (String($0.key.dropFirst(folder.count + 1)), $0.value) })
        }
    }

    struct Asked { let url: String; let short: String; let host: String?; let signedIn: Bool }

    private struct State { var asked: [Asked] = []; var failing: (question: Int, status: Int)? }
    private let commits: [Commit]
    private let state = Mutex(State())

    init(_ commits: [Commit]) { self.commits = commits }

    var asked: [Asked] { state.withLock { $0.asked } }
    /// The question, counted from 0, that gets this status instead of its answer; 0 is no connection.
    var failing: (Int, Int)? {
        get { state.withLock { $0.failing } }
        set { state.withLock { $0.failing = newValue } }
    }

    static func sha(_ number: Int) -> String { String(format: "%040x", number) }
    static func date(_ number: Int) -> Date { Date(timeIntervalSince1970: 1_780_000_000 + Double(number) * 86_400) }

    func trees(budget: GitHubBudget = GitHubBudget(), signIn: GitHubSignIn? = nil) -> GitHubTrees {
        GitHubTrees(transport: { [self] in try answer($0) }, budget: budget, signIn: signIn)
    }

    private func answer(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let short = url.absoluteString.removingPercentEncoding!.replacingOccurrences(of: "https://api.github.com/repos/o/skills/", with: "")
        let failure = state.withLock { state -> Int? in
            state.asked.append(Asked(url: url.absoluteString, short: short, host: url.host, signedIn: request.value(forHTTPHeaderField: "Authorization") != nil))
            return state.failing.flatMap { $0.question == state.asked.count - 1 ? $0.status : nil }
        }
        func reply(_ status: Int, _ body: Any = [String: Any]()) throws -> (Data, HTTPURLResponse) {
            (try JSONSerialization.data(withJSONObject: body),
             HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: status == 403 ? ["x-ratelimit-remaining": "0"] : ["etag": "e"])!)
        }
        if let failure {
            if failure == 0 { throw URLError(.notConnectedToInternet) }
            return try reply(failure)
        }
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value!) })
        if short.hasPrefix("commits?") {
            let path = query["path"] ?? ""
            var from = commits[...]
            if let start = query["sha"], let index = commits.firstIndex(where: { Self.sha($0.number) == start }) { from = commits[index...] }
            let touching = from.indices.filter { index in
                let before = index + 1 < commits.count ? commits[index + 1].inside(path) : [:]
                return commits[index].inside(path) != before
            }
            return try reply(200, touching.prefix(Int(query["per_page"]!)!).map(listed))
        }
        if short.hasPrefix("commits/") {
            let index = commits.firstIndex { short.hasSuffix(Self.sha($0.number)) }!
            let commit = commits[index]
            let before = index + 1 < commits.count ? commits[index + 1].files : [:]
            var files: [[String: String]] = []
            for (path, text) in commit.files where before[path] != text {
                if let old = commit.renamed[path] {
                    files.append(["filename": path, "status": "renamed", "previous_filename": old])
                } else {
                    files.append(["filename": path, "status": before[path] == nil ? "added" : "modified"])
                }
            }
            for path in before.keys where commit.files[path] == nil && !commit.renamed.values.contains(path) {
                files.append(["filename": path, "status": "removed"])
            }
            return try reply(200, ["files": files])
        }
        let name = short.dropFirst("git/trees/".count).prefix { $0 != "?" }.split(separator: ":", maxSplits: 1)
        let commit = commits.first { Self.sha($0.number) == name[0] }!
        let files = commit.inside(name.count > 1 ? String(name[1]) : "")
        return files.isEmpty ? try reply(404) : try reply(200, ["sha": Self.sha(commit.number), "truncated": false, "tree": Self.listing(files)])
    }

    private func listed(_ index: Int) -> [String: Any] {
        let commit = commits[index]
        let parents = commit.parents ?? (index + 1 < commits.count ? [commits[index + 1].number] : [])
        let date = ISO8601DateFormatter().string(from: Self.date(commit.number))
        let entries = commit.files.map { path, text in
            GitTreeHash.Entry(path: path, kind: .file, size: 0, objectID: GitTreeHash.objectID(type: "blob", body: Data(text.utf8)).hex)
        }
        return ["sha": Self.sha(commit.number), "parents": parents.map { ["sha": Self.sha($0)] },
                "commit": ["message": "", "author": ["date": date], "tree": ["sha": GitTreeHash.treeID(ofFiles: entries)!]]]
    }

    /// Files and folders, as GitHub's recursive listing has them.
    private static func listing(_ files: [String: String]) -> [[String: String]] {
        var items = files.map { path, text in
            ["path": path, "mode": "100644", "type": "blob", "sha": GitTreeHash.objectID(type: "blob", body: Data(text.utf8)).hex]
        }
        for folder in Set(files.keys.compactMap { $0.contains("/") ? String($0.split(separator: "/")[0]) : nil }) {
            let inside = files.filter { $0.key.hasPrefix(folder + "/") }.map { path, text in
                GitTreeHash.Entry(path: String(path.dropFirst(folder.count + 1)), kind: .file, size: 0,
                                  objectID: GitTreeHash.objectID(type: "blob", body: Data(text.utf8)).hex)
            }
            items.append(["path": folder, "mode": "040000", "type": "tree", "sha": GitTreeHash.treeID(ofFiles: inside)!])
        }
        return items
    }
}
