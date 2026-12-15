#if DEBUG
import AppKit
import SkilloriCore
import SwiftUI

/// Debug builds only: `SKILLORI_OLDER_COPY_PROBE=/some/dir`, with `SKILLORI_TEST_HOME` and `HOME`
/// set to a folder where `npx skills` has installed one skill from GitHub and its files were then
/// put back to an older version of the source, dated as the installer's run (as skills.sh's copy
/// left find-skills on 2026-12-15). Checks that it reads as an older copy rather than changed
/// here, runs Update as the button does, and checks that the source's files are in place. Writes
/// PASS/FAIL lines to probe.txt and a picture of the skill's page before and after. Runs the
/// real installer.
@MainActor
enum DebugOlderCopyProbe {
    static func runIfRequested(store: InventoryStore) {
        // The installer runs with the process's HOME: both must be the test folder, or it would
        // update the reader's own skills.
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SKILLORI_OLDER_COPY_PROBE"], let test = env["SKILLORI_TEST_HOME"], let home = env["HOME"],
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
            @MainActor func skill() -> Installation? {
                store.inventory?.installations.first { if case .skillsLock = $0.provenance { true } else { false } }
            }
            @MainActor func picture(_ name: String) {
                guard let id = skill()?.id else { return }
                DebugSnapshots.render(LibraryView(path: [.skill(id)]).environment(store), size: CGSize(width: 1120, height: 800),
                                      to: out.appendingPathComponent(name + ".png"))
            }
            @MainActor func matches(_ installation: Installation) -> Bool {
                if case .skillsLock(_, _, _, _, .matchesBaseline) = installation.provenance { true } else { false }
            }

            while store.inventory == nil { try? await Task.sleep(for: .milliseconds(100)) }
            await settle()
            await store.checkSources(force: true)
            await settle()
            guard let older = skill() else { check("a skill the installer recorded", false); NSApp.terminate(nil); return }

            // 1. The installer's own older copy under a newer record.
            check("older: the files differ from the record", !matches(older))
            check("older: written in the installer's run", older.installerWroteOtherFiles)
            check("older: read as an older copy", store.olderCopy(of: older) != nil)
            check("older: offered as an update", { if case .updateAvailable = store.status(for: older) { true } else { false } }(),
                  "\(store.status(for: older))")
            let command = store.updateCommandText(for: [older])
            check("older: the update is an add from the source's folder",
                  command.hasPrefix("SKILLS_DOWNLOAD_URL=off: npx skills@") && command.contains(" add ")
                      && command.hasSuffix(" -g -y"), command)
            picture("1-older-copy")

            // 2. Update, as the button does.
            await store.update([older])
            check("update: the installer's run went well", store.updater.phase == .succeeded, "\(store.updater.phase)")
            await settle()
            guard let after = skill() else { check("update: the skill is still there", false); NSApp.terminate(nil); return }
            check("update: no longer an older copy", store.olderCopy(of: after) == nil)
            check("update: the receipt shows the command that ran", store.updater.command == command, store.updater.command)
            if matches(after) {
                check("update: up to date", store.status(for: after) == .upToDate, "\(store.status(for: after))")
            } else {
                // The source holds files the installer leaves out (metadata.json): Update can't make
                // them match, so it is not offered again.
                check("can't match: remembered", store.refetched.values.contains(store.localTree(of: after) ?? "-"))
                check("can't match: not offered again", store.status(for: after) == .changedHere, "\(store.status(for: after))")
            }
            check("update: the agents' links are still there", Set(after.agents) == Set(older.agents),
                  "\(older.agents.map(\.id)) → \(after.agents.map(\.id))")
            picture("2-updated")

            // 3. A file edited afterwards is a change made here, not the installer's.
            for _ in 0..<100 where store.receipt != nil { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .seconds(3))
            let file = URL(fileURLWithPath: after.canonicalPath).appendingPathComponent("SKILL.md")
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(Data("\nmy own note\n".utf8))
                try? handle.close()
            }
            await store.rescan()
            guard let edited = skill() else { NSApp.terminate(nil); return }
            check("edited: not the installer's", !edited.installerWroteOtherFiles)
            check("edited: changed here", store.status(for: edited) == .changedHere, "\(store.status(for: edited))")
            picture("3-edited")
            NSApp.terminate(nil)
        }
    }
}
#endif
