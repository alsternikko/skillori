import Foundation
import Testing
@testable import SkilloriCore

@Suite struct TextDiffTests {
    private func text(_ lines: [String]) -> Data { Data((lines.joined(separator: "\n") + "\n").utf8) }

    @Test func findsTheLinesThatChangeWithContext() {
        let old = (1...12).map { "line \($0)" }
        var new = old
        new[5] = "line six, rewritten"
        new.insert("a new line", at: 10)
        guard case .text(let hunks, let added, let removed) = FileDiff.make(old: text(old), new: text(new)) else {
            Issue.record("expected text"); return
        }
        #expect(added == 2 && removed == 1)
        #expect(hunks.count == 1)
        let hunk = hunks[0]
        #expect(hunk.oldStart == 3 && hunk.newStart == 3)
        #expect(hunk.lines.first == .same("line 3", old: 3, new: 3))
        #expect(hunk.lines.contains(.removed("line 6", old: 6)) && hunk.lines.contains(.added("line six, rewritten", new: 6)))
        #expect(hunk.lines.contains(.added("a new line", new: 11)))
        #expect(hunk.lines.last == .same("line 12", old: 12, new: 13))
    }

    @Test func farApartChangesAreTwoHunks() {
        let old = (1...40).map { "l\($0)" }
        var new = old
        new[1] = "changed"
        new[35] = "changed too"
        guard case .text(let hunks, _, _) = FileDiff.make(old: text(old), new: text(new)) else { Issue.record("expected text"); return }
        #expect(hunks.count == 2)
        #expect(hunks[1].oldStart == 33 && hunks[1].newStart == 33)
    }

    @Test func theEditScriptRebuildsBothTexts() {
        let pairs: [([String], [String])] = [
            (["a", "b", "c", "a", "b", "b", "a"], ["c", "b", "a", "b", "a", "c"]),
            ([], ["x", "y"]), (["x", "y"], []), (["same"], ["same"]),
            (["1", "2", "3"], ["0", "1", "2", "3", "4"]),
        ]
        for (a, b) in pairs {
            let script = TextDiff.script(a, b)
            let old = script.compactMap { line -> String? in if case .added = line { return nil }; return line.text }
            let new = script.compactMap { line -> String? in if case .removed = line { return nil }; return line.text }
            #expect(old == a && new == b)
        }
        // The shortest script: Myers' own example has five changes.
        let example = TextDiff.script(["a", "b", "c", "a", "b", "b", "a"], ["c", "b", "a", "b", "a", "c"])
        #expect(example.filter { if case .same = $0 { false } else { true } }.count == 5)
    }

    @Test func pastTheEditCapItStillRebuildsBothTexts() {
        let a = (0..<50).map { "old \($0)" } + ["kept"], b = ["kept"] + (0..<50).map { "new \($0)" }
        let script = TextDiff.script(a, b, maxEdits: 10)
        let old = script.compactMap { line -> String? in if case .added = line { return nil }; return line.text }
        let new = script.compactMap { line -> String? in if case .removed = line { return nil }; return line.text }
        #expect(old == a && new == b)
        // Uncapped, the shared line is found.
        #expect(TextDiff.script(a, b).contains { if case .same = $0 { true } else { false } })
    }

    @Test func randomTextsGetTheFewestChanges() {
        var seed: UInt64 = 42
        func next(_ bound: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % bound }
        func lcs(_ a: [String], _ b: [String]) -> Int {
            var row = Array(repeating: 0, count: b.count + 1)
            for x in a {
                var diagonal = 0
                for (j, y) in b.enumerated() {
                    let up = row[j + 1]
                    row[j + 1] = x == y ? diagonal + 1 : max(row[j + 1], row[j])
                    diagonal = up
                }
            }
            return row[b.count]
        }
        for _ in 0..<300 {
            let a = (0..<next(12)).map { _ in String(next(4)) }, b = (0..<next(12)).map { _ in String(next(4)) }
            let script = TextDiff.script(a, b)
            let old = script.compactMap { line -> String? in if case .added = line { return nil }; return line.text }
            let new = script.compactMap { line -> String? in if case .removed = line { return nil }; return line.text }
            let edits = script.filter { if case .same = $0 { false } else { true } }.count
            #expect(old == a && new == b && edits == a.count + b.count - 2 * lcs(a, b))
        }
    }

    @Test func modesTellWhatTheUpdateDoes() {
        let tree = SourceTree(rootHash: "r", folders: [:], files: ["s/run.sh": SourceFile(id: "a", mode: "100644"), "s/new.sh": SourceFile(id: "b", mode: "100755")])
        let local = [GitTreeHash.Entry(path: "run.sh", kind: .executable, size: 1, objectID: "a"),
                     GitTreeHash.Entry(path: "gone.sh", kind: .executable, size: 1, objectID: "c")]
        let changes = Dictionary(uniqueKeysWithValues: FileChanges.compare(local: local, upstream: tree, subpath: "s").map { ($0.path, $0) })
        #expect(changes["run.sh"]?.localMode == "100755" && changes["run.sh"]?.upstreamMode == "100644" && changes["run.sh"]?.modeOnly == true)
        #expect(changes["new.sh"]?.runsAfter == true && changes["gone.sh"]?.runsAfter == false && changes["gone.sh"]?.runnable == true)
    }

    @Test func addedAndRemovedFilesAreAllOneSide() {
        guard case .text(let hunks, let added, let removed) = FileDiff.make(old: nil, new: text(["#!/bin/sh", "echo hi"])) else {
            Issue.record("expected text"); return
        }
        #expect(added == 2 && removed == 0 && hunks.first?.newStart == 1)
        guard case .text(_, 0, 1) = FileDiff.make(old: Data("gone".utf8), new: nil) else { Issue.record("expected removal"); return }
    }

    @Test func saysWhatItWontShow() {
        #expect(FileDiff.make(old: Data([0x89, 0x50, 0x4E, 0x47, 0x00]), new: Data([0x89, 0x00])) == .notText)
        #expect(FileDiff.make(old: Data("a\r\nb\r\n".utf8), new: Data("a\nb\n".utf8)) == .invisible(.lineEndings))
        #expect(FileDiff.make(old: Data("a\nb".utf8), new: Data("a\nb\n".utf8)) == .invisible(.finalLineEnding))
        #expect(FileDiff.make(old: Data([0xEF, 0xBB, 0xBF]) + Data("a\n".utf8), new: Data("a\n".utf8)) == .invisible(.byteOrderMark))
        #expect(FileDiff.make(old: nil, new: Data()) == .text([], added: 0, removed: 0))
        let wide = Data(repeating: 0x61, count: FileDiff.maxBytes + 1)
        #expect(FileDiff.make(old: wide, new: Data("a".utf8)) == .tooLong(lines: 1))
        #expect(FileDiff.make(old: Data("same".utf8), new: Data("same".utf8)) == .modeOnly)
        let long = text((0..<TextDiff.maxLines).map(String.init))
        #expect(FileDiff.make(old: long, new: Data("x".utf8)) == .tooLong(lines: TextDiff.maxLines))
        #expect(TextDiff.lines(of: Data("a\rb\r\nc".utf8)) == ["a", "b", "c"])
        #expect(TextDiff.lines(of: Data()) == [])
    }

    @Test func fetchesOnlyTheFileTheCheckSaw() async {
        let body = Data("hello\n".utf8)
        let id = GitTreeHash.objectID(type: "blob", body: body).hex
        let source = UpstreamSource(owner: "o", repository: "r")
        let trees = GitHubTrees { request in
            #expect(request.url?.absoluteString == "https://raw.githubusercontent.com/o/r/HEAD/skills/a/run.sh")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        #expect(await trees.sourceFile(at: "skills/a/run.sh", id: id, in: source) == .file(body))
        #expect(await trees.sourceFile(at: "skills/a/run.sh", id: String(repeating: "0", count: 40), in: source) == .changedSince)
        #expect(await trees.sourceFile(at: "skills/../x", id: id, in: source) == .unavailable)
    }
}
