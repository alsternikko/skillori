import SkilloriCore
import SkilloriUI
import SwiftUI

// What an update means, in words, without anything that has to interpret it: what its author
// wrote about each change, and what the files themselves show. Both are asked for only when the
// sheet is opened.

/// The two halves of the summary: what the files show, and what the author says. They arrive on their own.
struct UpdateSummary: Equatable {
    var facts: SkillFacts
    var author: AuthorNotes
}

/// What the author wrote about the changes, from the source's history.
enum AuthorNotes: Equatable {
    /// The changes the copy doesn't have, newest first. `since` is the day the copy's version was
    /// written, and `isWhole` whether these are all of them.
    case since(Date, [Note], isWhole: Bool)
    /// The copy is none of the `versions` it was compared with, so these are only the source's latest.
    case latest([Note], versions: Int)
    /// There is nothing to say about this copy.
    case none
    /// GitHub didn't answer.
    case unavailable
    /// The copy on this Mac couldn't be read, so nothing was asked.
    case unreadable

    struct Note: Equatable, Identifiable {
        let id: String
        let date: Date
        let text: CommitNote
    }
}

extension InventoryStore {
    /// The most files read for the summary.
    private static let summaryFiles = 40
    /// What the files that differ show about the difference.
    func fileFacts(_ changes: [FileChange], of installation: Installation) async -> SkillFacts {
        let asked = SkillFacts.readable(changes).prefix(Self.summaryFiles)
        var files: [String: Data] = [:]
        // A few at a time.
        for start in stride(from: 0, to: asked.count, by: 6) {
            guard !Task.isCancelled else { break }
            await withTaskGroup(of: (String, SourceFileAnswer).self) { group in
                for change in asked[start..<min(start + 6, asked.count)] {
                    group.addTask { (change.path, await self.sourceFile(change, of: installation)) }
                }
                for await answer in group {
                    if case (let path, .file(let data)) = answer { files[path] = data }
                }
            }
        }
        let folder = URL(fileURLWithPath: installation.canonicalPath)
        return await Task.detached(priority: .userInitiated) { [files] in SkillFacts(changes: changes, answers: files, folder: folder) }.value
    }

    /// What the author wrote about the changes this copy doesn't have.
    func authorNotes(for installation: Installation, purpose: DiffPurpose) async -> AuthorNotes {
        guard case .github(let source)? = upstreamSource(for: installation) else { return .none }
        let folder = URL(fileURLWithPath: installation.canonicalPath)
        guard let local = await Task.detached(priority: .userInitiated, operation: { try? LocalSkill(name: folder.lastPathComponent, folder: folder) }).value,
              !Task.isCancelled else { return .unreadable }
        let isPrivate = followedSource(of: installation)?.catalog?.isPrivate ?? false
        guard let history = await GitHubTrees.app.history(of: .files(local), at: sourceSubpath(for: installation), in: source, isPrivate: isPrivate) else {
            return .unavailable
        }
        let commits = history.newer, name = installation.directoryName
        let notes = await Task.detached(priority: .userInitiated) {
            commits.map { AuthorNotes.Note(id: $0.sha, date: $0.date, text: CommitNote(message: $0.message, skill: name)) }
        }.value
        if let match = history.match { return notes.isEmpty ? .none : .since(match.date, notes, isWhole: history.isComplete) }
        // A copy that is none of the source's versions isn't "behind" by any of its changes.
        return purpose == .compare || notes.isEmpty ? .none : .latest(notes, versions: history.versions)
    }
}

/// The summary: what the author says, when an agent uses the skill, and what the files show.
struct UpdateSummaryView: View {
    @Environment(InventoryStore.self) private var store
    let installation: Installation
    let changes: [FileChange]
    let purpose: DiffPurpose
    /// Debug pictures only.
    var preloaded: UpdateSummary? = nil

    @State private var files: SkillFacts?
    @State private var author: AuthorNotes?
    @State private var showsAll = false
    /// Changes shown before "Show all".
    private static let shown = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            authorBlock
            if let description = (files ?? preloaded?.facts)?.description { descriptionBlock(description) }
            factsBlock
        }
        // Each on its own, so what is quick to read isn't kept waiting.
        .task(id: installation.id) {
            guard preloaded == nil, files == nil else { return }
            let found = await store.fileFacts(changes, of: installation)
            if !Task.isCancelled { files = found }
        }
        .task(id: installation.id) {
            guard preloaded == nil, author == nil else { return }
            let found = await store.authorNotes(for: installation, purpose: purpose)
            if !Task.isCancelled { author = found }
        }
    }

    // MARK: What the author says

    @ViewBuilder private var authorBlock: some View {
        switch author ?? preloaded?.author {
        case nil:
            block("What the author says") { secondary("Asking the source’s history…") }
        case AuthorNotes.none?:
            EmptyView()
        case .unavailable?:
            block("What the author says") { secondary("GitHub didn’t answer about the source’s history. You can read it with Open history.") }
        case .since(let date, let notes, let isWhole)?:
            block("What the author says") {
                secondary((notes.count == 1 ? "1 change" : "\(notes.count) changes") + " since the version you have, from \(Self.day(date))."
                    + (isWhole ? "" : " There may be more in the history."))
                list(notes)
            }
        case .unreadable?:
            block("What the author says") { secondary("Skillori couldn’t read your copy, so it can’t tell which changes are new to you.") }
        case .latest(let notes, let versions)?:
            block("What the author says") {
                secondary((versions > 1 ? "Your copy isn’t the same as any of the \(versions) versions Skillori compared it with. " : "Skillori couldn’t tell which version your copy is. ")
                    + "These are the latest changes at the source; you may already have some of them.")
                list(notes)
            }
        }
    }

    /// The changes in the author's words, set apart from Skillori's own by a line at the side.
    /// Releases and other upkeep the author said nothing more about are only named.
    @ViewBuilder private func list(_ notes: [AuthorNotes.Note]) -> some View {
        let told = notes.filter { !$0.text.isUpkeep }, upkeep = notes.filter(\.text.isUpkeep)
        ForEach(showsAll ? told : Array(told.prefix(Self.shown))) { note in
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(note.text.title.isEmpty ? "No message" : note.text.title)
                        .font(TypeRole.sans(13, .medium)).fixedSize(horizontal: false, vertical: true)
                    if let word = Self.word(note.text.kind) { StatusChip(word) }
                    if note.text.isBreaking { StatusChip("Breaking", kind: .attention) }
                    Spacer(minLength: 8)
                    Text(Self.day(note.date)).font(TypeRole.mono(11)).foregroundStyle(Palette.ink3)
                }
                ForEach(Array(note.text.parts.enumerated()), id: \.offset) { _, part in
                    switch part {
                    case .paragraph(let text): secondary(text)
                    case .point(let text): point(text)
                    }
                }
                if note.text.isCut { Text("Cut here. The rest is in the history.").font(TypeRole.mono(11)).foregroundStyle(Palette.ink3) }
            }
            .padding(.leading, 12)
            .overlay(alignment: .leading) { Palette.line.frame(width: 2) }
            .padding(.top, 4)
        }
        if told.count > Self.shown, !showsAll {
            Button("Show all \(told.count) changes") { showsAll = true }.buttonStyle(PillButtonStyle())
        }
        if !upkeep.isEmpty {
            secondary((told.isEmpty ? "Only marked as upkeep: " : "Marked as upkeep: ")
                + upkeep.prefix(4).map { ShownText.quoted($0.text.title, limit: 200) }.joined(separator: ", ") + (upkeep.count > 4 ? " and \(upkeep.count - 4) more" : "") + ".")
        }
    }

    // MARK: When an agent uses it

    private func descriptionBlock(_ change: SkillFacts.Change<String>) -> some View {
        block("When your agent uses it") {
            described(purpose == .compare ? "Your copy" : "Before", change.before, dimmed: true)
            described(purpose == .compare ? "The source" : "After", change.after, dimmed: false)
        }
    }

    private func described(_ when: String, _ text: String, dimmed: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(when).font(TypeRole.mono(11)).foregroundStyle(Palette.ink3).frame(width: 74, alignment: .leading)
            Text(text.isEmpty ? "No description." : text)
                .font(TypeRole.sans(12)).lineSpacing(2)
                .foregroundStyle(dimmed ? Palette.ink2 : Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: What the files show

    private var factsBlock: some View {
        block("What the files show") {
            if let files = files ?? preloaded?.facts {
                ForEach(Array(files.sentences(for: changes, isUpdate: purpose == .update).enumerated()), id: \.offset) { _, text in point(text) }
            } else {
                secondary("Reading the files…")
            }
        }
    }

    // MARK: Pieces

    private func block(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LabelText(title).foregroundStyle(Palette.ink2)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Radius.row, style: .circular))
    }

    private func secondary(_ text: String) -> some View {
        Text(text).font(TypeRole.sans(12)).lineSpacing(2).foregroundStyle(Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func point(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("·").font(TypeRole.sans(12, .medium)).foregroundStyle(Palette.ink3).accessibilityHidden(true)
            secondary(text)
        }
    }

    private static func word(_ kind: CommitNote.Kind?) -> String? {
        switch kind {
        case .new: "New"
        case .fix: "Fix"
        case .docs: "Docs"
        case .upkeep, nil: nil
        }
    }

    private static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).year()) }
}
