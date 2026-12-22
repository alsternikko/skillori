import Foundation

/// Removing a skill from this Mac safely. `npx skills remove <name> -g` (1.7.6) deletes
/// `<folder>/<name>` for good in every global skills folder it knows, about 65 of them, whatever
/// is there: a link, this skill, or another skill that happens to have the name. So before it
/// runs, Skillori looks in each of those folders, refuses when something there is not this
/// skill, and moves the skill and its links to the Trash itself. The installer then only finds
/// its own record to clear, which it does with the folders already gone.
public enum Removal {
    /// What is at a path, without following a link at the end of it.
    public enum Item: Equatable, Sendable {
        /// A link, with where it leads once every link is followed; nil when that is gone.
        case link(leadsTo: String?)
        case folder(resolved: String)
        /// A file, or anything else that is not a skill folder.
        case other
    }

    public struct Plan: Equatable, Sendable {
        /// The skill's own folder, to go to the Trash first.
        public var folder: String?
        /// Links to it, or to nothing, in any folder: they go to the Trash after it.
        public var links: [String] = []
        /// What has the name but is not this skill. The installer would delete it too.
        public var foreign: [String] = []
    }

    /// The global skills folders of `npx skills` 1.7.6, from its agent table. A folder that an
    /// environment variable moves is taken from `environment`, as the installer would.
    /// The environment variables that move one of those folders.
    public static let variables = ["AUTOHAND_HOME", "CLAUDE_CONFIG_DIR", "GROK_HOME", "HERMES_HOME", "REASONIX_HOME",
                                   "VIBE_HOME", "XDG_CONFIG_HOME"]

    /// The folders under every one of `environments`, and where they are with none of the variables
    /// set. The installer runs in a shell that may see other values than this app does: what it
    /// could delete is looked at wherever it could be.
    public static func installerFolders(home: String, environments: [[String: String]]) -> [String] {
        var seen = Set<String>()
        return ([[:]] + environments).flatMap { installerFolders(home: home, environment: $0) }.filter { seen.insert($0).inserted }
    }

    public static func installerFolders(home: String, environment: [String: String] = [:]) -> [String] {
        func moved(_ key: String, _ fallback: String) -> String {
            let value = environment[key]?.trimmingCharacters(in: .whitespaces) ?? ""
            return value.isEmpty ? home + "/" + fallback : value
        }
        let config = moved("XDG_CONFIG_HOME", ".config")
        var folders = [
            moved("AUTOHAND_HOME", ".autohand") + "/skills", moved("CLAUDE_CONFIG_DIR", ".claude") + "/skills",
            moved("GROK_HOME", ".grok") + "/skills", moved("HERMES_HOME", ".hermes") + "/skills",
            moved("REASONIX_HOME", ".reasonix") + "/skills", moved("VIBE_HOME", ".vibe") + "/skills",
            config + "/agents/skills", config + "/devin/skills", config + "/goose/skills", config + "/opencode/skills",
        ]
        folders += [
            ".adal", ".agents", ".aider-desk", ".astrbot/data", ".augment", ".bob", ".codeartsdoer", ".codebuddy",
            ".codeium/windsurf", ".codemaker", ".codestudio", ".commandcode", ".config/kimchi/harness", ".config/crush",
            ".continue", ".copilot", ".cursor", ".deepagents/agent", ".factory", ".firebender", ".forge",
            ".gemini/antigravity-cli", ".gemini/antigravity", ".gemini", ".iflow", ".inferencesh", ".jazz", ".junie",
            ".kilo", ".kiro", ".kode", ".lingma", ".mcpjam", ".minimax", ".moxby", ".mux", ".neovate", ".ona",
            ".openhands", ".pochi", ".posit/assistant", ".qoder-cn", ".qoder", ".qwen", ".roo", ".rovodev",
            ".snowflake/cortex", ".tabnine/agent", ".terramind", ".tinycloud", ".trae-cn", ".trae", ".zcode",
            ".zencoder", ".openclaw", ".clawdbot", ".moltbot",
        ].map { home + "/" + $0 + "/skills" }
        var seen = Set<String>()
        return folders.filter { seen.insert($0).inserted }
    }

    /// What removing the skill named `name`, kept in `canonical` and linked from `bindings`, takes
    /// away. `inspect` says what is at a path, or nil when nothing is; `resolve` follows every link
    /// in a path. The skill's folder must be the installer's own: `<name>` itself, not a link, in one
    /// of its folders. Anything else is left alone and the plan has no folder.
    public static func plan(name: String, canonical: String, bindings: [String], home: String,
                            environments: [[String: String]] = [], inspect: (String) -> Item?,
                            resolve: (String) -> String = { $0 }) -> Plan {
        var plan = Plan()
        let folders = installerFolders(home: home, environments: environments)
        let places = folders.map { $0 + "/" + name }
        // Where the installer keeps it, as it is on disk: a real folder, under the name it goes by.
        guard (canonical as NSString).lastPathComponent == name,
              let home = places.first(where: { inspect($0).map { if case .folder = $0 { true } else { false } } == true
                                                && resolve($0) == canonical }),
              case .folder(let own)? = inspect(home) else {
            return plan
        }
        plan.folder = home
        var seen: Set<String> = [home]
        for path in bindings + places {
            guard seen.insert(path).inserted, let item = inspect(path) else { continue }
            switch item {
            case .link(let target) where target == nil || target == own: plan.links.append(path)
            case .folder(let resolved) where resolved == own: continue
            default: plan.foreign.append(path)
            }
        }
        return plan
    }
}
