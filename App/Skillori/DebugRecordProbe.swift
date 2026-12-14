#if DEBUG
import AppKit
import SkilloriCore
import SwiftUI

/// Debug builds only: `SKILLORI_RECORD_PROBE=/some/dir`, with `SKILLORI_TEST_HOME` and `HOME` set
/// to a folder where `npx skills` has installed one skill from GitHub. Puts the installer's lock
/// file behind the files, runs Update the record as the button does, then leaves the files part
/// changed after a run that stopped, and runs the update again. Writes PASS/FAIL lines to
/// probe.txt and a picture of the skill's page after each step. Runs the real installer.
@MainActor
enum DebugRecordProbe {
    static func runIfRequested(store: InventoryStore) {
        // The installer runs with the process's HOME: both must be the test folder, or it would
        // update the reader's own skills.
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SKILLORI_RECORD_PROBE"], let test = env["SKILLORI_TEST_HOME"], let home = env["HOME"],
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
            let lockURL = InventoryStore.home.appendingPathComponent(".agents/.skill-lock.json")
            /// Writes another hash for the skill into the lock file, as an update that stopped leaves it.
            @MainActor func putLockBehind(_ name: String) {
                guard let data = try? Data(contentsOf: lockURL),
                      var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      var skills = json["skills"] as? [String: Any], var entry = skills[name] as? [String: Any] else { return }
                entry["skillFolderHash"] = String(repeating: "1", count: 40)
                skills[name] = entry
                json["skills"] = skills
                if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]) { try? data.write(to: lockURL) }
            }
            @MainActor func lockHash(_ name: String) -> String? {
                guard let data = try? Data(contentsOf: lockURL), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let entry = (json["skills"] as? [String: Any])?[name] as? [String: Any] else { return nil }
                return entry["skillFolderHash"] as? String
            }

            while store.inventory == nil { try? await Task.sleep(for: .milliseconds(100)) }
            await settle()
            guard let first = skill() else { check("a skill the installer recorded", false); NSApp.terminate(nil); return }
            let name = first.directoryName
            let real = lockHash(name)

            // 1. The lock file behind the files.
            putLockBehind(name)
            await store.rescan()
            await store.checkSources(force: true)
            await settle()
            guard let behind = skill() else { NSApp.terminate(nil); return }
            check("lock behind: read as behind", store.lockIsBehind(behind))
            check("lock behind: up to date", store.status(for: behind) == .upToDate, "\(store.status(for: behind))")
            picture("1-lock-behind")

            // 2. Update the record, as the button does.
            await store.update([behind])
            check("record: the installer's run went well", store.updater.phase == .succeeded, "\(store.updater.phase)")
            check("record: the receipt says only the record changed", store.receipt?.recordOnly == true)
            picture("2-record-receipt")
            await settle()
            guard let after = skill() else { NSApp.terminate(nil); return }
            check("record: the lock file names the files again", lockHash(name) == real, lockHash(name) ?? "none")
            check("record: no longer behind", !store.lockIsBehind(after))
            check("record: up to date", store.status(for: after) == .upToDate, "\(store.status(for: after))")

            // The receipt folds away after a few seconds.
            for _ in 0..<100 where store.receipt != nil { try? await Task.sleep(for: .milliseconds(100)) }

            // 3. A run that stopped partway: the lock behind, and the files neither old nor new.
            putLockBehind(name)
            await store.rescan()
            await store.checkSources(force: true)
            await settle()
            guard let before = skill() else { NSApp.terminate(nil); return }
            let was = store.filesBefore([before])
            let file = URL(fileURLWithPath: before.canonicalPath).appendingPathComponent("SKILL.md")
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(Data("\nhalf written\n".utf8))
                try? handle.close()
            }
            await store.rescan()
            guard let mixed = skill() else { NSApp.terminate(nil); return }
            check("partway: without a run, read as changed here", store.status(for: mixed) == .changedHere, "\(store.status(for: mixed))")
            store.updater.setSample(names: [name], phase: .failed("Stopped."), output: "Updating \(name)…\n", ending: .stopped)
            store.settleFailedRun(before: was)
            check("partway: marked", store.stoppedHalfway(mixed) != nil)
            check("partway: offered as an update", { if case .updateAvailable = store.status(for: mixed) { true } else { false } }(),
                  "\(store.status(for: mixed))")
            let said = if case .failed(let why) = store.updater.phase { why } else { "" }
            check("partway: the run says what it left", said.contains("partway") && said.hasPrefix("Stopped."), said)

            // A folder the installer emptied: no skill is found there afterwards.
            store.updater.setSample(names: [name], phase: .failed("x"), output: "", ending: .stopped)
            store.settleFailedRun(before: ["/nowhere/" + name: .init(name: name, tree: "x", ofSource: true)])
            let said3 = if case .failed(let why) = store.updater.phase { why } else { "" }
            check("emptied: says the folder is empty or gone", said3.contains("empty or gone"), said3)

            // The reader's own edits before a run that failed without writing are not called partway.
            store.updater.setSample(names: [name], phase: .failed("x"), output: "", ending: .exited(1))
            store.settleFailedRun(before: [mixed.canonicalPath: .init(name: name, tree: "0000", ofSource: false)])
            let said4 = if case .failed(let why) = store.updater.phase { why } else { "" }
            check("own edits: not called partway", !said4.contains("partway") && said4.contains("can’t tell"), said4)
            store.updater.setSample(names: [name], phase: .failed("x"), output: "", ending: .stopped)
            store.settleFailedRun(before: was)
            picture("3-partway-failed")
            store.updater.setSample(names: [], phase: .idle, output: "")
            picture("4-partway-later")

            // 4. Untouched files after a failed run.
            store.updater.setSample(names: [name], phase: .failed("x"), output: "", ending: .exited(1))
            store.settleFailedRun(before: store.filesBefore([mixed]))
            let said2 = if case .failed(let why) = store.updater.phase { why } else { "" }
            check("untouched: says no files were changed", said2 == "The installer ended with code 1. No files were changed.", said2)

            // 5. Running it again finishes it, and the mark goes.
            await store.update([mixed])
            await settle()
            guard let done = skill() else { NSApp.terminate(nil); return }
            check("again: the run went well", store.updater.phase == .succeeded, "\(store.updater.phase)")
            check("again: up to date", store.status(for: done) == .upToDate, "\(store.status(for: done))")
            check("again: the mark is gone", store.halfway.isEmpty)
            check("again: the lock file names the files", lockHash(name) == real)

            // The run log: the two real runs, newest last, with how they ended.
            let logged = store.runs(of: done)
            check("log: both runs kept", logged.count == 2, "\(logged.count)")
            check("log: the record run says so", logged.last?.outcome == "wrote the installer’s record", logged.last?.outcome ?? "none")
            check("log: the second run went well", logged.first?.outcome == "went well", logged.first?.outcome ?? "none")
            check("log: the command is kept", logged.first?.command.contains("update \(name)") == true, logged.first?.command ?? "")
            let saved = (try? String(contentsOf: InventoryStore.home.appendingPathComponent("skillori-sources.json"), encoding: .utf8)) ?? ""
            check("log: saved", saved.contains("\"runs\""))
            DebugSnapshots.render(InstallationDetail(installation: done, readAt: Date()).environment(store), size: CGSize(width: 1120, height: 1400),
                                  to: out.appendingPathComponent("6-details.png"))
            picture("5-done")
            NSApp.terminate(nil)
        }
    }
}
#endif
