import Foundation
import Testing
@testable import SkilloriCore

@Suite struct GitTreeHashTests {
    @Test func matchesGitForMixedContent() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.file("SKILL.md", "---\nname: x\n---\nbody\n")
        try tree.file("scripts/run.sh", "#!/bin/sh\necho hi\n", executable: true)
        try tree.file("references/deep/notes.md", "deep\n")
        // Names that exercise git's "directories sort as name/" rule.
        try tree.file("a.b", "file a.b\n")
        try tree.file("a/inner.txt", "dir a\n")
        try tree.file("a-b", "file a-b\n")
        try tree.link("link-to-skill", to: "SKILL.md")
        try tree.dir("empty-dir")
        try tree.file("unicode-å.txt", "å\n")

        let ours = try GitTreeHash.hashDirectory(at: tree.root)
        let reference = try referenceTreeHash(of: tree.root)
        #expect(ours.treeID == reference, "entries: \(ours.entries.map(\.path))")
        #expect(ours.entries.contains { $0.path == "scripts/run.sh" && $0.kind == .executable })
        #expect(ours.entries.contains { $0.path == "link-to-skill" && $0.kind == .symlink })
    }

    @Test func ignoresFinderMetadata() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.file("SKILL.md", "x\n")
        let before = try GitTreeHash.hashDirectory(at: tree.root).treeID
        try tree.file(".DS_Store", "finder noise")
        #expect(try GitTreeHash.hashDirectory(at: tree.root).treeID == before)
    }

    @Test func contentChangeChangesHash() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.file("SKILL.md", "one\n")
        let first = try GitTreeHash.hashDirectory(at: tree.root).treeID
        try tree.file("SKILL.md", "two\n")
        #expect(try GitTreeHash.hashDirectory(at: tree.root).treeID != first)
    }

    @Test func readsCRLFAsTheSourceStoresIt() throws {
        // The source keeps a launcher with LF; its attributes check it out with CRLF.
        let source = try TempTree()
        defer { source.remove() }
        try source.file("SKILL.md", "x\n")
        try source.file("scripts/run.cmd", "@echo off\nsetlocal\n")
        let installed = try TempTree()
        defer { installed.remove() }
        try installed.file("SKILL.md", "x\n")
        try installed.file("scripts/run.cmd", "@echo off\r\nsetlocal\r\n")

        let hashed = try GitTreeHash.hashDirectory(at: installed.root)
        #expect(hashed.treeID == (try referenceTreeHash(of: installed.root)))
        #expect(hashed.lineEndingTreeIDs.first == (try referenceTreeHash(of: source.root)))
        #expect(hashed.matches(try referenceTreeHash(of: source.root)))
        #expect(try GitTreeHash.hashDirectory(at: source.root).lineEndingTreeIDs.isEmpty)
    }

    @Test func aSourceWithBothKindsOfLineEndingsMatches() throws {
        // `*.cmd text eol=crlf` stores run.cmd with LF; `*.ps1 -text` keeps win.ps1's CRLF.
        let source = try TempTree()
        defer { source.remove() }
        try source.file("SKILL.md", "x\n")
        try source.file("scripts/run.cmd", "@echo off\n")
        try source.file("scripts/win.ps1", "Write-Host hi\r\n")
        let installed = try TempTree()
        defer { installed.remove() }
        try installed.file("SKILL.md", "x\n")
        try installed.file("scripts/run.cmd", "@echo off\r\n")
        try installed.file("scripts/win.ps1", "Write-Host hi\r\n")

        let hashed = try GitTreeHash.hashDirectory(at: installed.root)
        let want = try referenceTreeHash(of: source.root)
        #expect(hashed.treeID != want)
        #expect(hashed.lineEndingTreeIDs.first != want)
        #expect(hashed.matches(want))
        #expect(hashed.lineEndingTreeIDs.count == 3)
    }

    @Test func namesThatJoinASlashInOneCharacterStillSplit() throws {
        // A name that starts with a combining mark, and one that ends in a prepend mark.
        let source = try TempTree()
        defer { source.remove() }
        let installed = try TempTree()
        defer { installed.remove() }
        for tree in [source, installed] {
            try tree.file("dir/\u{301}lead.md", "a\n")
            try tree.file("d\u{600}/x.md", "b\n")
        }
        try source.file("run.cmd", "@echo off\n")
        try installed.file("run.cmd", "@echo off\r\n")
        #expect(try GitTreeHash.hashDirectory(at: installed.root).matches(try referenceTreeHash(of: source.root)))
    }

    @Test func manyFilesWithCRLFAreTriedAllAsLFOnly() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        for index in 0...GitTreeHash.maxLineEndingFiles { try tree.file("f\(index).cmd", "\(index)\r\n") }
        #expect(try GitTreeHash.hashDirectory(at: tree.root).lineEndingTreeIDs.count == 1)
    }

    @Test func leavesBinaryAndRealEditsAlone() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.file("SKILL.md", "x\n")
        try tree.file("icon.bin", "a\u{0}b\r\n")
        #expect(try GitTreeHash.hashDirectory(at: tree.root).lineEndingTreeIDs.isEmpty)

        let source = try TempTree()
        defer { source.remove() }
        try source.file("SKILL.md", "one\n")
        try tree.file("SKILL.md", "two\r\n")
        #expect(!(try GitTreeHash.hashDirectory(at: tree.root).matches(try referenceTreeHash(of: source.root))))
    }

    @Test func emptyDirectoryIsEmptyTree() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        #expect(try GitTreeHash.hashDirectory(at: tree.root).treeID == "4b825dc642cb6eb9a060e54bf8d69288fbee4904")
    }
}

@Suite struct FrontmatterTests {
    @Test func parsesSimpleAndQuotedValues() {
        let fm = SkillFrontmatter.parse("---\nname: \"my-skill\"\ndescription: >\n  Folded line one\n  and two\nlicense: MIT\n---\nBody")
        #expect(fm.name == "my-skill")
        #expect(fm.description == "Folded line one and two")
        #expect(fm.fields["license"] == "MIT")
        #expect(fm.problems.isEmpty)
    }

    @Test func reportsProblemsWithoutFailing() {
        let fm = SkillFrontmatter.parse("# Just markdown\n$(rm -rf /)\n")
        #expect(fm.name == nil)
        #expect(fm.problems.contains("Missing front matter"))
    }

    @Test func readsFrontMatterAfterAByteOrderMark() {
        let fm = SkillFrontmatter.parse("\u{FEFF}---\nname: bom\ndescription: Saved on Windows\n---\n")
        #expect(fm.name == "bom")
        #expect(fm.problems.isEmpty)
    }

}

@Suite struct ReadingCostTests {
    @Test func readsFrontMatterWithoutTheWholeBody() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        let body = String(repeating: "Lots of body text.\n", count: 40_000) // ~760 kB, over the limit
        let url = try tree.file("SKILL.md", "---\nname: big\ndescription: A long one\n---\n" + body)
        let fm = SkillFrontmatter.parse(fileAt: url)
        #expect(fm.name == "big")
        #expect(fm.problems.isEmpty)
        #expect(SkillFrontmatter.hasClosingLine(Data("---\nname: x\n---\n".utf8), from: 0))
        #expect(!SkillFrontmatter.hasClosingLine(Data("---\nname: x\n----".utf8), from: 0))
        #expect(!SkillFrontmatter.hasClosingLine(Data("---\n".utf8), from: 0))
    }
}
