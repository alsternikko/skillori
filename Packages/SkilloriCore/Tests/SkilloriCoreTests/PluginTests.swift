import Foundation
import Testing
@testable import SkilloriCore

@Suite struct PluginTests {
    /// A `.claude/plugins` folder like the one Claude Code writes, in miniature.
    private func makePlugins() throws -> TempTree {
        let home = try TempTree()
        try home.file(".claude/plugins/installed_plugins.json", """
        {"version":2,"plugins":{
          "inrepo@market":[{"scope":"user","installPath":"\(home.root.path)/.claude/plugins/cache/market/inrepo/1.0.0","version":"1.0.0","gitCommitSha":"old"}],
          "pinned@market":[{"scope":"project","projectPath":"/p","installPath":"\(home.root.path)/.claude/plugins/cache/market/pinned/2.0.0","version":"2.0.0","gitCommitSha":"aaa"}],
          "versioned@market":[{"scope":"user","installPath":"\(home.root.path)/.claude/plugins/cache/market/versioned/1.0","version":"1.0"}]
        }}
        """)
        try home.file(".claude/plugins/known_marketplaces.json", """
        {"market":{"source":{"source":"github","repo":"acme/market"},"installLocation":"\(home.root.path)/.claude/plugins/marketplaces/market"}}
        """)
        try home.file(".claude/plugins/marketplaces/market/.claude-plugin/marketplace.json", Self.manifest(pinned: "aaa", version: "1.0"))
        try home.skill(".claude/plugins/cache/market/inrepo/1.0.0/skills/one", name: "one")
        try home.skill(".claude/plugins/cache/market/pinned/2.0.0/skills/two", name: "two")
        return home
    }

    static func manifest(pinned: String, version: String) -> String {
        """
        {"name":"market","plugins":[
          {"name":"inrepo","source":"./plugins/inrepo"},
          {"name":"pinned","source":{"source":"git-subdir","url":"https://github.com/acme/other.git","path":"plugins/p","sha":"\(pinned)"}},
          {"name":"versioned","source":{"source":"url","url":"https://example.com/x.git"},"version":"\(version)"}
        ]}
        """
    }

    @Test func readsWhatClaudeCodeRecords() throws {
        let home = try makePlugins()
        defer { home.remove() }
        let records = ClaudePlugins.records(in: home.root.appendingPathComponent(".claude/plugins"))
        #expect(records.count == 3)
        let inrepo = records.first { $0.id == "inrepo@market" }
        #expect(inrepo?.marketplaceRepository == "acme/market")
        #expect(inrepo?.origin == .inMarketplace(path: "plugins/inrepo"))
        #expect(inrepo?.commit == "old")
        let pinned = records.first { $0.id == "pinned@market" }
        #expect(pinned?.origin == .repository(owner: "acme", repository: "other", path: "plugins/p", pinned: "aaa"))
        #expect(pinned?.scope == "project")
        #expect(pinned?.projectPath == "/p")
    }

    @Test func discoveryTiesSkillsToTheirPlugin() throws {
        let home = try makePlugins()
        defer { home.remove() }
        let inventory = DiscoveryEngine(home: home.root).scan()
        #expect(inventory.installations.first { $0.displayName == "one" }?.plugin?.id == "inrepo@market")
        #expect(inventory.installations.first { $0.displayName == "two" }?.plugin?.id == "pinned@market")
    }

    @Test func pathsThatLeaveTheRepositoryAreRefused() {
        #expect(PluginOrigin.normalizedPath("./") == "")
        #expect(PluginOrigin.normalizedPath("./plugins/x/") == "plugins/x")
        #expect(PluginOrigin.normalizedPath("../elsewhere") == nil)
        #expect(PluginOrigin.parse("../x") == .other)
    }

    @Test func comparesEachKindOfPluginWithWhatItsMarketplaceSaysNow() async throws {
        let home = try makePlugins()
        defer { home.remove() }
        let records = ClaudePlugins.records(in: home.root.appendingPathComponent(".claude/plugins"))
        let asked = Asked()
        let trees = GitHubTrees { request in
            await asked.add(request.url!.path)
            let url = request.url!
            // The folder was "f-old" at the installed commit and is "f-new" now.
            let folder = url.path.hasSuffix("/trees/old") ? "f-old" : "f-new"
            let body = #"{"sha":"root","truncated":false,"tree":[{"path":"plugins/inrepo","type":"tree","sha":"\#(folder)"}]}"#
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:])!)
        }
        let checker = PluginChecker(trees: trees) { repository, _ in
            #expect(repository == "acme/market")
            return .success(Data(Self.manifest(pinned: "bbb", version: "1.1").utf8))
        }
        var baselines: [String: String] = [:]
        let answers = await checker.check(records, baselines: &baselines)
        #expect(answers["inrepo@market"] == .updateAvailable(upstreamHash: "f-new"))
        #expect(answers["pinned@market"] == .updateAvailable(upstreamHash: "bbb"))
        #expect(answers["versioned@market"] == .updateAvailable(upstreamHash: "1.1"))
        #expect(baselines["tree:acme/market@old#plugins/inrepo"] == "f-old")

        // The installed commit's folder never changes, so a second check does not ask for it again.
        var again = baselines
        _ = await checker.check(records, baselines: &again)
        #expect(await asked.paths.filter { $0.hasSuffix("/trees/old") }.count == 1)
    }

    /// A plugin at the top of its marketplace's repository with a version, like FLORA's: new
    /// commits under the same version are "already at the latest version" to Claude Code.
    @Test func aVersionedPluginInItsMarketplaceGoesByVersion() async throws {
        let home = try TempTree()
        defer { home.remove() }
        try home.file(".claude/plugins/installed_plugins.json", """
        {"version":2,"plugins":{
          "kit@kit":[{"scope":"user","installPath":"\(home.root.path)/.claude/plugins/cache/kit/kit/0.11.5","version":"0.11.5","gitCommitSha":"ed201f195ccb8b26bea450ee6a9fefa7614a0318"}],
          "bare@kit":[{"scope":"user","installPath":"\(home.root.path)/.claude/plugins/cache/kit/bare/ed201f195ccb","version":"ed201f195ccb","gitCommitSha":"ed201f195ccb8b26bea450ee6a9fefa7614a0318"}]
        }}
        """)
        try home.file(".claude/plugins/known_marketplaces.json", """
        {"kit":{"source":{"source":"github","repo":"acme/kit"},"installLocation":"\(home.root.path)/.claude/plugins/marketplaces/kit"}}
        """)
        let manifest = #"{"name":"kit","plugins":[{"name":"kit","source":"./","version":"0.11.5"},{"name":"bare","source":"./bare"}]}"#
        try home.file(".claude/plugins/marketplaces/kit/.claude-plugin/marketplace.json", manifest)
        let records = ClaudePlugins.records(in: home.root.appendingPathComponent(".claude/plugins"))
        let trees = GitHubTrees { request in
            let url = request.url!
            let old = url.path.hasSuffix("/trees/ed201f195ccb8b26bea450ee6a9fefa7614a0318")
            let body = #"{"sha":"\#(old ? "r-old" : "r-new")","truncated":false,"tree":[{"path":"bare","type":"tree","sha":"\#(old ? "b-old" : "b-new")"}]}"#
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:])!)
        }
        func check(pluginJSON: String) async -> [String: UpstreamState] {
            let checker = PluginChecker(trees: trees) { _, path in
                path == ".claude-plugin/plugin.json" ? .success(Data(pluginJSON.utf8)) : .success(Data(manifest.utf8))
            }
            var baselines: [String: String] = [:]
            return await checker.check(records, baselines: &baselines)
        }
        let same = await check(pluginJSON: #"{"name":"kit","version":"0.11.5"}"#)
        #expect(same["kit@kit"] == .upToDate)
        // Without a version Claude Code records the commit, so the files decide.
        #expect(same["bare@kit"] == .updateAvailable(upstreamHash: "b-new"))
        let newer = await check(pluginJSON: #"{"name":"kit","version":"0.11.6"}"#)
        #expect(newer["kit@kit"] == .updateAvailable(upstreamHash: "0.11.6"))
    }

    @Test func aPluginTheMarketplaceDroppedIsNotCalledCurrent() async throws {
        let home = try makePlugins()
        defer { home.remove() }
        let records = ClaudePlugins.records(in: home.root.appendingPathComponent(".claude/plugins"))
        let checker = PluginChecker(trees: GitHubTrees { _ in throw URLError(.notConnectedToInternet) }) { _, _ in
            .success(Data(#"{"plugins":[]}"#.utf8))
        }
        var baselines: [String: String] = [:]
        let answers = await checker.check(records, baselines: &baselines)
        #expect(answers["pinned@market"] == .cannotCheck(.folderGone))
    }
}

@Suite struct GitHubBudgetTests {
    @Test func asksConditionallyAndUsesTheCachedAnswerWhenUnchanged() async throws {
        let seen = Asked()
        let trees = GitHubTrees { request in
            let url = request.url!
            await seen.add(request.value(forHTTPHeaderField: "If-None-Match") ?? "-")
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"" {
                return (Data(), HTTPURLResponse(url: url, statusCode: 304, httpVersion: nil, headerFields: [:])!)
            }
            let body = #"{"sha":"root","tree":[]}"#
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"v1\""])!)
        }
        let source = UpstreamSource(owner: "o", repository: "r")
        let first = try await trees.tree(of: source).get()
        let second = try await trees.tree(of: source).get()
        #expect(first == second)
        #expect(await seen.paths == ["-", "\"v1\""])
    }

    @Test func stopsAskingOnceGitHubSaysToWait() async {
        let count = Asked()
        let trees = GitHubTrees { request in
            await count.add(request.url!.path)
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil,
                                            headerFields: ["x-ratelimit-remaining": "0", "x-ratelimit-reset": "\(Int(Date().timeIntervalSince1970) + 600)"])!)
        }
        let questions = (0..<10).map {
            UpstreamQuestion(key: "\($0)", source: .github(UpstreamSource(owner: "o", repository: "r\($0)")), subpath: nil, baseline: "x")
        }
        let answers = await UpstreamChecker.check(questions, using: trees)
        #expect(answers.values.allSatisfy { $0 == .cannotCheck(.rateLimited) })
        // At most the first batch was sent before the answer to wait arrived.
        #expect(await count.paths.count <= UpstreamChecker.maxConcurrent)
    }

    @Test func remembersAnswersAndTheWaitAcrossARestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("budget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let seen = Asked()
        let transport: GitHubTrees.Transport = { request in
            let url = request.url!
            await seen.add(request.value(forHTTPHeaderField: "If-None-Match") ?? "-")
            if url.path.contains("/busy/") {
                return (Data(), HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil,
                                                headerFields: ["x-ratelimit-remaining": "0", "x-ratelimit-reset": "\(Int(Date().timeIntervalSince1970) + 600)"])!)
            }
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"" {
                return (Data(), HTTPURLResponse(url: url, statusCode: 304, httpVersion: nil, headerFields: [:])!)
            }
            return (Data(#"{"sha":"root","tree":[]}"#.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "\"v1\""])!)
        }
        let source = UpstreamSource(owner: "o", repository: "r")
        let before = GitHubTrees(transport: transport, budget: GitHubBudget(directory: directory))
        let first = try await before.tree(of: source).get()
        _ = await before.tree(of: UpstreamSource(owner: "busy", repository: "r"))

        // A new budget on the same folder, as after a restart.
        let budget = GitHubBudget(directory: directory)
        #expect(await budget.retryAt != nil)
        #expect(await budget.mustWait())
        let after = GitHubTrees(transport: transport, budget: budget)
        if case .failure(.rateLimited) = await after.tree(of: source) {} else { Issue.record("asked GitHub during the wait") }
        #expect(await seen.paths == ["-", "-"])

        // Once the wait is over, the remembered answer makes the question conditional.
        let later = GitHubBudget(directory: directory)
        _ = await later.mustWait(now: Date().addingTimeInterval(3600))
        let second = try await GitHubTrees(transport: transport, budget: later).tree(of: source).get()
        #expect(second == first)
        #expect(await seen.paths == ["-", "-", "\"v1\""])
    }

    @Test func reusesAnAnswerFromMomentsAgoOnlyWhenAllowedTo() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("budget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = Host()
        let budget = GitHubBudget(directory: directory)
        let trees = GitHubTrees(transport: { await host.answer($0) }, budget: budget)
        let source = UpstreamSource(owner: "o", repository: "r")
        // Nothing to reuse yet.
        let first = try await trees.tree(of: source, reusing: 60).get()
        #expect(await host.asked == ["-"])
        // Opened right after: the same list, without asking. Also while GitHub has said to wait.
        #expect(try await trees.tree(of: source, reusing: 60).get() == first)
        await budget.wait(until: Date().addingTimeInterval(0.05))
        #expect(try await trees.tree(of: source, reusing: 60).get() == first)
        #expect(await host.asked == ["-"])
        try await Task.sleep(for: .milliseconds(80))

        // A check asks every time, and its "unchanged" is as good as a new list.
        let question = UpstreamQuestion(key: "a", source: .github(source), subpath: "a", baseline: "a1")
        #expect(await UpstreamChecker.check([question], using: trees) == ["a": .upToDate])
        #expect(await UpstreamChecker.check([question], using: trees) == ["a": .upToDate])
        #expect(await host.asked == ["-", "\"v1\"", "\"v1\""])
        _ = await trees.tree(of: source, reusing: 60)
        #expect(await host.asked.count == 3)

        // Too old, or from a clock that has been set back since.
        let url = try #require(GitHubTrees.request(for: source)?.url?.absoluteString)
        #expect(await budget.recent(url, within: 60, now: Date().addingTimeInterval(30)) != nil)
        #expect(await budget.recent(url, within: 60, now: Date().addingTimeInterval(61)) == nil)
        #expect(await budget.recent(url, within: 60, now: Date().addingTimeInterval(-30)) == nil)

        // After a restart the list is on disk, but how old it is isn't known: ask.
        let later = GitHubTrees(transport: { await host.answer($0) }, budget: GitHubBudget(directory: directory))
        _ = await later.tree(of: source, reusing: 60)
        #expect(await host.asked.count == 4)
    }

    @Test func aRepositoryThatIsGoneIsNotAnsweredFromMomentsAgo() async throws {
        let host = Host()
        let trees = GitHubTrees(transport: { await host.answer($0) })
        let source = UpstreamSource(owner: "o", repository: "r")
        _ = try await trees.tree(of: source).get()
        await host.remove()
        #expect(await trees.tree(of: source) == .failure(.notFound))
        #expect(await trees.tree(of: source, reusing: 60) == .failure(.notFound))
        #expect(await host.asked.count == 3)
    }

    @Test func whatACommitDidIsAskedOnce() async throws {
        let seen = Asked()
        let sha = String(repeating: "c", count: 40)
        let trees = GitHubTrees { request in
            let url = request.url!
            await seen.add(url.lastPathComponent)
            let body = url.lastPathComponent == "commits"
                ? #"[{"sha":"\#(sha)","commit":{"message":"Move a","committer":{"date":"2026-12-01T10:00:00Z"}}}]"#
                : #"{"files":[{"filename":"b/SKILL.md","status":"renamed","previous_filename":"a/SKILL.md"}]}"#
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["ETag": "e"])!)
        }
        let source = UpstreamSource(owner: "o", repository: "r")
        #expect(await trees.lastChange(of: "a", in: source)?.movedTo == "b")
        #expect(await trees.lastChange(of: "a", in: source)?.movedTo == "b")
        // The latest change may be another one now; what this one did stays the same.
        #expect(await seen.paths == ["commits", sha, "commits"])
    }

    @Test func asksAFewSourcesAtATime() async {
        let gauge = Gauge()
        let trees = GitHubTrees { request in
            await gauge.enter()
            try? await Task.sleep(for: .milliseconds(20))
            await gauge.leave()
            return (Data(#"{"sha":"root","tree":[]}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!)
        }
        let questions = (0..<12).map {
            UpstreamQuestion(key: "\($0)", source: .github(UpstreamSource(owner: "o", repository: "r\($0)")), subpath: nil, baseline: "root")
        }
        let answers = await UpstreamChecker.check(questions, using: trees)
        #expect(answers.count == 12)
        #expect(await gauge.peak <= UpstreamChecker.maxConcurrent)
    }
}

private actor Asked {
    var paths: [String] = []
    func add(_ path: String) { paths.append(path) }
}

/// A repository with one skill, that answers as GitHub does and notes the ETag each question carried.
private actor Host {
    var asked: [String] = []
    private var isGone = false
    func remove() { isGone = true }
    func answer(_ request: URLRequest) -> (Data, HTTPURLResponse) {
        let etag = request.value(forHTTPHeaderField: "If-None-Match")
        asked.append(etag ?? "-")
        let status = isGone ? 404 : etag == "\"v1\"" ? 304 : 200
        let body = #"{"sha":"root","tree":[{"path":"a","type":"tree","sha":"a1"}]}"#
        return (status == 200 ? Data(body.utf8) : Data(),
                HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["ETag": "\"v1\""])!)
    }
}

private actor Gauge {
    var now = 0
    var peak = 0
    func enter() { now += 1; peak = max(peak, now) }
    func leave() { now -= 1 }
}

@Suite struct AppPluginTests {
    private func makeHome() throws -> TempTree {
        let home = try TempTree()
        // Grok Build (formerly Cursor): one plugin as a git checkout, one plain folder with a manifest.
        let checkout = ".cursor/plugins/cache/cursor-public/vercel/3b472643cbb1a42479d99b0c9a1d27b8bc84aaa7"
        try home.file("\(checkout)/.cursor-plugin/plugin.json", #"{"name":"vercel","version":"0.53.0","repository":"https://github.com/someone/else"}"#)
        try home.file("\(checkout)/.git/config", "[core]\n\tbare = false\n[remote \"origin\"]\n\turl = https://github.com/vercel/vercel-plugin.git\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n")
        try home.file("\(checkout)/.git/HEAD", "3b472643cbb1a42479d99b0c9a1d27b8bc84aaa7\n")
        try home.skill("\(checkout)/skills/deploy", name: "deploy")
        try home.file(".cursor/plugins/cache/cursor-public/gmail/0dda7b576f7bc64af8285d29e6367c33b88c887b/.cursor-plugin/plugin.json",
                      #"{"name":"gmail","version":"1.0.0","repository":"https://github.com/cursor/plugins"}"#)
        // Codex: one from a remote marketplace, one from a local one, and the config.
        try home.file(".codex/plugins/cache/openai-curated/slack/11c74d6b/.codex-plugin/plugin.json",
                      #"{"name":"slack","version":"0.1.2","repository":"https://github.com/openai/plugins"}"#)
        try home.file(".codex/plugins/cache/claude-cowork/finance/1.1.0/.codex-plugin/plugin.json",
                      #"{"name":"finance","version":"1.1.0","repository":"https://github.com/anthropics/x"}"#)
        // Installed from Codex's remote catalog: Codex serves it, whatever the manifest names.
        try home.file(".codex/plugins/cache/openai-curated-remote/gmail/0.1.10/.codex-plugin/plugin.json",
                      #"{"name":"gmail","version":"0.1.10","repository":"https://github.com/openai/plugins"}"#)
        try home.file(".codex/plugins/cache/openai-curated-remote/gmail/.codex-remote-plugin-install.json",
                      #"{"schema_version":1,"remote_plugin_id":"plugin_connector_x"}"#)
        try home.file(".codex/config.toml", """
        model = "secret-is-not-read"
        [marketplaces.claude-cowork]
        source_type = "local"
        [plugins."slack@openai-curated"]
        enabled = false
        [plugins."finance@claude-cowork"]
        enabled = true
        """)
        return home
    }

    @Test func readsCursorCheckoutsAndManifests() throws {
        let home = try makeHome()
        defer { home.remove() }
        let records = AppPlugins.records(of: AppPlugins.cursor, in: home.root.appendingPathComponent(".cursor"))
        let vercel = records.first { $0.name == "vercel" }
        // The checkout's remote wins over what the manifest claims.
        #expect(vercel?.repository == "vercel/vercel-plugin")
        #expect(vercel?.isCheckout == true)
        #expect(vercel?.commit == "3b472643cbb1a42479d99b0c9a1d27b8bc84aaa7")
        #expect(vercel?.version == "0.53.0")
        #expect(vercel?.app == "Grok Build")
        let gmail = records.first { $0.name == "gmail" }
        #expect(gmail?.repository == "cursor/plugins")
        #expect(gmail?.isCheckout == false)
    }

    @Test func readsWhichCodexPluginsAreOnAndWhichMarketplacesAreLocal() throws {
        let home = try makeHome()
        defer { home.remove() }
        let records = AppPlugins.records(of: AppPlugins.codex, in: home.root.appendingPathComponent(".codex"))
        let slack = records.first { $0.name == "slack" }
        #expect(slack?.enabled == false)
        #expect(slack?.repository == "openai/plugins")
        let finance = records.first { $0.name == "finance" }
        #expect(finance?.enabled == true)
        // A local marketplace ships with Codex: nothing to ask, whatever the manifest says.
        #expect(finance?.repository == nil)
        // Nor is there for one from Codex's remote catalog.
        let gmail = records.first { $0.name == "gmail" }
        #expect(gmail?.repository == nil)
        #expect(gmail?.version == "0.1.10")
        // Every plugin folder counts, also one that brings no skill files, such as a remote plugin.
        try home.file(".codex/plugins/cache/openai-curated-remote/calendar/1.2.7/.app.json", "{}")
        #expect(AppPlugins.cacheFolders(in: home.root.appendingPathComponent(".codex"))
                == ["slack@openai-curated", "finance@claude-cowork", "gmail@openai-curated-remote", "calendar@openai-curated-remote"])
    }

    @Test func readsWhichPluginsCodexCountsAsInstalled() throws {
        // What `codex plugin list --json --available` prints, in miniature, after a line a login shell printed.
        let output = """
        Last login: today
        {"installed":[
          {"pluginId":"gmail@openai-curated-remote","name":"gmail","marketplaceName":"openai-curated-remote","version":"0.1.10","installed":true},
          {"pluginId":"finance@claude-cowork","name":"finance","marketplaceName":"claude-cowork","version":"1.1.0","installed":true}
        ],"available":[
          {"pluginId":"slack@openai-curated-remote","name":"slack","version":"0.1.8","installed":false},
          {"pluginId":"slack-lists@openai-curated-remote","name":"slack-lists","version":"1.0.0","installed":false},
          {"pluginId":"calendar@one","name":"calendar","installed":false},
          {"pluginId":"calendar@two","name":"calendar","installed":false}
        ]}
        """
        let parsed = try #require(CodexPluginList.parse(output, names: ["slack", "gmail", "calendar"]))
        #expect(parsed.installed == ["gmail@openai-curated-remote", "finance@claude-cowork"])
        #expect(parsed.offered["slack"] == ["slack@openai-curated-remote"])
        #expect(parsed.offered["slack-lists"] == nil)
        #expect(CodexPluginList.parse("command not found: codex", names: []) == nil)

        let list = CodexPluginList(installed: parsed.installed, offered: parsed.offered,
                                   asked: ["slack@openai-curated", "gmail@openai-curated-remote", "gmail@openai-curated",
                                           "calendar@old"],
                                   askedAt: Date())
        // The folder from the old catalog is left behind, and the new catalog has the plugin.
        #expect(list.isLeftBehind("slack@openai-curated"))
        #expect(list.replacement(for: "slack@openai-curated") == "slack@openai-curated-remote")
        // Codex already has the new one installed: the old folder is left behind, with nothing to add.
        #expect(list.isLeftBehind("gmail@openai-curated"))
        #expect(list.replacement(for: "gmail@openai-curated") == nil)
        #expect(list.installedReplacement(for: "gmail@openai-curated") == "gmail@openai-curated-remote")
        #expect(list.installedReplacement(for: "slack@openai-curated") == nil)
        #expect(!list.isLeftBehind("gmail@openai-curated-remote"))
        // Two other catalogs offer the name and neither is plainly its new home: no guess.
        #expect(list.replacement(for: "calendar@old") == nil)
        // A plugin that arrived after Codex was asked is not judged.
        #expect(!list.isLeftBehind("notion@openai-curated-remote"))
    }

    /// Codex does not always reach its remote catalog. Then it lists only the older catalog:
    /// the remote plugins look uninstalled, and the old catalog offers the same names. That must
    /// not read as the remote plugins being left behind, nor send the reader back to the old copy.
    @Test func codexWithoutItsRemoteCatalogSendsNobodyBack() {
        let list = CodexPluginList(installed: ["google-calendar@openai-curated"],
                                   offered: ["figma": ["figma@openai-curated"], "google-drive": ["google-drive@openai-curated"]],
                                   asked: ["figma@openai-curated-remote", "google-drive@openai-curated-remote",
                                           "google-calendar@openai-curated", "figma@openai-curated"],
                                   askedAt: Date(),
                                   remoteFolders: ["figma@openai-curated-remote", "google-drive@openai-curated-remote"])
        // A folder Codex installed from its remote catalog is never called left behind.
        #expect(!list.isLeftBehind("figma@openai-curated-remote"))
        #expect(!list.isLeftBehind("google-drive@openai-curated-remote"))
        // An older catalog is never offered as the new home, even as the only one.
        let older = CodexPluginList(installed: [], offered: ["figma": ["figma@openai-curated"]],
                                    asked: ["figma@openai-curated-remote"], askedAt: Date())
        #expect(older.isLeftBehind("figma@openai-curated-remote"))
        #expect(older.replacement(for: "figma@openai-curated-remote") == nil)
        // The old copy left behind still finds the catalog that took over.
        let newer = CodexPluginList(installed: [], offered: ["figma": ["figma@openai-curated-remote"]],
                                    asked: ["figma@openai-curated"], askedAt: Date())
        #expect(newer.replacement(for: "figma@openai-curated") == "figma@openai-curated-remote")
    }

    @Test func skillsInsideAPluginGetItsRecord() throws {
        let home = try makeHome()
        defer { home.remove() }
        let skill = DiscoveryEngine(home: home.root).scan().installations.first { $0.displayName == "deploy" }
        #expect(skill?.plugin?.id == "cursor:vercel@cursor-public")
    }

    @Test func comparesVersionsAsNumbers() {
        #expect(PluginChecker.isNewer("0.10.0", than: "0.9.1"))
        #expect(!PluginChecker.isNewer("0.1.15", than: "0.1.23"))
        #expect(!PluginChecker.isNewer("1.0", than: "1.0.0"))
        #expect(PluginChecker.isNewer("v2.0.0", than: "1.9.9"))
        #expect(PluginChecker.isNewer("nightly", than: "beta"))
    }

    @Test func findsTheManifestInTheRepositoryAndComparesItsVersion() async throws {
        let home = try makeHome()
        defer { home.remove() }
        let records = AppPlugins.records(of: AppPlugins.cursor, in: home.root.appendingPathComponent(".cursor"))
            + AppPlugins.records(of: AppPlugins.codex, in: home.root.appendingPathComponent(".codex"))
        let trees = GitHubTrees { request in
            let url = request.url!
            let files: [String] = url.path.contains("/vercel/vercel-plugin/")
                ? [".cursor-plugin/plugin.json"]
                : url.path.contains("/cursor/plugins/") ? ["plugins/gmail/.cursor-plugin/plugin.json", "plugins/drive/.cursor-plugin/plugin.json"]
                : ["plugins/slack/.codex-plugin/plugin.json", "plugins/notion/.codex-plugin/plugin.json"]
            let items = files.map { #"{"path":"\#($0)","type":"blob","sha":"x","mode":"100644"}"# }.joined(separator: ",")
            let body = #"{"sha":"root","truncated":false,"tree":[\#(items)]}"#
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:])!)
        }
        let fetched = Asked()
        let checker = PluginChecker(trees: trees) { repository, path in
            await fetched.add("\(repository)/\(path)")
            let version = repository == "vercel/vercel-plugin" ? "0.55.1" : repository == "cursor/plugins" ? "1.0.0" : "0.1.7"
            return .success(Data(#"{"version":"\#(version)"}"#.utf8))
        }
        var baselines: [String: String] = [:]
        let answers = await checker.check(records, baselines: &baselines)
        #expect(answers["cursor:vercel@cursor-public"] == .updateAvailable(upstreamHash: "0.55.1"))
        #expect(answers["cursor:gmail@cursor-public"] == .upToDate)
        #expect(answers["codex:slack@openai-curated"] == .updateAvailable(upstreamHash: "0.1.7"))
        #expect(answers["codex:finance@claude-cowork"] == .cannotCheck(.unsupported))
        let paths = await fetched.paths
        #expect(paths.contains("cursor/plugins/plugins/gmail/.cursor-plugin/plugin.json"))
        #expect(paths.contains("vercel/vercel-plugin/.cursor-plugin/plugin.json"))
    }
}
