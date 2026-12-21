#if DEBUG
import AppKit
import SkilloriCore
import SwiftUI

/// Debug builds only: `SKILLORI_NEWS_PROBE=/some/dir`, with `SKILLORI_TEST_HOME` and `HOME` set to
/// a folder where `npx skills` has installed some, but not all, of the skills in
/// emilkowalski/skills. Checks that the source's first list is no news, that a skill it has added
/// since is, and that adding, skipping and a taken name do what they say. A new skill is played by
/// making Skillori forget that it has seen one. Writes PASS/FAIL lines to probe.txt and pictures
/// along the way. Asks GitHub and runs the real installer.
@MainActor
enum DebugNewsProbe {
    static func runIfRequested(store: InventoryStore) {
        // The installer runs with the process's HOME: both must be the test folder.
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SKILLORI_NEWS_PROBE"], let test = env["SKILLORI_TEST_HOME"], let home = env["HOME"],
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
            @MainActor func picture(_ name: String, _ path: [LibraryPage], height: CGFloat = 800) {
                let view = LibraryView(path: path).environment(store), size = CGSize(width: 1120, height: height)
                DebugSnapshots.render(view, size: size, to: out.appendingPathComponent(name + ".png"))
                // The same with the light in the blocks, which only this one draws. It leaves out what scrolls.
                DebugSnapshots.picture(view, size: size, to: out.appendingPathComponent(name + "-light.png"))
            }
            let id = "emilkowalski/skills"
            /// Makes Skillori forget these, as if the source had not had them the last time it was asked.
            @MainActor func forget(_ names: [String]) { store.catalogs[id]?.forget(names) }
            @MainActor func news() -> [String] { store.followedSource(id).map { store.news(from: $0).map(\.title) } ?? [] }
            @MainActor func todo() -> Todo? { Assist.todos(store).first { $0.id == "new:" + id } }

            while store.inventory == nil { try? await Task.sleep(for: .milliseconds(100)) }
            await settle()
            await store.checkSources(force: true)
            await settle()

            // 1. The first list is the starting point.
            guard let source = store.followedSource(id), source.catalog != nil else { check("first: the source answered", false); NSApp.terminate(nil); return }
            let had = source.installed.count
            let missing = store.missing(from: source)
            check("first: lists what is not here", missing.contains { $0.folderName == "ui-research" }, "\(missing.count) missing, \(had) here")
            check("first: no news", store.sourceNews.isEmpty && todo() == nil)
            let share = store.share(of: source)
            check("first: a source picked a few from starts quiet", store.watch(for: source) == .quiet, "\(share.have) of \(share.total)")
            for skill in missing { await store.describe(skill, in: id) }
            check("first: reading the page leaves it so", store.share(of: source) == share && store.watch(for: source) == .quiet)
            picture("1-source", [.source(id)], height: 1300)
            // The rest is about being told, which a source the reader follows is set to.
            store.setWatch(.notify, for: id)

            // 2. One it has added since.
            forget(["ui-research"])
            await store.checkSources(force: true)
            await settle()
            check("new: told about", news() == ["ui-research"], news().joined(separator: ", "))
            check("new: with what it is for", todo()?.detail.hasPrefix("Research a UI question") == true, todo()?.detail ?? "-")
            check("new: the panel says it", PanelModel.skills(from: store).rows.contains { $0.id.contains("New skill: ui-research") })
            picture("2-home", [])
            picture("2-source", [.source(id)])
            store.openSources = [id]
            picture("2-mine", [.mine])
            DebugSnapshots.picture(MenuPanel().environment(store).frame(width: StatusPanelController.panelWidth), size: CGSize(width: 420, height: 560),
                                   to: out.appendingPathComponent("2-panel.png"))

            // 2b. Quiet: marked where the source is shown, and nowhere else.
            store.setWatch(.quiet, for: id)
            let mine = Assist.mine(store).filter { store.followedSource(of: $0.primary)?.id == id }
            let chip = Assist.note(forSource: mine, store: store)?.text
            check("quiet: no line, no panel line", todo() == nil && !PanelModel.skills(from: store).rows.contains { $0.id.contains("New skill:") })
            check("quiet: marked on the page and in the library", news() == ["ui-research"] && chip == "1 new", chip ?? "-")
            check("quiet: kept from notifications", store.quietNews.map(\.source.id) == [id] && store.sourceNews.isEmpty)
            // News is not counted in what a source starts with: it can't quiet itself.
            store.catalogs[id]?.watch = nil
            let now = store.followedSource(id).map { store.share(of: $0) } ?? (have: 0, total: 0)
            check("quiet: the new one is not counted in what it starts with", now.have == share.have && now.total == share.total - 1,
                  "\(now.have) of \(now.total)")
            store.setWatch(.quiet, for: id)
            picture("2b-quiet-source", [.source(id)])
            // Off: not counted, and what was new is no longer.
            store.setWatch(.off, for: id)
            check("off: nothing new anywhere", news().isEmpty && store.quietNews.isEmpty && store.catalogs[id]?.unsettled.isEmpty == true)
            store.setWatch(.notify, for: id)
            check("off: turned on again, it starts from now", news().isEmpty)
            forget(["ui-research"])
            await store.checkSources(force: true)
            await settle()
            check("notify: told again about what comes", news() == ["ui-research"] && todo() != nil, news().joined(separator: ", "))

            // 3. Add, as the button does.
            guard let line = todo(), case .addSkills(let skills, let from) = line.act else { check("add: the line has the button", false); NSApp.terminate(nil); return }
            let run = Task { await store.add(skills, from: from) }
            while !store.adder.isRunning, store.isInstalling || store.addRun == nil { try? await Task.sleep(for: .milliseconds(20)) }
            check("add: names the folder in the source", store.adder.command.contains(" add emilkowalski/skills/skills/ui-research -s ui-research -a "), store.adder.command)
            picture("3-adding", [])
            var gap = false
            while store.isInstalling {
                if todo() == nil { gap = true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            check("add: the line stays to the end", !gap)
            check("add: receipt", store.addReceipt?.titles == ["ui-research"], "\(String(describing: store.addRun?.failure))")
            picture("3-added", [])
            await run.value
            await settle()
            let added = store.inventory?.installations.first { $0.directoryName == "ui-research" }
            check("add: up to date with its source", added.map { store.status(for: $0) } == .upToDate)
            check("add: for the agents the others have", Set(added?.agents ?? []) == Set(source.installed.first?.agents ?? []),
                  (added?.agents ?? []).map(\.id).joined(separator: ", "))
            check("add: no longer news", news().isEmpty)
            check("add: nothing said about an update", store.updater.phase == .idle && store.receipt == nil)
            check("add: in the skill's log", added.map { store.runs(of: $0).first?.outcome } == "added it")

            // 4. Two at once are chosen on the page, and can be passed on.
            forget(["ask-emil", "learn-taste"])
            await store.checkSources(force: true)
            await settle()
            let both = Assist.todos(store).first { $0.id == "new:" + id }
            check("two: one line that leads to the page", { if case .open(.source(id))? = both?.act { true } else { false } }(), both?.title ?? "-")
            picture("4-two", [])
            if case .passOn(let skills, let from)? = both?.aside?.act { store.passOn(skills, from: from) }
            await store.checkSources(force: true)
            await settle()
            check("skip: not told again", news().isEmpty)
            check("skip: still on the page", store.followedSource(id).map { store.missing(from: $0).contains { $0.folderName == "ask-emil" } } ?? false)

            // 5. Something already has the folder it would get.
            let taken = URL(fileURLWithPath: test).appendingPathComponent(".agents/skills/learn-taste")
            try? FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
            try? "mine".write(to: taken.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
            if let now = store.followedSource(id), let skill = store.missing(from: now).first(where: { $0.folderName == "learn-taste" }) {
                check("taken: not offered", !store.canAdd(skill, from: now, to: store.addTarget(for: now)))
                await store.add([skill], from: id)
                check("taken: says why", store.addRun(from: id)?.failure?.contains("folder name is taken") == true, store.addRun(from: id)?.failure ?? "-")
                check("taken: left alone", (try? String(contentsOf: taken.appendingPathComponent("notes.txt"), encoding: .utf8)) == "mine")
                picture("5-taken", [.source(id)])
                // 6. Stopped in the middle: whatever it left, another try is not refused.
                try? FileManager.default.removeItem(at: taken)
                let stopped = Task { await store.add([skill], from: id) }
                while !store.adder.isRunning, store.isInstalling || store.addRun?.isActive != true { try? await Task.sleep(for: .milliseconds(20)) }
                try? await Task.sleep(for: .milliseconds(700))
                try? FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
                store.adder.stop()
                await stopped.value
                check("stop: says so", store.addRun(from: id)?.failure?.hasPrefix("Stopped.") == true, store.addRun(from: id)?.failure ?? "-")
                // Something of the reader's in the leftover makes it theirs.
                let note = taken.appendingPathComponent("notes.txt")
                try? "mine".write(to: note, atomically: true, encoding: .utf8)
                await store.add([skill], from: id)
                check("stop: what is put there since is left alone", (try? String(contentsOf: note, encoding: .utf8)) == "mine"
                      && store.addRun(from: id)?.failure?.contains("is taken") == true, store.addRun(from: id)?.failure ?? "-")
                try? FileManager.default.removeItem(at: taken)
                let again = Task { await store.add([skill], from: id) }
                while !store.adder.isRunning, store.isInstalling || store.addRun?.isActive != true { try? await Task.sleep(for: .milliseconds(20)) }
                try? FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
                store.adder.stop()
                await again.value
                check("stop: leaves a folder it may write over", store.addRun(from: id)?.failure?.contains("left some files") == true, store.addRun(from: id)?.failure ?? "-")
                await store.add([skill], from: id)
                check("stop: the next try adds it", store.addReceipt?.titles == ["learn-taste"], store.addRun(from: id)?.failure ?? "")
            } else {
                check("taken: the skill is listed", false)
            }
            NSApp.terminate(nil)
        }
    }
}
#endif
