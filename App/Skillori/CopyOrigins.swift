import Foundation
import SkilloriCore

// A copy the reader linked to GitHub that differs from the source. The check can't say why: it may
// be older, or changed on this Mac. The source's history often can, and is asked when the skill's
// page opens. Never in the background: it takes up to a dozen questions, of the 60 GitHub answers
// an hour.

/// What the source's history said about a copy, and about which files here and there.
struct OriginAnswer: Equatable {
    /// The git tree id of the copy's files when they were compared.
    let localHash: String
    /// The source's version at the time.
    let upstream: String
    let origin: CopyOrigin
}

extension InventoryStore {
    /// The source's version a linked copy differs from, when the source's history can be asked about it.
    private func differingUpstream(of installation: Installation) -> String? {
        guard checksEnabled, !usesSampleReadings, link(for: installation) != nil,
              case .differs(let upstream) = status(for: installation),
              case .github? = upstreamSource(for: installation) else { return nil }
        return upstream
    }

    /// Changes when the source's history should be looked at again: another link, or a new answer
    /// from the source. Nil when there is nothing to ask.
    func originQuestion(for installation: Installation) -> String? {
        guard let upstream = differingUpstream(of: installation), let key = sourceKey(for: installation),
              let source = upstreamSource(for: installation) else { return nil }
        let checked = reading(for: installation)?.checkedAt.timeIntervalSince1970 ?? 0
        return [key, source.name, sourceSubpath(for: installation) ?? "", upstream, "\(checked)"].joined(separator: " ")
    }

    /// What the source's history said about a copy that differs, once asked. Nil until then, and
    /// when GitHub didn't answer.
    func origin(of installation: Installation) -> CopyOrigin? {
        guard let upstream = differingUpstream(of: installation), let key = sourceKey(for: installation),
              let answer = origins[key], answer.upstream == upstream else { return nil }
        return answer.origin
    }

    /// Asks the source's history whether a copy that differs is an older version. An answer is
    /// kept while Skillori runs, for as long as the files here and at the source are the same;
    /// without one it is asked again the next time the page opens.
    func loadOrigin(of installation: Installation) async {
        guard let upstream = differingUpstream(of: installation), let key = sourceKey(for: installation),
              case .github(let source)? = upstreamSource(for: installation) else { return }
        let subpath = sourceSubpath(for: installation)
        let folder = URL(fileURLWithPath: installation.canonicalPath)
        let local = await Task.detached(priority: .utility) { try? LocalSkill(name: folder.lastPathComponent, folder: folder) }.value
        guard !Task.isCancelled else { return }
        if let known = origins[key], known.upstream == upstream, known.localHash == local?.treeID { return }
        origins[key] = nil
        guard let local else { return }
        let isPrivate = followedSource(of: installation)?.catalog?.isPrivate ?? false
        guard let origin = await GitHubTrees.app.origin(of: local, at: subpath, in: source, isPrivate: isPrivate),
              // Linked elsewhere, or answered anew, while the history was read: that is another question.
              differingUpstream(of: installation) == upstream, upstreamSource(for: installation) == .github(source),
              sourceSubpath(for: installation) == subpath else { return }
        origins[key] = OriginAnswer(localHash: local.treeID, upstream: upstream, origin: origin)
    }

    /// The advice for a linked copy that differs from GitHub: only what the history showed.
    func originAdvice(for installation: Installation) -> (title: String, text: String) {
        switch origin(of: installation) {
        case .older(let date)?:
            return ("This copy is an older version",
                    "It has the source’s files as they were on \(Self.fullDay(date)). See which lines differ, or keep this version as it is.")
        case .noVersion(let count)?:
            return ("This copy isn’t one of the source’s versions",
                    Self.noVersionSentence(count, ref: gitHubRef(of: installation)) + " See which lines differ, or keep it as it is.")
        case .unclear?, nil:
            return ("The source has other files than this copy",
                    "See which lines differ, or keep this version as it is. It may be older than the source’s, or changed on this Mac.")
        }
    }

    /// The status in a sentence, with what the source's history added to it.
    func statusSentence(for installation: Installation) -> String {
        switch origin(of: installation) {
        case .older(let date)?: "An older version: the source’s files as they were on \(Self.fullDay(date))."
        case .noVersion(let count)?: Self.noVersionSentence(count, ref: gitHubRef(of: installation))
        case .unclear?, nil: status(for: installation).sentence
        }
    }

    private func gitHubRef(of installation: Installation) -> String? {
        if case .github(let source)? = upstreamSource(for: installation) { source.ref } else { nil }
    }

    /// Being none of the versions means changed after it came, or never from here: the files can't say which.
    private static func noVersionSentence(_ count: Int, ref: String?) -> String {
        let place = ref.map { "the source’s history at \($0)" } ?? "the source’s history"
        return (count == 1 ? "There is only one version in \(place) and this isn’t it" : "It is none of the \(count) versions in \(place)")
            + ", so it was changed on this Mac or came from somewhere else."
    }

    /// A day, with its year when that isn't this one.
    private static func fullDay(_ date: Date) -> String {
        Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? Assist.day(date)
            : date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
