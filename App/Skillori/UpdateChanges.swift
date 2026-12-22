import AppKit
import SkilloriCore
import SkilloriUI
import SwiftUI

// What an update changes, line by line, before Update is pressed. The source's files are fetched
// only when this is opened, and each is kept only if it is the very file that was compared.

/// One file's diff, or why there is none.
enum DiffAnswer: Equatable {
    case diff(FileDiff)
    /// GitHub's file server gave another version of the file than the one compared.
    case changedSince
    /// A link in the source: its text is where it points, which the file server doesn't give.
    case link
    case unavailable
}

extension InventoryStore {
    /// The lines one file of an update changes: this copy against the source's file.
    func fileDiff(_ change: FileChange, of installation: Installation) async -> DiffAnswer {
        // Only plain paths inside the skill's folder.
        let parts = change.path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return .unavailable }
        var remote: Data?
        if change.kind != .removed {
            if change.upstreamMode == "120000" { return .link }
            guard case .github(let source)? = upstreamSource(for: installation), let id = change.upstreamID else { return .unavailable }
            let path = (sourceSubpath(for: installation).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" } ?? "") + change.path
            switch await GitHubTrees.app.sourceFile(at: path, id: id, in: source) {
            case .file(let data): remote = data
            case .changedSince: return .changedSince
            case .unavailable: return .unavailable
            }
        }
        let local = URL(fileURLWithPath: installation.canonicalPath).appendingPathComponent(change.path).path
        let kind = change.kind
        return await Task.detached(priority: .userInitiated) {
            var mine: Data?
            if kind != .added {
                // A link is its target's name, as git keeps it.
                if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: local) {
                    mine = Data(target.utf8)
                } else {
                    mine = FileManager.default.contents(atPath: local)
                }
                guard mine != nil else { return DiffAnswer.unavailable }
            }
            return .diff(FileDiff.make(old: mine, new: remote))
        }.value
    }
}

/// The files an update changes, each with its lines, runnable ones first.
struct UpdateChangesSheet: View {
    @Environment(InventoryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let installation: Installation
    /// Debug pictures only: what the sheet would fetch, given up front.
    var preloaded: (changes: [FileChange], answers: [String: DiffAnswer])? = nil

    @State private var changes: Result<[FileChange], UpstreamState.Reason>?

    private var sourceName: String { store.upstreamSource(for: installation)?.name ?? "the source" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                LabelText("What changes")
                Spacer(minLength: 8)
                LabelText(installation.displayName)
            }
            .foregroundStyle(Palette.ink2)
            Text("Updating \(installation.displayName)")
                .font(TypeRole.sans(20, .medium))
                .tracking(-0.4)
                .padding(.top, 14)
            Text(intro)
                .font(TypeRole.sans(12))
                .lineSpacing(2)
                .foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    switch changes {
                    case nil:
                        LabelText("Asking the source which files differ…").foregroundStyle(Palette.ink2)
                    case .failure(let reason)?:
                        Text(reason.sentence).font(TypeRole.sans(12)).foregroundStyle(Palette.ink2)
                    case .success(let list)? where list.isEmpty:
                        Text("Nothing differs any more: this copy already has the source’s files.").font(TypeRole.sans(12))
                    case .success(let list)?:
                        ForEach(list) { change in
                            FileDiffCard(installation: installation, change: change, answer: preloaded?.answers[change.path])
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.automatic)
            .padding(.top, 14)

            HStack(spacing: 6) {
                Button("▶ Update") {
                    dismiss()
                    Task { await store.update([installation]) }
                }
                .buttonStyle(PillButtonStyle(prominent: true))
                .disabled(store.isInstalling)
                Button("Close") { dismiss() }
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 8)
                if let history = store.upstreamSource(for: installation)?.historyURL(subpath: store.sourceSubpath(for: installation)) {
                    Button("Open history") { NSWorkspace.shared.open(history) }
                        .buttonStyle(PillButtonStyle())
                }
            }
            .padding(.top, 14)
        }
        .padding(20)
        .frame(width: 760, height: 640)
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
        .font(TypeRole.sans(13))
        .onAppear { if let preloaded { changes = .success(preloaded.changes) } }
        .task(id: installation.id) {
            guard preloaded == nil else { return }
            changes = await store.fileChanges(for: installation)
        }
    }

    private var intro: String {
        var text = "From your copy to the version at \(sourceName) now."
        if case .success(let list)? = changes, !list.isEmpty {
            let runs = list.filter(\.runsAfter).count
            text += list.count == 1 ? " One file changes." : " \(list.count) files change, those that can run first."
            if runs > 0 {
                text += runs == 1 ? " After the update one of them can run: an agent may run it with your rights."
                    : " After the update \(runs) of them can run: an agent may run them with your rights."
            }
        }
        return text
    }
}

/// One file: what happens to it, then its lines.
private struct FileDiffCard: View {
    @Environment(InventoryStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    let installation: Installation
    let change: FileChange

    @State var answer: DiffAnswer?
    @State private var showsAll = false
    /// Lines shown before "Show all", and the most "Show all" shows.
    private static let shown = 300
    private static let most = 3_000
    /// Characters of one line shown; a minified file is one long line.
    private static let lineLength = 1_000

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(mark).font(TypeRole.mono(12, .medium)).frame(width: 12)
                Text(change.path).font(TypeRole.mono(12, .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if case .diff(.text(_, let added, let removed))? = answer {
                    Text("+\(added) −\(removed)").font(TypeRole.mono(11)).foregroundStyle(Palette.ink2)
                }
                if change.runnable { StatusChip("Runs", kind: .attention) }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(word), \(change.path)\(change.runnable ? ", can run" : "")")
            Palette.line.frame(height: 1)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Radius.row, style: .circular))
        .clipShape(RoundedRectangle(cornerRadius: Radius.row, style: .circular))
        .task(id: change.id) {
            guard answer == nil else { return }
            if change.modeOnly { answer = .diff(.modeOnly); return }
            let found = await store.fileDiff(change, of: installation)
            // A card scrolled away stops its fetch; it asks again when it comes back.
            guard !Task.isCancelled else { return }
            answer = found
        }
    }

    @ViewBuilder private var content: some View {
        switch answer {
        case nil:
            note("Reading…")
        case .changedSince?:
            note("GitHub’s file server doesn’t have this version of the file yet. Close this and open it again in a few minutes.")
        case .link?:
            note("A link to another file. The lines aren’t shown for links.")
        case .unavailable?:
            note("Skillori could not read this file.")
        case .diff(let diff)?:
            switch diff {
            case .modeOnly:
                note(modeNote)
            case .invisible(let what):
                switch what {
                case .byteOrderMark: note("The same lines. Only an invisible mark at the start of the file differs.")
                case .finalLineEnding: note("The same lines. Only the line ending after the last line differs.")
                case .lineEndings: note("The same lines, with other line endings.")
                }
            case .text(let hunks, _, _) where hunks.isEmpty:
                note(change.kind == .removed ? "An empty file goes away." : "An empty file.")
            case .notText:
                note(change.kind == .added ? "A new file that isn’t text, such as an image." : change.kind == .removed
                     ? "A file that isn’t text, such as an image, goes away." : "A file that isn’t text, such as an image, changes.")
            case .tooLong(let lines):
                note("\(lines == 1 ? "One line" : "\(lines) lines"), too long to compare here. Open the history to read it.")
            case .text(let hunks, _, _):
                lines(hunks)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(TypeRole.sans(12)).foregroundStyle(Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
    }

    /// A gap between places, or one line.
    private enum Item { case gap(Int), line(TextDiff.Line) }

    /// The hunks as rows, up to `limit` lines.
    private static func items(_ hunks: [TextDiff.Hunk], limit: Int) -> [Item] {
        var items: [Item] = []
        var left = limit
        for hunk in hunks where left > 0 {
            if hunk.oldStart > 1 || hunk.newStart > 1 { items.append(.gap(hunk.newStart)) }
            for line in hunk.lines.prefix(left) { items.append(.line(line)) }
            left -= hunk.lines.count
        }
        return items
    }

    private func lines(_ hunks: [TextDiff.Hunk]) -> some View {
        let total = hunks.reduce(0) { $0 + $1.lines.count }
        let items = Self.items(hunks, limit: showsAll ? Self.most : Self.shown)
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                switch item {
                case .gap(let line):
                    Text("⋯ line \(line)")
                        .font(TypeRole.mono(10.5)).foregroundStyle(Palette.ink3)
                        .padding(.horizontal, 12).padding(.vertical, 3)
                case .line(let line):
                    row(line)
                }
            }
            if total > Self.shown, !showsAll {
                Button(total > Self.most ? "Show \(Self.most) of \(total) lines" : "Show all \(total) lines") { showsAll = true }
                    .buttonStyle(PillButtonStyle())
                    .padding(12)
            } else if showsAll, total > Self.most {
                note("\(total - Self.most) more lines. Open the history to read the rest.")
            }
        }
        .padding(.vertical, 4)
        .textSelection(.enabled)
    }

    private func row(_ line: TextDiff.Line) -> some View {
        let (sign, tint): (String, Color) = switch line {
        case .same: (" ", .clear)
        case .added: ("+", Palette.accentNew.opacity(scheme == .dark ? 0.2 : 0.45))
        case .removed: ("−", Palette.softBlock)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(sign).frame(width: 10).foregroundStyle(Palette.ink2)
            Text(line.text.isEmpty ? " " : line.text.count > Self.lineLength ? line.text.prefix(Self.lineLength) + " …" : line.text)
                .foregroundStyle(line.isRemoved ? Palette.ink2 : Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(TypeRole.mono(11))
        .padding(.horizontal, 12)
        .padding(.vertical, 1)
        .background { Rectangle().fill(tint) }
        .accessibilityLabel("\(line.isAdded ? "Added" : line.isRemoved ? "Removed" : "Unchanged"): \(line.text)")
    }

    /// What changing only the mode does, from the two modes.
    private var modeNote: String {
        switch (change.localMode, change.upstreamMode) {
        case (_, "100755"?): "The same lines. It becomes a file that can run."
        case ("100755"?, _): "The same lines. It no longer runs as a program."
        case (_, "120000"?): "The same text. It becomes a link."
        case ("120000"?, _): "The same text. It stops being a link."
        default: "The same lines."
        }
    }

    private var mark: String {
        switch change.kind {
        case .added: "+"
        case .changed: "~"
        case .removed: "−"
        }
    }

    private var word: String {
        switch change.kind {
        case .added: "New file"
        case .changed: "Changed"
        case .removed: "Goes away"
        }
    }
}

private extension TextDiff.Line {
    var isAdded: Bool { if case .added = self { true } else { false } }
    var isRemoved: Bool { if case .removed = self { true } else { false } }
}
