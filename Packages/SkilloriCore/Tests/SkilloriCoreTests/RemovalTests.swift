import Foundation
import Testing
@testable import SkilloriCore

@Suite struct RemovalTests {
    let home = "/Users/x"
    let own = "/Users/x/.agents/skills/old-skill"

    private func plan(_ items: [String: Removal.Item], bindings: [String] = []) -> Removal.Plan {
        var all = items
        if all[own] == nil { all[own] = .folder(resolved: own) }
        return Removal.plan(name: "old-skill", canonical: own, bindings: bindings, home: home) { all[$0] }
    }

    @Test func knowsTheFoldersTheInstallerDeletesFrom() {
        let folders = Removal.installerFolders(home: home)
        #expect(folders.contains("/Users/x/.claude/skills") && folders.contains("/Users/x/.agents/skills")
                && folders.contains("/Users/x/.trae/skills") && folders.contains("/Users/x/.config/opencode/skills"))
        #expect(Set(folders).count == folders.count && folders.count > 60)
        #expect(!folders.contains("/Users/x/.codex/skills"))
        let moved = Removal.installerFolders(home: home, environment: ["CLAUDE_CONFIG_DIR": "/elsewhere/claude", "XDG_CONFIG_HOME": " "])
        #expect(moved.contains("/elsewhere/claude/skills") && moved.contains("/Users/x/.config/goose/skills"))
    }

    @Test func takesTheSkillAndEveryLinkToIt() {
        let result = plan(["/Users/x/.claude/skills/old-skill": .link(leadsTo: own),
                           "/Users/x/.kiro/skills/old-skill": .link(leadsTo: nil),
                           "/Users/x/.codex/skills/old-skill": .link(leadsTo: own)],
                          bindings: ["/Users/x/.codex/skills/old-skill", own])
        #expect(result.folder == own && result.foreign.isEmpty)
        #expect(Set(result.links) == ["/Users/x/.claude/skills/old-skill", "/Users/x/.kiro/skills/old-skill", "/Users/x/.codex/skills/old-skill"])
    }

    @Test func refusesWhenSomethingElseHasTheName() {
        let result = plan(["/Users/x/.trae/skills/old-skill": .folder(resolved: "/Users/x/.trae/skills/old-skill"),
                           "/Users/x/.cursor/skills/old-skill": .link(leadsTo: "/Users/x/mine/old-skill"),
                           "/Users/x/.qwen/skills/old-skill": .other])
        #expect(Set(result.foreign) == ["/Users/x/.trae/skills/old-skill", "/Users/x/.cursor/skills/old-skill", "/Users/x/.qwen/skills/old-skill"])
    }

    @Test func theSameFolderReachedAnotherWayIsTheSkill() {
        let result = plan(["/Users/x/.claude/skills/old-skill": .folder(resolved: own)])
        #expect(result.foreign.isEmpty && result.links.isEmpty)
    }

    @Test func nothingWithoutTheSkillsOwnFolder() {
        let result = Removal.plan(name: "old-skill", canonical: own, bindings: [], home: home) { _ in .link(leadsTo: nil) }
        #expect(result.folder == nil && result.foreign.isEmpty)
    }

    @Test func leavesAFolderTheInstallerOnlyLinksTo() {
        // The reader's working copy, linked into the installer's folder: not the installer's to take.
        let work = "/Users/x/Code/my-skills/old-skill"
        let linked = Removal.plan(name: "old-skill", canonical: work, bindings: [], home: home,
                                  inspect: { [own: .link(leadsTo: work), work: .folder(resolved: work)][$0] },
                                  resolve: { $0 == own ? work : $0 })
        #expect(linked.folder == nil)
        // Linked under another name: the record names one skill and the folder another.
        let renamed = Removal.plan(name: "bar", canonical: "/Users/x/Code/bar", bindings: [], home: home,
                                   inspect: { _ in .folder(resolved: "/Users/x/Code/bar") })
        #expect(renamed.folder == nil)
    }

    @Test func aFolderReachedThroughALinkedParentIsStillTheSkill() {
        let real = "/private/Users/x/.agents/skills/old-skill"
        let result = Removal.plan(name: "old-skill", canonical: real, bindings: [], home: home,
                                  inspect: { $0 == own ? .folder(resolved: real) : nil },
                                  resolve: { $0 == own ? real : $0 })
        #expect(result.folder == own && result.foreign.isEmpty)
    }

    @Test func looksWhereverTheInstallerCouldLook() {
        let folders = Removal.installerFolders(home: home, environments: [["CLAUDE_CONFIG_DIR": "/a"], ["CLAUDE_CONFIG_DIR": "/b"]])
        #expect(folders.contains("/Users/x/.claude/skills") && folders.contains("/a/skills") && folders.contains("/b/skills"))
        #expect(Set(folders).count == folders.count)
        let result = Removal.plan(name: "old-skill", canonical: own, bindings: [], home: home, environments: [["CLAUDE_CONFIG_DIR": "/b"]]) {
            [own: .folder(resolved: own), "/b/skills/old-skill": .folder(resolved: "/b/skills/old-skill")][$0]
        }
        #expect(result.foreign == ["/b/skills/old-skill"])
    }
}
