#if DEBUG
import AppKit
import SkilloriCore
import SwiftUI

/// Debug builds only: `SKILLORI_DIFF_PROBE=/some/dir`, with `SKILLORI_TEST_HOME` and `HOME` set to
/// a folder where `npx skills` has installed break-ui from emilkowalski/skills and the copy was
/// then made older: CATALOG.md taken out, a script `old-helper.sh` added, lines in SKILL.md
/// changed, and the installer's record set to that copy. Checks that the update reads as one, and
/// that the sheet shows each file as it changes, with the source's files fetched from GitHub.
@MainActor
enum DebugDiffProbe {
    static func runIfRequested(store: InventoryStore) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SKILLORI_DIFF_PROBE"], let test = env["SKILLORI_TEST_HOME"], let home = env["HOME"],
              URL(fileURLWithPath: test).standardizedFileURL == URL(fileURLWithPath: home).standardizedFileURL else { return }
        Task { @MainActor in
            let out = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var lines: [String] = []
            @MainActor func check(_ name: String, _ ok: Bool, _ note: String = "") {
                lines.append("\(ok ? "PASS" : "FAIL")  \(name)\(note.isEmpty ? "" : "  (\(note))")")
                try? lines.joined(separator: "\n").appending("\n").write(to: out.appendingPathComponent("probe.txt"), atomically: true, encoding: .utf8)
            }
            @MainActor func settle() async {
                try? await Task.sleep(for: .milliseconds(300))
                while store.isScanning || store.isChecking { try? await Task.sleep(for: .milliseconds(100)) }
            }

            while store.inventory == nil { try? await Task.sleep(for: .milliseconds(100)) }
            await settle()
            await store.checkSources(force: true)
            await settle()

            // find-references as it was first published: the summary of a real update.
            if let skill = store.own.first(where: { $0.directoryName == "find-references" }) {
                await summarize(skill, store: store, out: out, check: check)
                NSApp.terminate(nil)
                return
            }
            guard let skill = store.own.first(where: { $0.directoryName == "break-ui" }) else {
                check("setup: break-ui is there", false); NSApp.terminate(nil); return
            }
            let status = store.status(for: skill)
            // A copy linked by the reader in a folder the installer doesn't write: it can only differ.
            if skill.canonicalPath.contains("/.codex/skills/") {
                check("compare: the linked copy differs", { if case .differs = status { true } else { false } }(), "\(status)")
                guard case .success(let changes) = await store.fileChanges(for: skill) else {
                    check("compare: the files that differ", false); NSApp.terminate(nil); return
                }
                check("compare: the same three files", Set(changes.map(\.path)) == ["old-helper.sh", "CATALOG.md", "SKILL.md"],
                      changes.map(\.path).joined(separator: ", "))
                var answers: [String: DiffAnswer] = [:]
                for change in changes { answers[change.path] = await store.fileDiff(change, of: skill) }
                check("compare: lines for every file", answers.values.allSatisfy { if case .diff(.text) = $0 { true } else { false } })
                let summary = UpdateSummary(facts: await store.fileFacts(changes, of: skill), author: await store.authorNotes(for: skill, purpose: .compare))
                check("compare: the summary says what is only here", summary.facts.sentences(for: changes, isUpdate: false)
                    .contains("Only in your copy, and can run: “old-helper.sh”"), "\(summary)")
                let sheet = UpdateChangesSheet(installation: skill, purpose: .compare, preloaded: (changes, answers, summary)).environment(store)
                DebugSnapshots.render(sheet, size: CGSize(width: 760, height: 640), to: out.appendingPathComponent("c1-sheet.png"), wait: 1)
                DebugSnapshots.render(sheet, size: CGSize(width: 760, height: 640), to: out.appendingPathComponent("c1-sheet.png"), wait: 1)
                DebugSnapshots.render(LibraryView(path: [.skill(skill.id)]).environment(store), size: CGSize(width: 1120, height: 800),
                                      to: out.appendingPathComponent("c2-skill.png"), wait: 2)
                NSApp.terminate(nil)
                return
            }
            check("an update is offered", { if case .updateAvailable = status { true } else { false } }(), "\(status)")

            guard case .success(let changes) = await store.fileChanges(for: skill) else {
                check("the files that differ", false); NSApp.terminate(nil); return
            }
            let byPath = Dictionary(uniqueKeysWithValues: changes.map { ($0.path, $0) })
            check("files: the script goes, CATALOG.md comes, SKILL.md changes",
                  byPath["old-helper.sh"]?.kind == .removed && byPath["CATALOG.md"]?.kind == .added && byPath["SKILL.md"]?.kind == .changed,
                  changes.map { "\($0.kind.rawValue) \($0.path)" }.joined(separator: ", "))
            check("files: the one that can run comes first", changes.first?.path == "old-helper.sh" && changes.first?.runnable == true)

            if let change = byPath["SKILL.md"], case .diff(.text(let hunks, let added, let removed)) = await store.fileDiff(change, of: skill) {
                let text = hunks.flatMap(\.lines)
                check("SKILL.md: the older sentence goes", text.contains { if case .removed(let line, _) = $0 { line.hasPrefix("An older sentence") } else { false } })
                check("SKILL.md: the line only the copy had goes", text.contains { if case .removed(let line, _) = $0 { line == "A line only the older copy had." } else { false } })
                check("SKILL.md: two lines come back", added == 2 && removed == 2, "+\(added) −\(removed), \(hunks.count) places")
            } else {
                check("SKILL.md: a line diff", false)
            }
            if let change = byPath["CATALOG.md"], case .diff(.text(_, let added, 0)) = await store.fileDiff(change, of: skill) {
                check("CATALOG.md: all of it is new, fetched from the source", added > 10, "+\(added)")
            } else {
                check("CATALOG.md: fetched", false)
            }
            if let change = byPath["old-helper.sh"], case .diff(.text(_, 0, let removed)) = await store.fileDiff(change, of: skill) {
                check("old-helper.sh: its lines go", removed == 2)
            } else {
                check("old-helper.sh: read here", false)
            }
            // The file as the check saw it, or nothing: a source file with another id isn't shown.
            if var change = byPath["CATALOG.md"] {
                change.upstreamID = String(repeating: "0", count: 40)
                check("a newer source file is not passed off as the checked one", await store.fileDiff(change, of: skill) == .changedSince)
            }

            var answers: [String: DiffAnswer] = [:]
            for change in changes { answers[change.path] = await store.fileDiff(change, of: skill) }
            let summary = UpdateSummary(facts: await store.fileFacts(changes, of: skill), author: await store.authorNotes(for: skill, purpose: .update))
            let sentences = summary.facts.sentences(for: changes, isUpdate: true)
            check("summary: the files that come and go", sentences.contains("Goes away: “old-helper.sh”") && sentences.contains("New: “CATALOG.md”"),
                  sentences.joined(separator: " | "))
            check("summary: a changed copy gets the latest changes, not a count since its version", { if case .latest(let notes, _) = summary.author { !notes.isEmpty } else { false } }())
            let sheet = UpdateChangesSheet(installation: skill, preloaded: (changes, answers, summary)).environment(store)
            DebugSnapshots.render(sheet, size: CGSize(width: 760, height: 640), to: out.appendingPathComponent("1-sheet.png"), wait: 6)
            DebugSnapshots.render(sheet.environment(\.colorScheme, .dark), size: CGSize(width: 760, height: 640),
                                  to: out.appendingPathComponent("2-sheet-dark.png"), wait: 6)
            let skillFile = UpdateChangesSheet(installation: skill, preloaded: (changes.filter { $0.path == "SKILL.md" }, answers,
                                                 UpdateSummary(facts: summary.facts, author: .none)), showsLines: true).environment(store)
            DebugSnapshots.render(skillFile, size: CGSize(width: 760, height: 640), to: out.appendingPathComponent("4-skill-md.png"), wait: 1)
            DebugSnapshots.render(skillFile, size: CGSize(width: 760, height: 640), to: out.appendingPathComponent("4-skill-md.png"), wait: 1)
            await live(skill, store: store, to: out.appendingPathComponent("5-live.png"))
            DebugSnapshots.render(LibraryView(path: [.skill(skill.id)]).environment(store), size: CGSize(width: 1120, height: 800),
                                  to: out.appendingPathComponent("3-skill.png"), wait: 2)
            NSApp.terminate(nil)
        }
    }

    /// Hosted the way the app shows it, fetching for itself, while the probe waits without blocking.
    private static func live(_ skill: Installation, store: InventoryStore, to file: URL) async {
        let window = NSWindow(contentRect: CGRect(x: -30000, y: 0, width: 760, height: 640), styleMask: [.titled, .fullSizeContentView],
                              backing: .buffered, defer: false)
        let host = NSHostingView(rootView: UpdateChangesSheet(installation: skill).environment(store).frame(width: 760, height: 640))
        window.contentView = host
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(8))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: file)
        }
        window.orderOut(nil)
    }

    /// The copy is commit 5c2395f of ibelick/skills, and the source has since had at least three more.
    private static func summarize(_ skill: Installation, store: InventoryStore, out: URL, check: (String, Bool, String) -> Void) async {
        let status = store.status(for: skill)
        check("find-references: an update is offered", { if case .updateAvailable = status { true } else { false } }(), "\(status)")
        guard case .success(let changes) = await store.fileChanges(for: skill) else { return check("find-references: the files that differ", false, "") }
        async let notes = store.authorNotes(for: skill, purpose: .update)
        let summary = UpdateSummary(facts: await store.fileFacts(changes, of: skill), author: await notes)
        if case .since(_, let notes, let isWhole) = summary.author {
            let titles = notes.map(\.text.title)
            check("author: the changes since this version, and all of them", isWhole && notes.count >= 3, titles.joined(separator: " | "))
            check("author: also the one written before the install", titles.contains("Publish clipboard images safely"), "")
        } else {
            check("author: the changes since this version", false, "\(summary.author)")
        }
        check("files: when an agent uses it differs", summary.facts.description != nil, "")
        check("files: everything was read", summary.facts.unread == 0 && !summary.facts.missesSource, "")
        let sentences = summary.facts.sentences(for: changes, isUpdate: true)
        check("files: the new script is named", sentences.contains("New, and can run: “paste.test.mjs”"), sentences.joined(separator: " | "))
        let size = CGSize(width: 760, height: 640), tall = CGSize(width: 720, height: 1100)
        let sheet = UpdateChangesSheet(installation: skill, preloaded: (changes, [:], summary)).environment(store)
        let whole = UpdateSummaryView(installation: skill, changes: changes, purpose: .update, preloaded: summary).environment(store).padding(20)
        for _ in 0..<2 {
            DebugSnapshots.render(sheet, size: size, to: out.appendingPathComponent("f1-sheet.png"), wait: 1)
            DebugSnapshots.render(sheet.environment(\.colorScheme, .dark), size: size, to: out.appendingPathComponent("f2-dark.png"), wait: 1)
            DebugSnapshots.render(whole, size: tall, to: out.appendingPathComponent("f3-whole.png"), wait: 1)
        }
        await live(skill, store: store, to: out.appendingPathComponent("f4-live.png"))
    }
}
#endif
