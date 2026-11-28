#if DEBUG
import AppKit
import SkilloriCore
import SwiftUI

/// Debug builds only: `SKILLORI_RUN_RESULT_PROBE=/some/file` (with `SKILLORI_SAMPLE_READINGS=1`)
/// checks when a finished update's result is still shown and when it is spent, and writes one
/// PASS/FAIL line per check. The panel once kept "Updated", greyed out, over a skill whose source
/// had moved on two days after the run, while the library offered Update for the same skill.
@MainActor
enum DebugRunResultProbe {
    static func runIfRequested(store: InventoryStore) {
        if let dir = ProcessInfo.processInfo.environment["SKILLORI_RUN_RESULT_PICTURES"] { pictures(store: store, to: dir) }
        guard let path = ProcessInfo.processInfo.environment["SKILLORI_RUN_RESULT_PROBE"] else { return }
        Task { @MainActor in
            var lines: [String] = []
            @MainActor func check(_ name: String, _ ok: Bool, _ note: String = "") {
                lines.append("\(ok ? "PASS" : "FAIL")  \(name)\(note.isEmpty ? "" : "  (\(note))")")
                try? lines.joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
            }
            @MainActor func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

            while store.inventory == nil || store.isScanning || store.isChecking { await pause(100) }
            // The sample answers arrive with the first check, a moment after the first reading.
            for _ in 0..<100 where store.updatable.isEmpty { await pause(100) }
            guard let skill = store.updatable.first, let target = store.runTarget(of: skill) else {
                check("a sample skill with an update", false)
                NSApp.terminate(nil)
                return
            }
            let names = [skill.directoryName]
            let now = [skill.id: target]
            let older = [skill.id: String(repeating: "0", count: 40)]
            let output = "✓ Updated \(skill.directoryName)\n"
            let failure = UpdateRunner.Phase.failed("The installer ended with code 1.")

            store.setSampleAttempt(Date().addingTimeInterval(-60))
            store.setSampleRunRead(nil)
            store.updater.setSample(names: names, phase: .succeeded, output: output, targets: now)
            check("a run that just went well is shown until the check after it", store.currentRun == .succeeded, "\(store.currentRun)")
            store.setSampleAttempt(Date().addingTimeInterval(1))
            check("a check before this Mac is read again doesn't end it", store.currentRun == .succeeded, "\(store.currentRun)")
            store.setSampleRunRead(Date().addingTimeInterval(2))
            check("nor one that began before that read", store.currentRun == .succeeded, "\(store.currentRun)")
            store.setSampleAttempt(Date().addingTimeInterval(3))
            check("after the check that follows the read, a skill that still differs gets its run button back",
                  store.currentRun == .idle, "\(store.currentRun)")
            store.setSampleRunRead(nil)

            store.setSampleAttempt(Date().addingTimeInterval(-60))
            store.updater.setSample(names: names, phase: .succeeded, output: output, targets: older)
            check("a success for an older revision is not shown for the newer one", store.currentRun == .idle, "\(store.currentRun)")

            store.updater.setSample(names: names, phase: failure, output: output, targets: now)
            check("a failure for this revision is shown", store.currentRun == failure, "\(store.currentRun)")
            store.updater.setSample(names: names, phase: failure, output: output, targets: older)
            check("a failure for an older revision is not", store.currentRun == .idle, "\(store.currentRun)")

            store.updater.setSample(names: names, phase: .running, output: output, targets: older)
            check("a run in progress is always shown", store.currentRun == .running, "\(store.currentRun)")

            // A plugin with no run behind it has nothing to say.
            if let plugin = store.pluginRecords.first {
                check("a plugin with no run has no result", !store.pluginRunIsCurrent(for: [plugin]) || store.pluginUpdater.isRunning)
            }
            check("a Codex add with no run has no result", !store.codexRunHasResult(for: ["example@catalog"]))

            store.updater.setSample(names: [], phase: .idle, output: "")
            NSApp.terminate(nil)
        }
    }

    /// `SKILLORI_RUN_RESULT_PICTURES=/some/dir`, on this Mac's own skills (it saves nothing): the
    /// first skill with an update, after an old run of it that went well, as the panel, the
    /// library and the skill's page show it. The state the panel once showed as "Updated".
    private static func pictures(store: InventoryStore, to dir: String) {
        Task { @MainActor in
            let out = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            while store.inventory == nil || store.isScanning || store.isChecking { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(1500))
            while store.isScanning || store.isChecking { try? await Task.sleep(for: .milliseconds(100)) }
            guard let skill = store.updatable.first else {
                try? "no skill with an update\n".write(to: out.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
                return
            }
            // A run of this skill two days ago, for the revision before the one the source has now.
            store.updater.setSample(names: [skill.directoryName], phase: .succeeded,
                                    output: "Updating \(skill.directoryName)…\n✓ Updated \(skill.directoryName)\n✓ Updated 1 skill(s)\n",
                                    targets: [skill.id: String(repeating: "0", count: 40)])
            let width = StatusPanelController.panelWidth
            let group = PanelModel.live(from: store).groups.first?.id
            DebugSnapshots.picture(PanelBackdrop { MenuPanel().frame(width: width) }.environment(store),
                                   size: CGSize(width: 420, height: 760), to: out.appendingPathComponent("panel.png"))
            DebugSnapshots.picture(PanelBackdrop { MenuPanel(opened: Set([group].compactMap { $0 })).frame(width: width) }.environment(store),
                                   size: CGSize(width: 420, height: 820), to: out.appendingPathComponent("panel-open.png"))
            let lib = CGSize(width: 1120, height: 800)
            DebugSnapshots.render(LibraryView().environment(store), size: lib, to: out.appendingPathComponent("library.png"))
            DebugSnapshots.render(LibraryView(path: [.skill(skill.id)]).environment(store), size: lib,
                                  to: out.appendingPathComponent("skill-page.png"))
            let note = "\(skill.displayName): run shown \(store.currentRun), says \(store.newSincePhrase(for: skill) ?? "nothing about a recent fetch")\n"
            try? note.write(to: out.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}
#endif
