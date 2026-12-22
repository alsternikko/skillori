import Foundation
import SkilloriCore

// Skills a source has that are not on this Mac. The check already fetches each source's whole
// list of files; this keeps what the list says about the rest of the source: which skills it
// has, and which of them came since Skillori first looked.

/// A repository some of the reader's skills come from.
struct FollowedSource: Identifiable {
    /// The repository's name in lower case. One repository is one source here, whichever branch
    /// a skill was taken from.
    let id: String
    let source: UpstreamSource
    /// The reader's skills from it.
    let installed: [Installation]
    /// What it has, once it has answered.
    let catalog: SourceCatalog?

    var name: String { source.name }
}

/// Adding skills from a source: the run, from the press of the button until this Mac has been read again.
struct AddRun: Equatable {
    let source: String
    var skills: [OfferedSkill]
    var isActive = true
    /// Why it didn't go well, in a sentence.
    var failure: String?
    var endedAt: Date?

    var titles: [String] { skills.map(\.title) }
}

/// Where skills from a source would go, and what is there already. Worked out once for a whole list.
struct AddTarget {
    let agents: [String]
    /// The names in each skills folder the installer would write to.
    let contents: [String: [String]]
}

/// Skills that were just added, shown for a moment in their line's place.
struct AddReceipt: Equatable {
    let source: String
    let sourceName: String
    let titles: [String]
    let installations: [Installation.ID]
    let agents: [String]
    let at: Date
}

extension InventoryStore {
    /// Something writes skills right now. The installer keeps one lock file, so only one run at a time.
    var isInstalling: Bool { updater.isRunning || adder.isRunning || remover.isRunning || addRun?.isActive == true || removeRun?.isActive == true }

    // MARK: Sources

    var followedSources: [FollowedSource] {
        var groups: [String: (sources: [UpstreamSource], installed: [Installation])] = [:]
        for installation in own where sourceKey(for: installation) != nil {
            guard case .github(let source)? = upstreamSource(for: installation) else { continue }
            groups[source.name.lowercased(), default: ([], [])].sources.append(source)
            groups[source.name.lowercased()]?.installed.append(installation)
        }
        return groups.map { key, group in
            // Skills from two branches of one repository: the default branch speaks for it.
            let source = group.sources.min { ($0.ref ?? "") < ($1.ref ?? "") }!
            return FollowedSource(id: key, source: source, installed: group.installed, catalog: catalogs[key])
        }
        .sorted { $0.id < $1.id }
    }

    func followedSource(_ id: String) -> FollowedSource? { followedSources.first { $0.id == id } }

    /// The source's page in the library, for a skill that came from a repository.
    func followedSource(of installation: Installation) -> FollowedSource? {
        guard sourceKey(for: installation) != nil, case .github(let source)? = upstreamSource(for: installation) else { return nil }
        return followedSource(source.name.lowercased())
    }

    /// Tells which of a source's skills the reader has.
    func installedTest(for followed: FollowedSource) -> (OfferedSkill) -> Bool {
        let offered = Set((followed.catalog?.offered ?? []).map(\.subpath))
        var paths = Set<String>(), names = Set<String>()
        for installation in followed.installed {
            let path = sourceSubpath(for: installation) ?? ""
            // The folder settles it. The name is for one whose folder the list leaves out, such as
            // a copy for another agent, or one that has moved since.
            if offered.contains(path) { paths.insert(path) } else {
                names.formUnion([installation.directoryName.lowercased(), installation.displayName.lowercased()])
            }
        }
        return { skill in
            paths.contains(skill.subpath) || names.contains(skill.folderName.lowercased()) || names.contains(skill.title.lowercased())
        }
    }

    /// The source's skills that are not on this Mac, in name order.
    func missing(from followed: FollowedSource) -> [OfferedSkill] {
        let isInstalled = installedTest(for: followed)
        return (followed.catalog?.offered ?? [])
            .filter { $0.detail?.isHidden != true && !isInstalled($0) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// How much the reader hears about new skills at this source: what they chose, or else what
    /// their share of its skills says.
    func watch(for followed: FollowedSource) -> SourceWatch {
        if let chosen = followed.catalog?.watch { return chosen }
        return usualWatch(for: followed)
    }

    /// What a source is set to until the reader chooses.
    func usualWatch(for followed: FollowedSource) -> SourceWatch {
        let (have, total) = share(of: followed)
        return SourceWatch.usual(have: have, of: total)
    }

    /// How many of the source's skills the reader has, of how many it offers. What is new there
    /// now is left out, or news would tip its own source over to quiet the moment it comes; and
    /// so is what is read later, such as which skills are hidden, so looking at the page changes nothing.
    func share(of followed: FollowedSource) -> (have: Int, total: Int) {
        guard let catalog = followed.catalog, catalog.isListed else { return (0, 0) }
        let fresh = Set(catalog.unsettled.map(\.subpath))
        let offered = catalog.offered.filter { !fresh.contains($0.subpath) }
        let isInstalled = installedTest(for: followed)
        return (offered.filter(isInstalled).count, offered.count)
    }

    /// The reader's choice for a source. Turned off, what is new there now is news no more, and
    /// so is what comes while it is off.
    func setWatch(_ watch: SourceWatch, for id: String) {
        guard catalogs[id] != nil else { return }
        catalogs[id]?.watch = watch
        if watch == .off, let unsettled = catalogs[id]?.unsettled { catalogs[id]?.settle(unsettled) }
        save()
    }

    /// The source's skills that turned up since Skillori first looked, and that can be added. The
    /// others are left out: there would be nothing to do about the news.
    func news(from followed: FollowedSource) -> [OfferedSkill] {
        guard checksEnabled, let catalog = followed.catalog, catalog.hasNews, watch(for: followed) != .off else { return [] }
        let isInstalled = installedTest(for: followed), target = addTarget(for: followed)
        return catalog.news.filter { !isInstalled($0) && !isNameTaken($0) && canAdd($0, from: followed, to: target) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Every source with new skills the reader wants to be told about.
    var sourceNews: [(source: FollowedSource, skills: [OfferedSkill])] { news(where: .notify) }

    /// Sources with new skills that are only marked where the source is shown.
    var quietNews: [(source: FollowedSource, skills: [OfferedSkill])] { news(where: .quiet) }

    private func news(where wanted: SourceWatch) -> [(source: FollowedSource, skills: [OfferedSkill])] {
        guard checksEnabled, catalogs.values.contains(where: \.hasNews) else { return [] }
        return followedSources.filter { $0.catalog?.hasNews == true && watch(for: $0) == wanted }
            .map { ($0, news(from: $0)) }.filter { !$0.1.isEmpty }
    }

    /// Another skill of the reader's has the name the installer would give this one.
    func isNameTaken(_ skill: OfferedSkill) -> Bool {
        let name = skill.installName
        return own.contains { installation in
            (installation.directoryName.lowercased() == name || Adoption.installName(installation.displayName) == name)
                && !installation.bindings.allSatisfy { isOurLeftover($0.discoveredPath) }
        }
    }

    /// The reader has seen these and does not want to be told about them. They stay on the source's page.
    func passOn(_ skills: [OfferedSkill], from source: String) {
        catalogs[source]?.settle(skills)
        // An attempt that went wrong is let go of with them.
        if addRun?.source == source, addRun?.isActive == false { addRun = nil }
        save()
    }

    // MARK: What a check brings

    /// New skills read per source in one check. The rest are read by the next one.
    private static let readsPerCheck = 12

    /// Takes in the lists the sources just gave. The `SKILL.md` of a new skill is read too, so
    /// the line about it can say what it is for.
    func takeLists(_ survey: UpstreamChecker.Survey, forgetting: Bool) async {
        let now = Date()
        let followed = followedSources
        for source in followed {
            guard let (asked, tree) = survey.trees.first(where: { $0.key.name.lowercased() == source.id && $0.key.ref == source.source.ref }) else { continue }
            var catalog = catalogs[source.id] ?? SourceCatalog()
            catalog.take(tree, of: source.source, isPrivate: survey.privateSources.contains(asked), at: now)
            catalogs[source.id] = catalog
        }
        if forgetting {
            let ids = Set(followed.map(\.id))
            catalogs = catalogs.filter { ids.contains($0.key) }
        }
        settleInstalled()
        // Nothing is kept for later from a source that is off: turned on again, it starts from now.
        for source in followedSources where source.catalog?.watch == .off {
            if let unsettled = source.catalog?.unsettled, !unsettled.isEmpty { catalogs[source.id]?.settle(unsettled) }
        }
        let unread = followedSources.flatMap { source in
            (source.catalog?.unsettled ?? []).filter { $0.detail == nil }.prefix(Self.readsPerCheck).map { (source.id, $0) }
        }
        await withTaskGroup(of: Void.self) { group in
            for (id, skill) in unread { group.addTask { await self.describe(skill, in: id) } }
        }
    }

    /// A skill the reader has is not news, and is not again if they remove it later.
    private func settleInstalled() {
        for source in followedSources {
            let here = (source.catalog?.unsettled ?? []).filter(installedTest(for: source))
            if !here.isEmpty { catalogs[source.id]?.settle(here) }
        }
    }

    /// Reads what a skill at a source says about itself. Nothing is asked while checks are off.
    func describe(_ skill: OfferedSkill, in id: String) async {
        guard checksEnabled, !usesSampleReadings, skill.detail == nil, let followed = followedSource(id),
              // GitHub's file host can lag behind its list: text from another version is not kept.
              let data = await GitHubTrees.app.skillFile(of: skill, in: followed.source, isPrivate: followed.catalog?.isPrivate ?? false), skill.isItsFile(data) else { return }
        catalogs[id]?.describe(skill.fileID, as: OfferedSkill.Detail(skillFile: data, folderName: skill.folderName))
    }

    // MARK: Adding

    /// The installer's agents a skill from this source is added for: those most of the reader's
    /// skills from there are installed for.
    func agentsForAdding(from followed: FollowedSource) -> [String] {
        // Separate copies of a skill are one skill in several places.
        let skills = Dictionary(grouping: followed.installed, by: { $0.directoryName.lowercased() }).values
        return Adoption.usualAgents(for: skills.map { $0.flatMap { [$0.canonicalPath] + $0.bindings.map(\.discoveredPath) } }, home: Self.home.path)
    }

    /// Those agents' names, for a person to read. The shared folder is read by several agents.
    func agentNames(_ agents: [String]) -> [String] {
        agents.map { id in
            Adoption.agentForFolder.first { $0.value == id }?.key == ".agents/skills" ? "agents that read ~/.agents/skills"
                : Self.agentNames[id] ?? id
        }
    }

    private static let agentNames = [
        "claude-code": "Claude Code", "cursor": "Cursor", "grok": "Grok", "gemini-cli": "Gemini CLI", "antigravity": "Antigravity",
        "antigravity-cli": "Antigravity CLI", "github-copilot": "GitHub Copilot", "opencode": "OpenCode", "amp": "Amp", "goose": "Goose",
        "devin": "Devin", "crush": "Crush", "droid": "Droid", "kiro-cli": "Kiro", "roo": "Roo", "kilo": "Kilo", "junie": "Junie", "augment": "Augment",
    ]

    /// Whether this folder is what an attempt that ended badly left behind, untouched since. It
    /// was not there before, so another try may write over it. Anything changed or put there
    /// later makes it the reader's.
    private func isOurLeftover(_ path: String) -> Bool {
        guard let left = addLeftovers[path] else { return false }
        return Self.fingerprint(of: path) == left
    }

    /// What is in a folder, down to when each file was written. Nil when it can't be read whole.
    private static func fingerprint(of path: String) -> String? {
        let files = FileManager.default
        func line(_ path: String, as name: String) -> String? {
            guard let about = try? files.attributesOfItem(atPath: path) else { return nil }
            let link = (try? files.destinationOfSymbolicLink(atPath: path)) ?? ""
            let written = (about[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(name)|\(about[.type] ?? "")|\(about[.size] ?? 0)|\(about[.systemFileNumber] ?? 0)|\(written)|\(link)"
        }
        guard let top = line(path, as: "") else { return nil }
        // A link is told by where it leads; what is there has a fingerprint of its own.
        if (try? files.destinationOfSymbolicLink(atPath: path)) != nil { return top }
        guard let inside = try? files.subpathsOfDirectory(atPath: path) else { return nil }
        let lines = inside.sorted().map { line(path + "/" + $0, as: $0) }
        return lines.contains(nil) ? nil : ([top] + lines.compactMap { $0 }).joined(separator: "\n")
    }

    func addTarget(for followed: FollowedSource) -> AddTarget {
        let agents = agentsForAdding(from: followed)
        let contents = Adoption.folders(of: agents, home: Self.home.path).map { folder in
            // Anything at all counts, a folder that is no skill and a dead link included.
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            return (folder, names.filter { !isOurLeftover(folder + "/" + $0) })
        }
        return AddTarget(agents: agents, contents: Dictionary(uniqueKeysWithValues: contents))
    }

    private func addition(of skill: OfferedSkill, from followed: FollowedSource, to target: AddTarget) -> Adoption? {
        Adoption.addition(of: skill, from: followed.source, agents: target.agents, home: Self.home.path) { target.contents[$0] ?? [] }
    }

    /// Whether Skillori can add this skill as it stands.
    func canAdd(_ skill: OfferedSkill, from followed: FollowedSource, to target: AddTarget) -> Bool {
        addition(of: skill, from: followed, to: target) != nil
    }

    private static func commandText(_ commands: [[String]]) -> String {
        commands.map { (UpdateRunner.environmentPrefix + ["npx"] + $0.dropFirst()).joined(separator: " ") }.joined(separator: " && ")
    }

    /// The installer command that adds this one, as it would be typed.
    func addCommandText(for skill: OfferedSkill, from followed: FollowedSource, to target: AddTarget) -> String {
        Self.commandText(Adoption.commands(for: [addition(of: skill, from: followed, to: target)].compactMap { $0 },
                                           package: UpdateRunner.installerPackage).map(\.arguments))
    }

    /// Has the installer add these skills from their source, for the agents that have the others from there.
    func add(_ skills: [OfferedSkill], from id: String) async {
        guard !isInstalling, !skills.isEmpty, let asked = followedSource(id) else { return }
        let source = asked.source
        addReceipt = nil
        adder.clear()
        addRun = AddRun(source: id, skills: skills)
        // The installer names the folder after what SKILL.md says now, which may not be what it
        // said at the last check. So it is read anew, and the name is checked against what is here.
        var current: [OfferedSkill] = []
        for skill in skills {
            guard let data = await GitHubTrees.app.skillFile(of: skill, in: source, isPrivate: asked.catalog?.isPrivate ?? false) else {
                return endAdding("Skillori could not read \(skill.title) at \(source.name). Nothing was added.")
            }
            let detail = OfferedSkill.Detail(skillFile: data, folderName: skill.folderName)
            guard !detail.isHidden else {
                return endAdding("\(source.name) does not offer \(skill.title) for installing. Nothing was added.")
            }
            current.append(OfferedSkill(subpath: skill.subpath, folderName: skill.folderName, fileID: skill.fileID, detail: detail))
        }
        guard let followed = followedSource(id) else { return endAdding("None of your skills come from this source any more. Nothing was added.") }
        addRun?.skills = current
        let target = addTarget(for: followed)
        var plans: [Adoption] = []
        for skill in current {
            guard let plan = addition(of: skill, from: followed, to: target) else {
                return endAdding("\(skill.title) can’t be added: its folder name is taken on this Mac, or can’t be passed to the installer.")
            }
            plans.append(plan)
        }
        let commands = Adoption.commands(for: plans, package: UpdateRunner.installerPackage).map(\.arguments)
        let names = plans.map(\.folderName), shown = Self.commandText(commands), started = Date()
        _ = await adder.run(names: names, commands: commands, shown: shown)
        let ended = adder.endedAt ?? Date()
        await rescan()
        // What the installer says is one thing, what is in the folders and its record another: a
        // run stopped at the very end has added the skill all the same.
        let now = followedSource(id)
        let isInstalled = now.map { installedTest(for: $0) } ?? { _ in false }
        let absent = current.filter { !isInstalled($0) }
        settleInstalled()
        var failure: String?
        if !absent.isEmpty {
            let left = Adoption.folders(of: target.agents, home: Self.home.path).flatMap { folder in
                absent.map { folder + "/" + $0.installName }
            }.filter { (try? FileManager.default.attributesOfItem(atPath: $0)) != nil }
            for path in left { addLeftovers[path] = Self.fingerprint(of: path) }
            let why = switch adder.ending {
            case .stopped: "Stopped."
            case .timedOut: "Stopped after five minutes without finishing."
            default: if case .failed(let why) = adder.phase { why } else { "The installer finished without adding \(Assist.names(absent.map(\.title)))." }
            }
            failure = why + (left.isEmpty ? " Nothing was left behind." : " It left some files behind. Trying again replaces them.")
        }
        if failure == nil, let now {
            let installations = now.installed.filter { names.contains($0.directoryName) }.map(\.id)
            showAddReceipt(AddReceipt(source: id, sourceName: now.name, titles: current.map(\.title), installations: installations,
                                      agents: agentNames(target.agents), at: Date()))
        }
        Notifier.shared.runEnded(names: names, phase: failure.map { .failed($0) } ?? .succeeded, added: true)
        let how = if case .succeeded = adder.phase { "ended without adding it" } else { Self.runOutcome(adder.phase, ending: adder.ending, recordOnly: false) }
        log(RunRecord(names: names, command: shown, started: started, ended: ended, outcome: failure == nil ? "added it" : how))
        endAdding(failure)
        let keys = Set((now?.installed ?? []).filter { names.contains($0.directoryName) }.compactMap { sourceKey(for: $0) })
        if !keys.isEmpty { await checkSources(force: true, only: keys) }
    }

    /// Ends the attempt. With no failure there is nothing more to say about it than the receipt does.
    private func endAdding(_ failure: String?) {
        addRun?.isActive = false
        addRun?.failure = failure
        addRun?.endedAt = Date()
        if failure == nil { addRun = nil }
        save()
    }

    /// The latest attempt to add from this source, while it runs, and for half an hour after it went wrong.
    func addRun(from id: String) -> AddRun? {
        guard let run = addRun, run.source == id else { return nil }
        if let ended = run.endedAt, Date().timeIntervalSince(ended) > Self.runResultLifetime { return nil }
        return run
    }

    private func showAddReceipt(_ new: AddReceipt) {
        addReceipt = new
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.addReceipt == new { self?.addReceipt = nil }
        }
    }
}
