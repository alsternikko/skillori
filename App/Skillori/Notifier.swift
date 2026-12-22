import AppKit
import Foundation
import UserNotifications

/// Says when something new turns up at a source, and how an update ended when no Skillori
/// window was in front. A notification only opens the app; it never runs an update.
///
/// One notification per check, however many skills and sources it covers, and never twice
/// for the same skill at the same upstream revision. Failed checks are not notified: the
/// panel and the menu bar item already show them.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    /// The reader's choice in Settings. On by default; macOS still asks before the first one.
    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if newValue { requestPermission() }
        }
    }

    /// Opens the library when a notification is clicked. Set by the app delegate.
    var openLibrary: () -> Void = {}

    private static let enabledKey = "notifiesUpdates"
    private static let toldKey = "notifiedUpdates"
    private static let updatesID = "app.skillori.updates"
    private static let runID = "app.skillori.update-run"

    /// Notifications need a bundled app; the command line tests and snapshots have none.
    private var center: UNUserNotificationCenter? {
        let env = ProcessInfo.processInfo.environment
        guard Bundle.main.bundleIdentifier != nil, env["SKILLORI_SNAPSHOT_DIR"] == nil,
              env["SKILLORI_SELFTEST"] == nil else { return nil }
        #if DEBUG
        // The first start probe only counts the asking, unless it is told to ask for real.
        if env["SKILLORI_FIRST_START_PROBE"] != nil, env["SKILLORI_FIRST_START_PROBE_NOTIFY"] != "real" { return nil }
        #endif
        return UNUserNotificationCenter.current()
    }

    #if DEBUG
    /// How many times macOS would have been asked for permission since the app opened. For the probes.
    private(set) var permissionAsks = 0
    /// What macOS answered the last time it was asked, once it has. For the probes.
    private(set) var permissionAnswer: String?
    #endif

    func start() {
        center?.delegate = self
    }

    /// Asks macOS, which puts the question to the reader once; later calls return what they chose.
    /// Called when checks begin and every time the app opens with checks on.
    func requestPermission() {
        #if DEBUG
        if isEnabled { permissionAsks += 1 }
        #endif
        guard isEnabled, let center else { return }
        #if DEBUG
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            let answer = error.map { "error: \($0.localizedDescription)" } ?? (granted ? "allowed" : "not allowed")
            Task { @MainActor in Notifier.shared.permissionAnswer = answer }
        }
        #else
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        #endif
    }

    /// One thing the reader might want to hear about: an update of a skill, with its source and the
    /// revision there, or a new skill at a source they have others from.
    struct Found: Hashable {
        let key: String
        let source: String
        let upstream: String
        /// The skill's name when it is one the source has added, and not an update.
        var newSkill: String? = nil
        /// The skill's name when the source took it away.
        var removedSkill: String? = nil
        var token: String { "\(key)@\(upstream)" }
    }

    /// Tells the reader about updates that were not there the last time they were told.
    /// Revisions told about are remembered, so a restart does not repeat them. Nothing counts as
    /// told while macOS does not show Skillori's notifications (its question unanswered, or
    /// answered no): once it does, the next check tells about everything that is waiting.
    /// `quiet` is noted as told without telling.
    func updatesFound(_ found: [Found], quiet: [Found] = [], keeping silent: [String] = []) {
        guard isEnabled, let center else {
            // The reader turned notifications off in Settings: what is there now is old news if
            // they turn them on again.
            _ = remember(found + quiet, keeping: silent)
            return
        }
        Task { @MainActor in
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else {
                UserDefaults.standard.removeObject(forKey: Self.toldKey)
                return
            }
            let hushed = Set(quiet.map(\.token))
            let new = remember(found + quiet, keeping: silent).filter { !hushed.contains($0.token) }
            guard !new.isEmpty else { return }
            try? await center.add(UNNotificationRequest(identifier: Self.updatesID, content: Self.content(for: new), trigger: nil))
        }
    }

    /// Notes these updates as told and gives the ones that were not told before.
    /// What was told about a source in `silent` is kept: nothing is known of it right now.
    private func remember(_ found: [Found], keeping silent: [String]) -> [Found] {
        var told = Set(UserDefaults.standard.stringArray(forKey: Self.toldKey) ?? [])
        // Forget revisions that are no longer an update, so a later one at the same skill is new again.
        let current = Set(found.map(\.token))
        told = told.filter { token in current.contains(token) || silent.contains { token.hasPrefix($0) } }
        let new = found.filter { !told.contains($0.token) }
        told.formUnion(new.map(\.token))
        UserDefaults.standard.set(Array(told).sorted(), forKey: Self.toldKey)
        return new
    }

    private static func content(for all: [Found]) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.threadIdentifier = Self.updatesID
        let removed = all.filter { $0.removedSkill != nil }, found = all.filter { $0.removedSkill == nil }
        let gone = Assist.names(removed.compactMap(\.removedSkill))
        if found.isEmpty {
            content.title = removed.count == 1 ? "\(removed[0].source) removed \(gone)" : "\(removed.count) skills were removed at their sources"
            content.body = (removed.count == 1 ? "" : gone + ". ") + "Your \(removed.count == 1 ? "copy still works" : "copies still work"). "
                + "Remove \(removed.count == 1 ? "it" : "them") or keep \(removed.count == 1 ? "it" : "them") in Skillori."
            return content
        }
        let alsoGone = removed.isEmpty ? "" : removed.count == 1 ? " And \(gone) was removed at its source." : " And \(removed.count) skills were removed at their sources."
        let added = found.filter { $0.newSkill != nil }, new = found.filter { $0.newSkill == nil }
        let names = Assist.names(added.compactMap(\.newSkill))
        let origins = Set(added.map(\.source))
        if new.isEmpty {
            content.title = added.count == 1 ? "A new skill: \(names)" : "\(added.count) new skills"
            content.body = (added.count == 1 ? "" : names + ". ")
                + "From \(origins.count == 1 ? origins.first! : "\(origins.count) of your sources"). See what \(added.count == 1 ? "it is" : "they are") for in Skillori."
                + alsoGone
            return content
        }
        let sources = Dictionary(grouping: new, by: \.source)
        if sources.count == 1, let (source, skills) = sources.first {
            content.title = skills.count == 1 ? "An update for 1 skill" : "Updates for \(skills.count) skills"
            content.body = "\(source) has changed. Review it in Skillori."
        } else {
            content.title = "Updates for \(new.count) skills"
            let names = sources.keys.sorted().prefix(3).joined(separator: ", ")
            content.body = "From \(sources.count) sources: \(names)\(sources.count > 3 ? " and more" : ""). Review them in Skillori."
        }
        if !added.isEmpty {
            content.body += added.count == 1 ? " Also new: \(names)." : " Also \(added.count) new skills."
        }
        content.body += alsoGone
        return content
    }

    /// How an update run ended, when the reader was not looking at Skillori.
    func runEnded(names: [String], phase: UpdateRunner.Phase, recordOnly: Bool = false, added: Bool = false) {
        guard isEnabled, let center, NSApp.keyWindow == nil else { return }
        let content = UNMutableNotificationContent()
        let what = names.count == 1 ? names[0] : "\(names.count) skills"
        switch phase {
        case .succeeded where recordOnly:
            content.title = "Record updated for \(what)"
            content.body = "The installer’s lock file names the source’s current version again. The files are as they were."
        case .succeeded where added:
            content.title = "Added \(what)"
            content.body = "The installer finished. Start a new agent session to load \(names.count == 1 ? "it" : "them")."
        case .succeeded:
            content.title = "Updated \(what)"
            content.body = "The installer finished. Agents may need a new session to load the new version."
        case .failed(let reason):
            content.title = "Could not \(added ? "add" : "update") \(what)"
            content.body = reason
        default:
            return
        }
        center.add(UNNotificationRequest(identifier: Self.runID, content: content, trigger: nil))
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { Notifier.shared.openLibrary() }
    }
}
