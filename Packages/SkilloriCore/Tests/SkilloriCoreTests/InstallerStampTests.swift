import CryptoKit
import Foundation
import Testing
@testable import SkilloriCore

@Suite struct InstallerStampTests {
    /// A file as ls.graphics' setup writes it: the text, then a line with the text's sha256.
    private static func stamped(_ text: String, tool: String = "ls-graphics-connect") -> String {
        let hash = Data(SHA256.hash(data: Data(text.utf8))).hex
        return text + "\n<!-- \(tool):\(hash) -->\n"
    }

    private static func blob(_ text: String) -> String { GitTreeHash.objectID(type: "blob", body: Data(text.utf8)).hex }

    private static func folder(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillori-stamp-\(UUID().uuidString)", isDirectory: true)
        for (path, text) in files {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        return root
    }

    @Test func aStampedSkillCheckedOutWithCRLFMatchesItsSource() throws {
        // Written with LF and stamped, then checked out with CRLF, next to a launcher that
        // the source keeps with LF.
        let text = "---\nname: ls-graphics\n---\n\n# Mockups\n"
        let crlf = { (line: String) in line.replacingOccurrences(of: "\n", with: "\r\n") }
        let installed = try Self.folder(["SKILL.md": crlf(Self.stamped(text)), "run.cmd": "@echo off\r\n"])
        let source = try Self.folder(["SKILL.md": text, "run.cmd": "@echo off\n"])
        defer { try? FileManager.default.removeItem(at: installed); try? FileManager.default.removeItem(at: source) }

        let local = try LocalSkill(name: "ls-graphics", folder: installed)
        #expect(local.stampTool == "ls-graphics-connect")
        #expect(local.isSource(try referenceTreeHash(of: source)))
    }

    @Test func readsAStampWhoseHashIsTheRestOfTheFile() throws {
        let text = "---\nname: ls-graphics\n---\n\n# Mockups\n"
        let stamp = try #require(InstallerStamp(Data(Self.stamped(text).utf8)))
        #expect(stamp.tool == "ls-graphics-connect")
        #expect(stamp.body == Data(text.utf8))
        // Without the last newline too, as an editor may leave it.
        #expect(InstallerStamp(Data(String(Self.stamped(text).dropLast()).utf8))?.body == Data(text.utf8))
    }

    @Test func aFileWithAByteOrderMarkKeepsItInItsBody() throws {
        let text = "\u{FEFF}# Mockups with a mark\n"
        let stamp = try #require(InstallerStamp(Data(Self.stamped(text).utf8)))
        #expect(stamp.body == Data(text.utf8))
        #expect(stamp.body.starts(with: [0xEF, 0xBB, 0xBF]))
    }

    @Test func aLineThatOnlyLooksLikeAStampIsNone() {
        let text = "# Notes\n"
        let wrong = text + "\n<!-- some-tool:\(String(repeating: "a", count: 64)) -->\n"
        #expect(InstallerStamp(Data(wrong.utf8)) == nil)
        // Edited after the installer wrote it: the hash no longer matches.
        let edited = Self.stamped(text).replacingOccurrences(of: "Notes", with: "Mine")
        #expect(InstallerStamp(Data(edited.utf8)) == nil)
        // A stamp in the middle is no stamp.
        #expect(InstallerStamp(Data((Self.stamped(text) + "more\n").utf8)) == nil)
        #expect(InstallerStamp(Data(text.utf8)) == nil)
    }

    @Test func aTreeFromItsFilesIsTheTreeGitWrites() throws {
        let root = try Self.folder(["SKILL.md": "a\n", "references/one.md": "b\n", "references/deep/two.md": "c\n", "zeta.txt": "d\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let hashed = try GitTreeHash.hashDirectory(at: root)
        #expect(GitTreeHash.treeID(ofFiles: hashed.entries) == hashed.treeID)
    }

    @Test func aStampedSkillIsAlsoReadWithoutItsStamps() throws {
        let skill = "---\nname: demo\n---\n"
        let recipe = "# Recipe\n"
        let root = try Self.folder(["SKILL.md": Self.stamped(skill), "references/recipe.md": Self.stamped(recipe)])
        defer { try? FileManager.default.removeItem(at: root) }
        let plain = try Self.folder(["SKILL.md": skill, "references/recipe.md": recipe])
        defer { try? FileManager.default.removeItem(at: plain) }

        let local = try LocalSkill(name: "demo", folder: root)
        let unstamped = try #require(local.unstamped)
        #expect(local.stampTool == "ls-graphics-connect")
        #expect(unstamped.treeID == (try GitTreeHash.hashDirectory(at: plain).treeID))
        #expect(unstamped.skillFile == Data(skill.utf8))
        #expect(local.treeID != unstamped.treeID)
        #expect(try LocalSkill(name: "demo", folder: plain).unstamped == nil)
    }

    @Test func stampsOfTwoInstallersAreNoInstallersStamps() throws {
        let root = try Self.folder(["SKILL.md": Self.stamped("a\n", tool: "one-tool"), "b.md": Self.stamped("b\n", tool: "other-tool")])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try LocalSkill(name: "demo", folder: root).unstamped == nil)
    }

    // MARK: Compared with a source

    private static func listing(_ folder: String, _ files: [String: String]) -> String {
        let blobs = files.map { #"{"path":"\#(folder)/\#($0.key)","type":"blob","sha":"\#(blob($0.value))","mode":"100644"}"# }
        let tree = GitTreeHash.treeID(of: files.map { (mode: "100644", name: $0.key, id: blob($0.value)) })!
        let items = [#"{"path":"\#(folder)","type":"tree","sha":"\#(tree)"}"#] + blobs
        return #"{"sha":"root","truncated":false,"tree":[\#(items.joined(separator: ","))]}"#
    }

    private static func finder(_ listing: String) -> SourceFinder {
        let trees = GitHubTrees { request in
            let url = request.url!
            let found = url.path.contains("/repos/o/r/")
            return (found ? Data(listing.utf8) : Data(), HTTPURLResponse(url: url, statusCode: found ? 200 : 404, httpVersion: nil, headerFields: nil)!)
        }
        let registry = SkillRegistry { request in
            (Data(), HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }
        return SourceFinder(trees: trees, registry: registry, fetchFile: { _, _, _ in nil }, history: { _, _ in .success([]) })
    }

    @Test func aStampedCopyOfTheSourceIsTheSameContent() async throws {
        let files = ["SKILL.md": "---\nname: demo\n---\n", "a.md": "one\n", "b.md": "two\n"]
        let root = try Self.folder(files.mapValues { Self.stamped($0) })
        defer { try? FileManager.default.removeItem(at: root) }
        let found = await Self.finder(Self.listing("plugins/demo/skills/demo", files))
            .proposals(for: try LocalSkill(name: "demo", folder: root), yourSources: [UpstreamSource(owner: "o", repository: "r")])
        #expect(found.first?.evidence == .identical)
        #expect(found.first?.unstamped == "ls-graphics-connect")
        #expect(found.first?.subpath == "plugins/demo/skills/demo")
    }

    @Test func otherFilesTheSameAndASkillFileOfItsOwnIsSaidButNotProof() async throws {
        let source = ["SKILL.md": "Older text\n", "a.md": "one\n", "b.md": "two\n"]
        var mine = source
        mine["SKILL.md"] = "Newer text from the installer\n"
        let root = try Self.folder(mine.mapValues { Self.stamped($0) })
        defer { try? FileManager.default.removeItem(at: root) }
        let found = await Self.finder(Self.listing("skills/other-name", source))
            .proposals(for: try LocalSkill(name: "demo", folder: root), yourSources: [UpstreamSource(owner: "o", repository: "r")])
        // Found by name only when the folder is named for it: here none is, so nothing.
        #expect(found.isEmpty)

        let named = await Self.finder(Self.listing("skills/demo", source))
            .proposals(for: try LocalSkill(name: "demo", folder: root), yourSources: [UpstreamSource(owner: "o", repository: "r")])
        #expect(named.first?.evidence == .otherFilesSame(matching: 2, missing: 0))
        #expect(named.first?.evidence.isConfirmed == false)
        #expect(named.first?.unstamped == "ls-graphics-connect")
    }

    // MARK: The skill's own words

    @Test func readsTheSitesAndTheInstallerASkillNames() {
        let text = """
        The MCP server is `ls-graphics` (`https://mcp.ls.graphics/mcp`). If its tools are missing, ask the person to connect it
        (anywhere else: `npx -y @ls.graphics/connect@latest`). See https://github.com/acme/tools and https://docs.example.com.
        Never run `npx prettier --write`.
        """
        let found = SourcePage.skillLeads(in: text)
        #expect(found.sites == ["ls.graphics"])
        #expect(found.leads.map(\.text) == ["npx @ls.graphics/connect@latest"])
    }

    @Test func aPackageIsASitesWhenItsScopeIsTheSite() {
        #expect(PackageInstaller.isPublished("@ls.graphics/connect", by: "ls.graphics"))
        #expect(PackageInstaller.isPublished("@interfacecraft/install", by: "interfacecraft.dev"))
        #expect(PackageInstaller.isPublished("@acme/setup", by: "www.acme.com"))
        #expect(!PackageInstaller.isPublished("ls.graphics-connect", by: "ls.graphics"))
        #expect(!PackageInstaller.isPublished("@other/connect", by: "ls.graphics"))
        // Too short a name to say anything.
        #expect(!PackageInstaller.isPublished("@ls/connect", by: "ls.dev"))
        #expect(SourcePage.baseSite(of: "mcp.ls.graphics") == "ls.graphics")
        #expect(SourcePage.baseSite(of: "www.acme.co.uk") == "acme.co.uk")
        #expect(SourcePage.baseSite(of: "docs.acme.co.uk") == "acme.co.uk")
    }

    @Test func aPageReadsItsSitesOwnInstallerWhateverItIsCalled() {
        let html = "<code>npx -y @ls.graphics/connect@latest</code> <code>npx @someone/connect</code>"
        #expect(SourcePage.leads(in: html, site: "ls.graphics").map(\.text) == ["npx @ls.graphics/connect@latest"])
        #expect(SourcePage.leads(in: html).isEmpty)
    }

    // MARK: Installers that need no key

    @Test func knowsLsGraphicsSetupByItsStamp() {
        #expect(InstallerRecipe.recipe(forStamp: "ls-graphics-connect")?.package == "@ls.graphics/connect")
        #expect(InstallerRecipe.recipe(for: "@LS.graphics/connect") == .lsGraphics)
        #expect(InstallerRecipe.recipe(for: "@acme/install") == nil)
    }

    @Test func anUpdateNamesEveryPlaceACopyLivesAndNoOther() throws {
        let recipe = InstallerRecipe.lsGraphics
        let arguments = try #require(recipe.updateArguments(
            for: ["/Users/me/.claude/skills/ls-graphics", "/Users/me/.agents/skills/ls-graphics"],
            skill: "ls-graphics", home: "/Users/me", scratch: "/tmp/x/mcp.json"))
        #expect(arguments.contains("--no-helper"))
        #expect(arguments.contains("--no-telemetry"))
        #expect(Array(arguments.suffix(2)) == ["--skill", "claude,universal"])
        #expect(arguments.firstIndex(of: "/tmp/x/mcp.json") == arguments.firstIndex(of: "--config").map { $0 + 1 })

        let own = try #require(recipe.updateArguments(
            for: ["/Users/me/.agents/skills/ls-graphics", "/Users/me/Work/skills/ls-graphics"],
            skill: "ls-graphics", home: "/Users/me", scratch: "/tmp/x/mcp.json"))
        #expect(Array(own.suffix(4)) == ["--skill", "universal", "--skill-dir", "/Users/me/Work/skills"])

        // A folder under another name, or only a folder of the reader's own: the installer can't be kept to them.
        #expect(recipe.updateArguments(for: ["/Users/me/.agents/skills/mockups"], skill: "ls-graphics", home: "/Users/me", scratch: "/tmp/x") == nil)
        #expect(recipe.updateArguments(for: ["/Users/me/Work/skills/ls-graphics"], skill: "ls-graphics", home: "/Users/me", scratch: "/tmp/x") == nil)
        // A copy under another name: the installer would write a new ls-graphics beside it.
        #expect(recipe.updateArguments(for: ["/Users/me/.agents/skills/mockups"], skill: "mockups", home: "/Users/me", scratch: "/tmp/x") == nil)
    }
}
