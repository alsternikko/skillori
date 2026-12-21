import AppKit
import SkilloriCore
import SkilloriUI
import SwiftUI

/// One repository the reader has skills from: what it has that they don't, each with a button
/// that adds it, and under that the ones they have.
struct SourceSkillsPage: View {
    @Environment(InventoryStore.self) private var store
    let id: String
    let backTitle: String
    var back: () -> Void
    var open: (LibraryPage) -> Void

    var body: some View {
        VStack(spacing: 6) {
            Crumb(title: backTitle, action: back)
            if let source = store.followedSource(id) {
                page(source)
            } else {
                ListCard {
                    Text("None of your skills come from this source any more.")
                        .font(TypeRole.sans(13)).foregroundStyle(Palette.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }
            }
        }
        .onKeyPress(.escape) { back(); return .handled }
    }

    private func page(_ source: FollowedSource) -> some View {
        let news = store.news(from: source)
        let fresh = Set(news.map(\.subpath)), target = store.addTarget(for: source)
        // New ones first, then the rest, each in name order.
        let missing = news + store.missing(from: source).filter { !fresh.contains($0.subpath) }
        let mine = Assist.mine(store).filter { skill in skill.installations.contains { here in source.installed.contains { $0.id == here.id } } }
        return ScrollView {
            LazyVStack(spacing: 6) {
                header(source, mine: mine.count, missing: missing.count, news: news)
                if let receipt = store.addReceipt, receipt.source == id {
                    lit(Assist.addedTodo(receipt, id: "added"))
                } else if let run = store.addRun(from: id) {
                    lit(runTodo(run, source: source))
                }
                if !missing.isEmpty { missingCard(missing, fresh: fresh, source: source, target: target) }
                card(label: "On this Mac · \(mine.count)") {
                    ForEach(mine) { skill in
                        SkillLine(name: skill.name, description: skill.primary.frontmatter.description,
                                  note: Assist.note(for: skill, store: store)) { open(.skill(skill.primary.id)) }
                    }
                }
            }
            .animation(Motion.fold, value: [store.addReceipt?.source ?? "", store.addRun == nil ? "" : "+",
                                            String(store.adder.lastLines(3).count), String(missing.count)])
        }
        .scrollIndicators(.never)
    }

    private func header(_ source: FollowedSource, mine: Int, missing: Int, news: [OfferedSkill]) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(source.name).font(TypeRole.sans(24, .medium)).tracking(-0.4).lineLimit(1).truncationMode(.middle)
                Text(summary(source, mine: mine, missing: missing))
                    .font(TypeRole.sans(13)).foregroundStyle(Palette.ink2)
                // Not before the list is in: what it starts with depends on it.
                if source.catalog?.isListed == true { watchRow(source).padding(.top, 8) }
            }
            Spacer(minLength: 12)
            if !news.isEmpty {
                Button("Skip new") { store.passOn(news, from: id) }.buttonStyle(PillButtonStyle())
                    .help(store.watch(for: source) == .notify ? "Takes \(news.count == 1 ? "it" : "them") off your list of things to do"
                          : "Stops marking \(news.count == 1 ? "it" : "them") as new")
            }
            if let url = source.source.webURL() {
                Button("Open source") { NSWorkspace.shared.open(url) }.buttonStyle(PillButtonStyle())
            }
        }
        .padding(EdgeInsets(top: 18, leading: 20, bottom: 18, trailing: 18))
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Radius.block, style: .circular))
    }

    /// How much the reader hears about new skills here, with the three choices.
    private func watchRow(_ source: FollowedSource) -> some View {
        let current = store.watch(for: source)
        return HStack(spacing: 6) {
            LabelText("New skills").foregroundStyle(Palette.ink2).padding(.trailing, 4)
            ForEach(SourceWatch.allCases, id: \.self) { watch in
                Button(Self.title(of: watch)) { store.setWatch(watch, for: id) }
                    .buttonStyle(PillButtonStyle(prominent: watch == current, compact: true))
                    .help(Self.meaning(of: watch))
                    .accessibilityHint(Self.meaning(of: watch))
                    .accessibilityAddTraits(watch == current ? [.isButton, .isSelected] : .isButton)
            }
            Text(watchNote(source, current)).font(TypeRole.sans(12)).foregroundStyle(Palette.ink3)
                .lineLimit(2).padding(.leading, 6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("New skills")
    }

    private static func title(of watch: SourceWatch) -> String {
        switch watch {
        case .notify: "Notify"
        case .quiet: "Quiet"
        case .off: "Off"
        }
    }

    private static func meaning(of watch: SourceWatch) -> String {
        switch watch {
        case .notify: "A notification and a line among your things to do when it adds a skill."
        case .quiet: "Marked here and in your library. No notification."
        case .off: "Not counted. Your skills from here are still checked for updates."
        }
    }

    /// What the choice means, and why Skillori picked it when the reader has not.
    private func watchNote(_ source: FollowedSource, _ current: SourceWatch) -> String {
        let meaning = Self.meaning(of: current)
        guard source.catalog?.watch == nil else { return meaning }
        let (have, total) = store.share(of: source)
        guard total > 0 else { return meaning }
        let why = current == .notify ? "you have half or more of its skills" : "you picked \(have) of its \(total)"
        return meaning + " Set for you, since \(why)."
    }

    private func summary(_ source: FollowedSource, mine: Int, missing: Int) -> String {
        guard source.catalog?.isListed == true else {
            if source.catalog?.isCutShort == true { return "Too many files for GitHub to list in one answer. Open it to see what else it has." }
            return store.checksEnabled ? "It has not answered yet, so what else it has is not known." : "Update checks are off, so what else it has is not known."
        }
        let have = "You have \(mine) of its skills"
        return missing == 0 ? have + ", and there are no others." : have + ". It has \(missing) more."
    }

    private func missingCard(_ skills: [OfferedSkill], fresh: Set<String>, source: FollowedSource, target: AddTarget) -> some View {
        let agents = store.agentNames(target.agents)
        return card(label: "Not on this Mac · \(skills.count)",
                    note: agents.isEmpty ? nil : "Added for \(Assist.names(agents)), like most of your skills from here.") {
            ForEach(skills) { skill in
                OfferedLine(skill: skill, source: source, target: target, isNew: fresh.contains(skill.subpath))
                    // Read as it comes into view, not for the whole list at once.
                    .task(id: skill.fileID) { await store.describe(skill, in: id) }
            }
        }
    }

    private func card(label: String, note: String? = nil, @ViewBuilder rows: () -> some View) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                LabelText(label).foregroundStyle(Palette.ink2)
                Spacer(minLength: 12)
                if let note { Text(note).font(TypeRole.sans(12)).foregroundStyle(Palette.ink3).lineLimit(1) }
            }
            .padding(EdgeInsets(top: 10, leading: 12, bottom: 6, trailing: 12))
            rows()
        }
        .padding(6)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Radius.block, style: .circular))
    }

    /// The run, on this page: the lines below have the buttons, so this one only tells.
    private func runTodo(_ run: AddRun, source: FollowedSource) -> Todo {
        let what = Assist.names(run.titles)
        return Todo(id: "adding", app: nil, title: run.isActive ? "Adding \(what)" : "Could not add \(what)",
                    detail: run.failure ?? "The installer fetches it from \(source.name).",
                    button: "", act: .refresh, adding: run)
    }

    private func lit(_ todo: Todo) -> some View {
        TodoLine(todo: todo, tone: .new, here: .source(id), open: open)
            .padding(.horizontal, 20).padding(.vertical, 6)
            .foregroundStyle(Tone.new.blockForeground)
            .background { Tone.new.blockBackground(phase: 3) }
            .transition(.opacity)
    }
}

/// A skill at a source that is not on this Mac: its name, what it is for, and the button that adds it.
private struct OfferedLine: View {
    @Environment(InventoryStore.self) private var store
    let skill: OfferedSkill
    let source: FollowedSource
    let target: AddTarget
    let isNew: Bool

    var body: some View {
        let adding = store.addRun.map { $0.isActive && $0.source == source.id && $0.skills.contains { $0.subpath == skill.subpath } } ?? false
        HStack(spacing: 16) {
            HStack(spacing: 8) {
                Text(skill.title).font(TypeRole.sans(13, .medium)).lineLimit(1)
                if isNew { StatusChip("New", kind: .new) }
            }
            .frame(width: 240, alignment: .leading)
            Text(SkillLine.short(skill.detail?.summary)).font(TypeRole.sans(13)).foregroundStyle(Palette.ink2).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(skill.detail?.summary ?? "")
            if let url = source.source.webURL(subpath: skill.subpath) {
                Button("Read") { NSWorkspace.shared.open(url) }.buttonStyle(PillButtonStyle(compact: true))
                    .help("Opens the skill on GitHub")
                    .accessibilityLabel("Read \(skill.title) on GitHub")
            }
            if store.canAdd(skill, from: source, to: target) {
                Button(adding ? "Adding…" : "▶ Add") { Task { await store.add([skill], from: source.id) } }
                    .buttonStyle(PillButtonStyle(prominent: true, compact: true))
                    .disabled(store.isInstalling)
                    .help(store.addCommandText(for: skill, from: source, to: target))
                    .accessibilityLabel("Add \(skill.title)")
            } else {
                LabelText(store.isNameTaken(skill) ? "Name in use" : "Can’t add here").foregroundStyle(Palette.ink3)
                    .help(store.isNameTaken(skill) ? "You have another skill with this name. Adding this one would replace it."
                          : "Something else has its folder on this Mac, or its name can’t be passed to the installer.")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }
}
