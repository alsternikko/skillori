import Foundation
import Testing
@testable import SkilloriCore

@Suite struct SourceCatalogTests {
    let source = UpstreamSource(owner: "o", repository: "skills")
    let home = "/Users/x"

    private func tree(_ folders: [String], truncated: Bool = false) -> SourceTree {
        SourceTree(rootHash: "root", folders: [:], skillFolders: folders.sorted(), truncated: truncated,
                   files: Dictionary(uniqueKeysWithValues: folders.map {
                       ($0.isEmpty ? "SKILL.md" : $0 + "/SKILL.md", SourceFile(id: "blob-" + $0, mode: "100644"))
                   }))
    }

    private func listed(_ folders: [String]) -> [String] { SkillListing.skills(in: tree(folders), of: source).map(\.subpath) }

    // MARK: The list

    @Test func takesTheFoldersMadeForSkills() {
        #expect(listed(["skills/a", "skills/group/b", "docs/example/c"]) == ["skills/a", "skills/group/b"])
        #expect(listed(["a", "skills/b"]) == ["a", "skills/b"])
    }

    @Test func aSkillAtTheTopIsTheWholeSource() {
        let skills = SkillListing.skills(in: tree(["", "skills/a"]), of: source)
        #expect(skills.map(\.subpath) == [""])
        #expect(skills.first?.folderName == "skills")
    }

    @Test func copiesForOtherAgentsAreOneSkill() {
        #expect(listed([".agents/skills/x", ".claude/skills/x", ".cursor/skills/x"]) == [".agents/skills/x"])
        // Next to a skills folder, an agent's own folder is the authors' tools.
        #expect(listed(["skills/x", ".claude/skills/release"]) == ["skills/x"])
    }

    @Test func looksElsewhereOnlyWhenTheUsualFoldersAreEmpty() {
        #expect(listed(["twombly/skills/twombly", "a/node_modules/b"]) == ["twombly/skills/twombly"])
        #expect(listed(["a/b/c/d/e/f"]) == [])
    }

    @Test func aSkillInsideAnotherIsPartOfIt() {
        #expect(listed(["skills/a", "skills/a/examples/b"]) == ["skills/a"])
    }

    // MARK: What is new

    @Test func theFirstListIsNoNews() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        #expect(catalog.offered.count == 2)
        #expect(catalog.unsettled.isEmpty)
    }

    @Test func aSkillThatTurnsUpLaterIsNewUntilSettled() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/a"]), of: source, at: .now)
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        #expect(catalog.unsettled.map(\.folderName) == ["b"])
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        #expect(catalog.unsettled.map(\.folderName) == ["b"])
        catalog.settle(catalog.unsettled)
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        #expect(catalog.unsettled.isEmpty)
    }

    @Test func movingOrComingBackIsNotNew() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        catalog.take(tree(["skills/a"]), of: source, at: .now)
        catalog.take(tree(["skills/a", "skills/group/B"]), of: source, at: .now)
        #expect(catalog.unsettled.isEmpty)
        #expect(catalog.offered.map(\.subpath) == ["skills/a", "skills/group/B"])
    }

    @Test func aNewSkillTheSourceTakesBackIsForgotten() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/a"]), of: source, at: .now)
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        catalog.take(tree(["skills/a"]), of: source, at: .now)
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        #expect(catalog.unsettled.isEmpty)
    }

    @Test func aListCutShortIsNeverNews() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/a"], truncated: true), of: source, at: .now)
        #expect(catalog.isCutShort)
        #expect(catalog.offered.isEmpty && !catalog.isListed)
        // The first full list after that is the starting point.
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        #expect(catalog.unsettled.isEmpty)
        // And one in between keeps what was known.
        catalog.take(tree(["skills/z"], truncated: true), of: source, at: .now)
        catalog.take(tree(["skills/a", "skills/b", "skills/c"]), of: source, at: .now)
        #expect(catalog.unsettled.map(\.folderName) == ["c"])
    }

    @Test func detailsStayWithTheirTextAndSurviveSaving() throws {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/a"]), of: source, at: .now)
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        catalog.describe("blob-skills/b", as: .init(name: "Bee", summary: "Buzzes."))
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        #expect(catalog.news.first?.title == "Bee")
        let saved = try JSONDecoder().decode(SourceCatalog.self, from: JSONEncoder().encode(catalog))
        #expect(saved == catalog)
        catalog.describe("blob-skills/b", as: .init(name: "Bee", summary: "Buzzes.", isHidden: true))
        #expect(catalog.news.isEmpty)
    }

    @Test func aSkillWaitsUntilItHasBeenRead() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/a"]), of: source, at: .now)
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        #expect(catalog.news.isEmpty && catalog.unsettled.count == 1)
    }

    @Test func anotherBranchOrAnotherLayoutIsNoNews() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/a"]), of: UpstreamSource(owner: "o", repository: "skills", ref: "beta"), at: .now)
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        #expect(catalog.unsettled.isEmpty)
        // A source that was one skill at the top, with more below that were not listed.
        var single = SourceCatalog()
        single.take(tree(["", "skills/a"]), of: source, at: .now)
        single.take(tree(["skills/a"]), of: source, at: .now)
        #expect(single.unsettled.isEmpty)
        single.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        #expect(single.unsettled.map(\.folderName) == ["b"])
    }

    @Test func twoSkillsCanShareAName() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/react/setup"]), of: source, at: .now)
        catalog.take(tree(["skills/react/setup", "skills/vue/setup"]), of: source, at: .now)
        #expect(catalog.unsettled.map(\.subpath) == ["skills/vue/setup"])
        catalog.settle(catalog.unsettled)
        #expect(catalog.unsettled.isEmpty)
    }

    @Test func aNewSkillThatMovesIsStillNew() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/a"]), of: source, at: .now)
        catalog.take(tree(["skills/a", "skills/b"]), of: source, at: .now)
        catalog.take(tree(["skills/a", "skills/group/b"]), of: source, at: .now)
        #expect(catalog.unsettled.map(\.subpath) == ["skills/group/b"])
    }

    @Test func nothingReadableIsSavedOfAPrivateRepository() throws {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/secret-a"]), of: source, isPrivate: true, at: .now)
        catalog.take(tree(["skills/secret-a", "skills/secret-b"]), of: source, isPrivate: true, at: .now)
        let data = try JSONEncoder().encode(catalog)
        #expect(!String(decoding: data, as: UTF8.self).contains("secret"))
        var saved = try JSONDecoder().decode(SourceCatalog.self, from: data)
        #expect(!saved.isListed)
        saved.take(tree(["skills/secret-a", "skills/secret-b"]), of: source, isPrivate: true, at: .now)
        #expect(saved.unsettled.map(\.folderName) == ["secret-b"])
    }

    // MARK: How much the reader hears

    @Test(arguments: [(23, 23, SourceWatch.notify), (15, 15, .notify), (1, 2, .notify), (1, 1, .notify), (0, 0, .notify),
                      (2, 20, .quiet), (1, 53, .quiet), (3, 23, .quiet), (5, 3, .notify)])
    func aSourceStartsByWhatTheReaderHasOfIt(_ have: Int, _ total: Int, _ watch: SourceWatch) {
        #expect(SourceWatch.usual(have: have, of: total) == watch)
    }

    @Test func theReadersChoiceIsSavedPrivateOrNot() throws {
        for isPrivate in [false, true] {
            var catalog = SourceCatalog()
            catalog.take(tree(["skills/a"]), of: source, isPrivate: isPrivate, at: .now)
            #expect(try JSONDecoder().decode(SourceCatalog.self, from: JSONEncoder().encode(catalog)).watch == nil)
            catalog.watch = .off
            #expect(try JSONDecoder().decode(SourceCatalog.self, from: JSONEncoder().encode(catalog)).watch == .off)
        }
    }

    @Test func aChoiceFromALaterVersionIsNoChoice() throws {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/a"]), of: source, at: .now)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(catalog)) as! [String: Any]
        json["watch"] = "loud"
        let saved = try JSONDecoder().decode(SourceCatalog.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(saved.watch == nil && saved.isListed)
    }

    @Test func readsNameAndSummaryAsPlainText() {
        let file = "---\nname: ui-research\ndescription: >\n  Research a UI\n  question.\u{1B}[31m\nmetadata:\n  internal: false\n---\nBody"
        let detail = OfferedSkill.Detail(skillFile: Data(file.utf8), folderName: "x")
        #expect(detail.name == "ui-research")
        #expect(detail.summary == "Research a UI question. [31m")
        #expect(!detail.isHidden)
        let inside = "---\nname: a\ndescription: b\nmetadata:\n  author: me\n  internal: true\n---\n"
        #expect(OfferedSkill.Detail(skillFile: Data(inside.utf8), folderName: "x").isHidden)
        #expect(OfferedSkill.Detail(skillFile: Data("no front matter".utf8), folderName: "x").isHidden)
    }

    // MARK: Adding

    private func skill(_ subpath: String, name: String? = nil) -> OfferedSkill {
        OfferedSkill(subpath: subpath, folderName: (subpath as NSString).lastPathComponent, fileID: "f",
                     detail: name.map { .init(name: $0, summary: "s") })
    }

    @Test func addsFromTheSkillsOwnFolder() throws {
        let plan = try #require(Adoption.addition(of: skill("skills/b"), from: source, agents: ["claude-code", "codex"], home: home) { _ in [] })
        #expect(plan.leftovers.isEmpty)
        #expect(Adoption.commands(for: [plan], package: "skills@1.7.6").map(\.arguments)
                == [["--yes", "skills@1.7.6", "add", "o/skills/skills/b", "-s", "b", "-a", "claude-code", "codex", "-g", "-y"]])
    }

    @Test func neverWritesOverAnotherSkill() {
        // The installer names the folder after SKILL.md, not after the source's folder.
        let named = skill("skills/b", name: "Other Name")
        func plan(_ skill: OfferedSkill, _ contents: [String: [String]]) -> Adoption? {
            Adoption.addition(of: skill, from: source, agents: ["claude-code"], home: home) { contents[$0] ?? [] }
        }
        #expect(plan(named, ["/Users/x/.claude/skills": ["other-name"]]) == nil)
        #expect(plan(named, ["/Users/x/.agents/skills": ["Other_Name"]]) == nil)
        #expect(plan(named, ["/Users/x/.claude/skills": ["b"]]) != nil)
        // The installer cuts these signs from the ends, so both would be written to `foo`.
        #expect(plan(skill("skills/b", name: "_foo"), ["/Users/x/.claude/skills": ["foo"]]) == nil)
        // It looks for `foo-bar` and doesn't find `foo--bar`: better no button than one that fails.
        #expect(plan(skill("skills/b", name: "foo--bar"), [:]) == nil)
    }

    /// Skillori reads front matter line by line, the installer as YAML. Where they could read
    /// different names the skill is not added, or the installer is given one it won't find.
    @Test(arguments: ["pdf # the reader", "\"pdf\" # c", "\"p\\x64f\"", "&a pdf"])
    func aNameReadInTwoWaysIsNotAdded(_ name: String) {
        let file = "---\nname: \(name)\ndescription: d\n---\n"
        var skill = skill("skills/pdf")
        skill.detail = .init(skillFile: Data(file.utf8), folderName: "pdf")
        let plan = Adoption.addition(of: skill, from: source, agents: ["claude-code"], home: home) { _ in [] }
        #expect(plan == nil)
    }

    @Test func aLongNameIsCheckedWhole() {
        let name = String(repeating: "a", count: 100)
        let detail = OfferedSkill.Detail(skillFile: Data("---\nname: \(name)\ndescription: d\n---\n".utf8), folderName: "x")
        #expect(detail.name.count == 80 && detail.installName == name)
    }

    @Test func aHiddenSkillIsNotAdded() {
        var hidden = skill("skills/b")
        hidden.detail = .init(name: "b", summary: "", isHidden: true)
        #expect(Adoption.addition(of: hidden, from: source, agents: ["codex"], home: home) { _ in [] } == nil)
    }

    @Test func aFolderThatCannotBeAnArgumentIsNotAdded() {
        #expect(Adoption.addition(of: skill("skills/a b"), from: source, agents: ["codex"], home: home) { _ in [] } == nil)
        #expect(Adoption.addition(of: skill("skills/-g"), from: source, agents: ["codex"], home: home) { _ in [] } == nil)
        #expect(Adoption.addition(of: skill("skills/a"), from: source, agents: [], home: home) { _ in [] } == nil)
    }

    @Test func goesWhereMostSkillsFromTheSourceAre() {
        let both = ["\(home)/.agents/skills/a", "\(home)/.claude/skills/a"]
        #expect(Adoption.usualAgents(for: [both, both, both + ["\(home)/.kiro/skills/a"]], home: home) == ["claude-code", "codex"])
        #expect(Adoption.usualAgents(for: [both + ["\(home)/.kiro/skills/a"], both], home: home) == ["claude-code", "codex", "kiro-cli"])
        #expect(Adoption.usualAgents(for: [["/elsewhere/skills/a"]], home: home) == [])
    }

    // MARK: Asking

    @Test func theCheckHandsOverTheListItAlreadyFetched() async {
        let trees = GitHubTrees { request in
            let body = #"{"sha":"c","truncated":false,"tree":[{"path":"skills","type":"tree","sha":"s"},{"path":"skills/a","type":"tree","sha":"aaa"},{"path":"skills/a/SKILL.md","type":"blob","sha":"f"}]}"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let survey = await UpstreamChecker.survey([UpstreamQuestion(key: "a", source: .github(source), subpath: "skills/a", baseline: "aaa")], using: trees)
        #expect(survey.answers["a"]?.state == .upToDate)
        #expect(survey.trees[source]?.skillFolders == ["skills/a"])
    }

    // MARK: A skill taken away

    @Test func aSkillMovedOrRenamedInPlaceIsStillOffered() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/alster-look", "skills/archive/alster-case-page"]), of: source, at: .now)
        #expect(catalog.offers("alster-case-page"))
        #expect(catalog.offers("Alster_Case page"))
        #expect(!catalog.offers("alster-deck"))
    }

    @Test func asksForTheChangeThatTookAFolderAway() async {
        let trees = GitHubTrees { request in
            #expect(request.url?.absoluteString == "https://api.github.com/repos/o/skills/commits?path=skills/alster-case-page&per_page=1")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            let body = #"[{"sha":"3a7","html_url":"https://github.com/o/skills/commit/3a7","commit":{"message":"Remove the alster-case-page skill\n\nIt moved to Figma.\u001b[31m","author":{"date":"2026-12-16T13:48:38Z"}}}]"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let change = await trees.lastChange(of: "skills/alster-case-page", in: source)
        #expect(change?.summary == "Remove the alster-case-page skill")
        #expect(change?.date == ISO8601DateFormatter().date(from: "2026-12-16T13:48:38Z"))
        #expect(change?.url?.absoluteString == "https://github.com/o/skills/commit/3a7")
        #expect(await trees.lastChange(of: "../x", in: source) == nil)
        #expect(await trees.lastChange(of: "skills/a", in: source, isPrivate: true) == nil)
    }

    @Test func aNameLikeTheSkillsIsNotCalledRemoved() {
        var catalog = SourceCatalog()
        catalog.take(tree(["skills/foo-skill", "skills/ui"]), of: source, at: .now)
        #expect(catalog.resembles("foo") && catalog.resembles("FOO_SKILL-v2"))
        #expect(!catalog.resembles("alster-case-page") && !catalog.resembles("u"))
    }

    @Test func aRenameIsAMoveNotARemoval() async {
        let trees = GitHubTrees { request in
            let url = request.url!.absoluteString
            let body = url.hasSuffix("/commits/3a7f00d")
                ? #"{"files":[{"filename":"skills/new-home/foo/SKILL.md","status":"renamed","previous_filename":"skills/foo/SKILL.md"},{"filename":"README.md","status":"modified"}]}"#
                : #"[{"sha":"3a7f00d","commit":{"message":"Move foo","author":{"date":"2026-12-16T13:48:38Z"}}}]"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        #expect(await trees.lastChange(of: "skills/foo", in: source)?.movedTo == "skills/new-home/foo")
        let removed = #"{"files":[{"filename":"skills/foo/SKILL.md","status":"removed"}]}"#
        #expect(SourceChange.movedFolder(of: "skills/foo", in: Data(removed.utf8)) == nil)
        let elsewhere = #"{"files":[{"filename":"skills/foobar/x.md","status":"renamed","previous_filename":"skills/foobar/y.md"}]}"#
        #expect(SourceChange.movedFolder(of: "skills/foo", in: Data(elsewhere.utf8)) == nil)
        let toTheTop = #"{"files":[{"filename":"SKILL.md","status":"renamed","previous_filename":"skills/foo/SKILL.md"}]}"#
        #expect(SourceChange.movedFolder(of: "skills/foo", in: Data(toTheTop.utf8)) == "")
        #expect(GitHubTrees.commitRequest("../x", in: source) == nil)
    }

    @Test func aChangeLinksOnlyToGitHub() {
        let body = #"[{"html_url":"https://evil.example/x","commit":{"message":"  ","author":{"date":"2026-12-16T13:48:38Z"}}},{}]"#
        #expect(SourceChange.latest(in: Data(body.utf8)) == nil)
        let other = #"[{"html_url":"https://evil.example/x","commit":{"message":"Tidy","committer":{"date":"2026-12-16T13:48:38Z"}}}]"#
        #expect(SourceChange.latest(in: Data(other.utf8))?.url == nil)
        #expect(SourceChange.latest(in: Data("[]".utf8)) == nil)
    }

    @Test func readsOneFileAndSaysNothingAboutTheReader() async {
        let trees = GitHubTrees { request in
            #expect(request.url?.absoluteString == "https://raw.githubusercontent.com/o/skills/HEAD/skills/a/SKILL.md")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            return (Data("x".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        #expect(await trees.skillFile(of: skill("skills/a"), in: source) == Data("x".utf8))
        #expect(await trees.skillFile(of: skill("../a"), in: source) == nil)
        #expect(await trees.skillFile(of: skill("skills/a"), in: source, isPrivate: true) == nil)
        #expect(OfferedSkill(subpath: "a", folderName: "a", fileID: "c1b0730e0133417ecf5a8b0fc8d5f5ab8d0e5d1a").isItsFile(Data("x".utf8)) == false)
        #expect(OfferedSkill(subpath: "a", folderName: "a", fileID: "587be6b4c3f93f93c489c0111bba5596147a26cb").isItsFile(Data("x\n".utf8)))
    }
}
