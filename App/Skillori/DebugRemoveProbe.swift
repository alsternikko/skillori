#if DEBUG
import AppKit
import SkilloriCore
import SwiftUI

/// Debug builds only: `SKILLORI_REMOVE_PROBE=/some/dir`, with `SKILLORI_TEST_HOME` and `HOME` set to
/// a folder where `npx skills` has installed skills from emilkowalski/skills, two of them renamed
/// on disk and in the installer's record to `zz-gone-skill` and `zz-kept-skill`: names the source
/// has never had, so to Skillori they are skills the source took away. Checks that they are told
/// apart from a moved one, that Keep keeps one, and that Remove puts a copy in the Trash and has
/// the installer remove the other from every agent. Asks GitHub and runs the real installer.
@MainActor
enum DebugRemoveProbe {
    static func runIfRequested(store: InventoryStore, windows: WindowRouter) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SKILLORI_REMOVE_PROBE"], let test = env["SKILLORI_TEST_HOME"], let home = env["HOME"],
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
            @MainActor func picture(_ name: String, _ path: [LibraryPage]) {
                let view = LibraryView(path: path).environment(store), size = CGSize(width: 1120, height: 800)
                DebugSnapshots.render(view, size: size, to: out.appendingPathComponent(name + ".png"))
            }
            @MainActor func skill(_ name: String) -> Installation? { store.own.first { $0.directoryName == name } }
            @MainActor func line(_ name: String) -> Todo? { skill(name).flatMap { s in Assist.todos(store).first { $0.id == "removed:" + s.id } } }
            let homeURL = URL(fileURLWithPath: test)
            let files = FileManager.default

            while store.inventory == nil { try? await Task.sleep(for: .milliseconds(100)) }
            await settle()
            await store.checkSources(force: true)
            await settle()

            guard let gone = skill("zz-gone-skill"), let kept = skill("zz-kept-skill"), let other = skill("gestures") else {
                check("setup: the skills are there", false); NSApp.terminate(nil); return
            }
            check("tell: a skill the source took away is removed", store.isRemovedAtSource(gone) && store.isRemovedAtSource(kept))
            check("tell: one the source still has is not", !store.isRemovedAtSource(other))
            check("tell: a line with Remove and Keep", line("zz-gone-skill")?.button == "Remove…" && line("zz-gone-skill")?.aside?.label == "Keep",
                  line("zz-gone-skill")?.title ?? "-")
            check("tell: not offered as an update", !store.updatable.contains { $0.directoryName.hasPrefix("zz-") },
                  store.updatable.map(\.directoryName).joined(separator: ", "))
            check("tell: the panel says removed", PanelModel.skills(from: store).rows.contains { $0.id.contains("were removed at their sources") })
            await store.loadRemoval(of: gone)
            check("tell: no change in the history, a plain sentence", store.removalSentence(of: gone).hasPrefix("Its folder is gone"))
            check("confirm: says where and that it goes to the Trash", store.removeSummary(gone).contains("/.agents/skills, ")
                  && store.removeSummary(gone).contains("/.claude/skills") && store.removeSummary(gone).components(separatedBy: ".agents/skills").count == 2 && store.removeSummary(gone).contains("Trash"), store.removeSummary(gone))
            picture("1-home", [])
            picture("1-skill", [.skill(gone.id)])

            // Keep: the line goes, and the skill is the reader's own.
            if case .keepLocal(let id)? = line("zz-kept-skill")?.aside?.act, let skill = store.installation(id: id) { store.keepLocal(skill) }
            check("keep: no longer told about", line("zz-kept-skill") == nil && store.isKeptLocal(kept))

            // Something else with the name, where the installer would delete it too.
            if let blocked = skill("zz-blocked-skill") {
                let theirs = homeURL.appendingPathComponent(".trae/skills/zz-blocked-skill/notes.txt")
                check("blocked: the confirmation says so", store.removeSummary(blocked).hasPrefix("Something else named zz-blocked-skill is in"),
                      store.removeSummary(blocked))
                await store.remove(blocked)
                check("blocked: nothing removed", skill("zz-blocked-skill") != nil && (try? String(contentsOf: theirs, encoding: .utf8)) == "theirs"
                      && store.removeRun?.failure?.hasPrefix("Something else") == true, store.removeRun?.failure ?? "-")
                check("blocked: the line says why", line("zz-blocked-skill")?.detail.hasPrefix("Something else") == true)
                store.dismissRemoveRun()
            } else {
                check("blocked: set up", false)
            }

            // Remove, as the confirmation does.
            let codexLink = homeURL.appendingPathComponent(".codex/skills/zz-gone-skill")
            // On its page in the library, as a reader would be when they press Remove.
            windows.showLibrary(at: .skill(gone.id))
            try? await Task.sleep(for: .milliseconds(600))
            check("page: open on the skill", DebugLibraryProbe.path.last == .skill(gone.id), "\(DebugLibraryProbe.path)")
            await store.remove(gone)
            await settle()
            let agentsFolder = homeURL.appendingPathComponent(".agents/skills/zz-gone-skill")
            let claudeLink = homeURL.appendingPathComponent(".claude/skills/zz-gone-skill")
            let lock = (try? String(contentsOf: homeURL.appendingPathComponent(".agents/.skill-lock.json"), encoding: .utf8)) ?? ""
            check("remove: receipt", store.removeReceipt?.name == "zz-gone-skill", store.removeRun?.failure ?? "")
            let trashed = store.removeReceipt?.trashed
            check("remove: the folder is in the Trash, whole", trashed.map { files.fileExists(atPath: $0.appendingPathComponent("SKILL.md").path) } == true,
                  trashed?.path ?? "-")
            // The probe's own leftover: out of the reader's Trash again.
            if let trashed, trashed.path.contains("/.Trash/"), trashed.lastPathComponent.hasPrefix("zz-gone-skill") {
                try? files.removeItem(at: trashed)
            }
            check("remove: a link the installer doesn't know is gone too", (try? files.destinationOfSymbolicLink(atPath: codexLink.path)) == nil)
            check("remove: gone from every folder", !files.fileExists(atPath: agentsFolder.path)
                  && (try? files.destinationOfSymbolicLink(atPath: claudeLink.path)) == nil && skill("zz-gone-skill") == nil)
            check("remove: gone from the installer's record", !lock.contains("zz-gone-skill") && lock.contains("gestures"))
            check("remove: the others are left", skill("gestures") != nil && skill("zz-kept-skill") != nil && skill("zz-blocked-skill") != nil)
            check("remove: in the run log", store.runs.last?.outcome == "removed it", store.runs.last?.outcome ?? "-")
            check("page: still there to say it went", DebugLibraryProbe.path.last == .skill(gone.id), "\(DebugLibraryProbe.path)")
            try? await Task.sleep(for: .seconds(3.5))
            check("page: back to the library after", DebugLibraryProbe.path.isEmpty, "\(DebugLibraryProbe.path)")
            check("remove: no line left", Assist.todos(store).first { $0.id == "removed:" + gone.id }?.done == true)
            picture("2-home", [])
            picture("2-skill", [.skill(gone.id)])
            NSApp.terminate(nil)
        }
    }
}
#endif
