import AppKit
import Foundation
import SkilloriCore

// A skill its source took away. The source still answers, but the skill's folder is gone and no
// skill by its name is anywhere else in the source: it was removed, not moved. The reader can
// follow the source and remove their copy too, or keep it as their own.

/// Removing a skill from this Mac, from the press until this Mac has been read again.
struct RemoveRun: Equatable {
    let id: Installation.ID
    let name: String
    var isActive = true
    /// Why it didn't go well, in a sentence.
    var failure: String?
    var endedAt: Date?
}

/// A skill that was just removed.
struct RemoveReceipt: Equatable {
    let id: Installation.ID
    let name: String
    let source: String
    let at: Date
    /// Where the folder went in the Trash.
    var trashed: URL?
}

extension InventoryStore {
    // MARK: Telling removed from moved

    /// Whether the source took this skill away: it answers, its full list is in, and neither the
    /// skill's folder nor its name is anywhere in it. Nil-safe for every other skill.
    func isRemovedAtSource(_ installation: Installation) -> Bool {
        guard lostSource(of: installation) == .folderGone, let followed = followedSource(of: installation),
              let catalog = followed.catalog, catalog.isListed else { return false }
        // The installer names a skill's folder after its own name, which may not be the folder's at the source.
        let folder = sourceSubpath(for: installation).map { ($0 as NSString).lastPathComponent }
        let names = [installation.directoryName, installation.displayName, folder].compactMap { $0 }
        // A folder by a like name may be the skill renamed; the source's history may say it was moved.
        if names.contains(where: { catalog.offers($0) || catalog.resembles($0) }) { return false }
        return removal(of: installation)?.movedTo == nil
    }

    /// The reader's skills their sources took away, by name.
    var removedAtSource: [Installation] {
        lostSources.filter(isRemovedAtSource)
    }

    /// The change at the source that took the skill away, once asked for.
    func removal(of installation: Installation) -> SourceChange? {
        sourceKey(for: installation).flatMap { removals[$0] }
    }

    /// Asks the source's history for the change that took the skill away. Once per skill while
    /// Skillori runs, and only while checks are on.
    func loadRemoval(of installation: Installation) async {
        guard checksEnabled, !usesSampleReadings, isRemovedAtSource(installation), let key = sourceKey(for: installation),
              removals[key] == nil, let followed = followedSource(of: installation),
              case .github(let source)? = upstreamSource(for: installation),
              let subpath = sourceSubpath(for: installation) else { return }
        if installerEnvironments.isEmpty { await askInstallerShell() }
        // The skill's own branch, which may not be the one that speaks for the repository.
        if let change = await GitHubTrees.app.lastChange(of: subpath, in: source, isPrivate: followed.catalog?.isPrivate ?? false) {
            removals[key] = change
        }
    }

    /// One sentence on when and how the source took it away.
    func removalSentence(of installation: Installation) -> String {
        guard let change = removal(of: installation) else { return "Its folder is gone and the source has no skill by this name." }
        return "Removed on \(Assist.day(change.date)): “\(change.summary)”."
    }

    // MARK: Removing

    /// Asks the login shell, both ways the installer may start it, where its folders are. False
    /// when either way didn't answer for every variable: then it can't be known where the
    /// installer would delete.
    @discardableResult
    func askInstallerShell(timeout: TimeInterval = 8) async -> Bool {
        let names = Removal.variables + ["XDG_STATE_HOME"]
        async let plain = Self.loginShellAnswer(of: names, interactive: false, timeout: timeout)
        async let interactive = Self.loginShellAnswer(of: names, interactive: true, timeout: timeout)
        let answers = await [plain, interactive]
        installerEnvironments = answers.compactMap { $0?.values }
        return answers.allSatisfy { $0?.complete == true }
    }

    /// Every environment the installer could run with: this app's own and the login shell's.
    private var possibleEnvironments: [[String: String]] {
        [ProcessInfo.processInfo.environment] + installerEnvironments
    }

    /// What removing takes away, worked out from what is on disk now.
    func removalPlan(for installation: Installation) -> Removal.Plan {
        let files = FileManager.default
        return Removal.plan(name: installation.directoryName, canonical: installation.canonicalPath,
                            bindings: installation.bindings.map(\.discoveredPath), home: Self.home.path,
                            environments: possibleEnvironments, inspect: { path in
            guard let about = try? files.attributesOfItem(atPath: path) else { return nil }
            if about[.type] as? FileAttributeType == .typeSymbolicLink {
                let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                var isFolder: ObjCBool = false
                return .link(leadsTo: files.fileExists(atPath: resolved, isDirectory: &isFolder) ? resolved : nil)
            }
            guard about[.type] as? FileAttributeType == .typeDirectory else { return .other }
            return .folder(resolved: URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
        }, resolve: { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path })
    }

    /// Whether the installer's record names the skill, in every place it could keep it; nil when
    /// there is no record Skillori can read.
    private func lockNames(_ name: String) -> Bool? {
        let places = Set(possibleEnvironments.flatMap { SkillsLockFile.defaultLocations(home: Self.home, environment: $0) })
        var read = false
        for url in places where FileManager.default.fileExists(atPath: url.path) {
            guard let lock = try? SkillsLockFile.load(from: url) else { return nil }
            read = true
            if lock.skills[name] != nil { return true }
        }
        return read ? false : nil
    }

    /// Why the plan can't be followed, in a sentence; nil when it can.
    private func refusal(_ installation: Installation, _ plan: Removal.Plan) -> String? {
        if !plan.foreign.isEmpty { return foreignSentence(installation, plan) }
        if plan.folder == nil {
            return "\(installation.directoryName) isn’t a folder the installer keeps, so Skillori removes nothing. "
                + "It may be a link to your own copy."
        }
        return nil
    }

    /// Whether Remove can go ahead as things are on disk now.
    func canRemove(_ installation: Installation) -> Bool {
        refusal(installation, removalPlan(for: installation)) == nil
    }

    private static func place(of path: String) -> String {
        (URL(fileURLWithPath: path).deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    /// What removing will do, for the confirmation.
    func removeSummary(_ installation: Installation) -> String {
        let plan = removalPlan(for: installation)
        if let refusal = refusal(installation, plan) { return refusal }
        let places = Set(([plan.folder].compactMap { $0 } + plan.links).map(Self.place)).sorted()
        let agents = installation.installedAgents.count
        let edited = status(for: installation) == .changedHere ? " It has changes you made here, and they go with it." : ""
        return "It goes from \(Assist.names(places))\(agents > 0 ? ", where \(agents == 1 ? "1 agent reads" : "\(agents) agents read") it" : "")."
            + edited + " It goes to the Trash, so you can put it back, and the installer forgets it."
    }

    private func foreignSentence(_ installation: Installation, _ plan: Removal.Plan) -> String {
        let places = Set(plan.foreign.map(Self.place)).sorted()
        return "Something else named \(installation.directoryName) is in \(Assist.names(places)). The installer would delete it too, "
            + "so Skillori removes nothing. Move or rename that one first."
    }

    /// Follows the source: the skill and its links go to the Trash, and the installer forgets it.
    func remove(_ installation: Installation) async {
        let name = installation.directoryName
        guard !isInstalling, isRemovedAtSource(installation) else { return }
        let source = recordedSource(of: installation) ?? "its source"
        removeReceipt = nil
        remover.clear()
        removeRun = RemoveRun(id: installation.id, name: installation.displayName)
        guard UpdateRunner.isSafeName(name) else {
            return endRemoving("This skill’s folder name can’t be passed to the installer. Nothing was removed.")
        }
        // Asked fresh: where the installer will look, and whether the source only moved it.
        guard await askInstallerShell(timeout: 30) else {
            return endRemoving("Your shell didn’t say where the agents’ folders are, so nothing was removed. Try again.")
        }
        await loadRemoval(of: installation)
        guard isRemovedAtSource(installation) else {
            return endRemoving("The source’s history says it was moved, not removed. Nothing was removed.")
        }
        switch lockNames(name) {
        case nil: return endRemoving("Skillori could not read the installer’s record, so nothing was removed.")
        case false?: return endRemoving("The installer has no record of \(name), so nothing was removed.")
        case true?: break
        }
        let plan = removalPlan(for: installation)
        if let refusal = refusal(installation, plan) { return endRemoving(refusal) }
        guard let folder = plan.folder else { return endRemoving("Nothing was removed.") }
        // The installer deletes for good, so it is left nothing of the skill to delete.
        let files = FileManager.default
        var trashed: NSURL?
        do { try files.trashItem(at: URL(fileURLWithPath: folder), resultingItemURL: &trashed) } catch {
            return endRemoving("Skillori could not move it to the Trash, so nothing was removed.")
        }
        for link in plan.links { try? files.trashItem(at: URL(fileURLWithPath: link), resultingItemURL: nil) }
        let command = ["--yes", UpdateRunner.installerPackage, "remove", name, "-g", "-y"]
        let shown = (UpdateRunner.environmentPrefix + ["npx"] + command.dropFirst()).joined(separator: " ")
        let started = Date()
        _ = await remover.run(names: [name], commands: [command], shown: shown)
        let ended = remover.endedAt ?? Date()
        await rescan()
        var failure: String?
        if lockNames(name) != false {
            removeCommand = shown
            failure = "It is in the Trash, but the installer’s record may still name it. Run its command in Terminal to clear that."
        } else {
            showRemoveReceipt(RemoveReceipt(id: installation.id, name: installation.displayName, source: source, at: Date(),
                                            trashed: trashed as URL?))
        }
        // What was chosen for it goes either way: it is no longer here.
        forgetChoices(for: installation)
        let how = failure == nil ? "removed it" : Self.runOutcome(remover.phase, ending: remover.ending, recordOnly: false)
        log(RunRecord(names: [name], command: shown, started: started, ended: ended, outcome: how))
        endRemoving(failure)
    }

    private func endRemoving(_ failure: String?) {
        removeRun?.isActive = false
        removeRun?.failure = failure
        removeRun?.endedAt = Date()
        if failure == nil { removeRun = nil }
    }

    /// The latest attempt to remove this skill, while it runs, and for half an hour after it went wrong.
    func removeRun(of id: Installation.ID) -> RemoveRun? {
        guard let run = removeRun, run.id == id else { return nil }
        if let ended = run.endedAt, Date().timeIntervalSince(ended) > Self.runResultLifetime { return nil }
        return run
    }

    func removeRun(of installation: Installation) -> RemoveRun? { removeRun(of: installation.id) }

    /// Lets go of an attempt that went wrong, once the reader has seen it.
    func dismissRemoveRun() {
        if removeRun?.isActive == false { removeRun = nil }
    }

    private func showRemoveReceipt(_ new: RemoveReceipt) {
        removeReceipt = new
        lastRemoved = new
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if self?.removeReceipt == new { self?.removeReceipt = nil }
        }
    }
}
