import Foundation

/// A skill its author hands out through an installer published as an npm package, run with the
/// reader's own key: `npx @interfacecraft/install@latest --token=…`. The installer fetches the
/// files from the author's site with that key, so nobody without it can read them. Skillori
/// keeps only the package's name. Everything after it on the pasted line, the key included, is
/// dropped as it is read and never kept or sent anywhere.
public struct PackageInstaller: Hashable, Sendable {
    /// The package, without a version: `@interfacecraft/install`.
    public let package: String
    /// The author's site, as the package names it, when it names one.
    public let site: URL?

    public init(package: String, site: URL? = nil) {
        self.package = package
        self.site = site
    }

    /// Reads a pasted install command (`npx`, `bunx`, `pnpm dlx` or `yarn dlx`, then the package
    /// and whatever follows), or a bare scoped package name. Nil for anything else, and for the
    /// `skills` CLI, whose sources are repositories and read as such.
    public init?(_ text: String) {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return nil }
        let spec: String
        if first.hasPrefix("@"), words.count == 1 {
            spec = first
        } else {
            var rest = words[...]
            switch rest.popFirst() {
            case "npx", "bunx": break
            case "pnpm", "yarn":
                guard rest.popFirst() == "dlx" else { return nil }
            default: return nil
            }
            // Flags before the package, such as `-y`. A flag that takes a value is not expected here.
            while let next = rest.first, next.hasPrefix("-") { rest.removeFirst() }
            guard let word = rest.first else { return nil }
            spec = word
        }
        guard let name = Self.packageName(from: spec), !Self.notInstallers.contains(name) else { return nil }
        self.init(package: name)
    }

    /// What follows the package on a pasted command, such as `--token=…`: the reader's own key
    /// and whatever else the installer needs. Nil when nothing follows, or the text is no such
    /// command. Stops at anything that would start another command. Kept only in the Keychain,
    /// and only when the reader asks for it.
    public static func arguments(in text: String) -> [String]? {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard PackageInstaller(text) != nil, var index = words.firstIndex(where: { $0 == "npx" || $0 == "bunx" || $0 == "dlx" }) else {
            return nil
        }
        index += 1
        while index < words.count, words[index].hasPrefix("-") { index += 1 }
        index += 1
        var arguments: [String] = []
        for word in words.dropFirst(index) {
            if ["&&", "||", ";", "|", "&"].contains(word) || word.hasPrefix(";") { break }
            arguments.append(word)
        }
        return arguments.isEmpty ? nil : arguments
    }

    /// The arguments with their values left out, for showing which ones are kept:
    /// `--token=abc` → `--token=…`, a value on its own → `…`.
    public static func masked(_ arguments: [String]) -> String {
        arguments.map { argument in
            if argument.hasPrefix("-") {
                if let equals = argument.firstIndex(of: "=") { return String(argument[...equals]) + "…" }
                return argument
            }
            return "…"
        }.joined(separator: " ")
    }

    /// Packages that install from repositories, which Skillori reads as repositories instead.
    static let notInstallers: Set<String> = ["skills", "add-skill"]

    /// `@scope/name@1.2.3` → `@scope/name`, after checking it is a valid npm name.
    static func packageName(from spec: String) -> String? {
        var text = spec.lowercased()
        if text.hasPrefix("@") {
            let body = text.dropFirst()
            if let at = body.firstIndex(of: "@") { text = "@" + body[..<at] }
            let parts = text.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy(isPart) else { return nil }
        } else {
            if let at = text.firstIndex(of: "@") { text = String(text[..<at]) }
            guard isPart(Substring(text)) else { return nil }
        }
        return text.count <= 214 ? text : nil
    }

    private static func isPart(_ part: Substring) -> Bool {
        guard let first = part.first, first != ".", first != "_" else { return false }
        return part.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || "-._~".contains($0)) }
    }

    /// Whether a package is published under a site's name: `@ls.graphics/connect` by ls.graphics,
    /// `@interfacecraft/install` by interfacecraft.dev. Only the scope counts, since anyone can
    /// publish a package whose name merely contains a site's.
    public static func isPublished(_ package: String, by site: String) -> Bool {
        guard package.hasPrefix("@"), let slash = package.firstIndex(of: "/") else { return false }
        let scope = String(package[package.index(after: package.startIndex)..<slash]).lowercased()
        let site = NpmRegistry.siteHost(site)
        if scope == site { return true }
        let name = site.split(separator: ".").dropLast().joined()
        return name.count >= 3 && scope.filter { $0 != "-" && $0 != "." } == name.filter { $0 != "-" }
    }

    /// The author's site without its scheme when the package names one, else the package.
    public var name: String {
        guard let host = site?.host else { return package }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The package's page on npm.
    public var packageURL: URL {
        URL(string: "https://www.npmjs.com/package/\(package)")!
    }

    /// The command without its key, for saying which installer it is. It needs the reader's own
    /// key to run, which only the author's site gives them.
    public var command: String { "npx \(package)@latest" }
}

/// What npm says about an installer's package: that it exists, and the site it names.
public struct PackageInfo: Sendable, Equatable {
    public let package: String
    public let version: String?
    public let summary: String?
    public let site: URL?

    public init(package: String, version: String?, summary: String?, site: URL?) {
        self.package = package
        self.version = version
        self.summary = summary
        self.site = site
    }

    public var installer: PackageInstaller { PackageInstaller(package: package, site: site) }
}

/// Asks the public npm registry about a package. Only the package's name is sent.
public struct NpmRegistry: Sendable {
    public typealias Transport = GitHubTrees.Transport
    private let transport: Transport

    public init(transport: @escaping Transport = InstallerScripts.network) {
        self.transport = transport
    }

    public static func request(for package: String) -> URLRequest {
        // A scoped name keeps its `@` and has its `/` encoded, as the registry wants it.
        let path = package.replacingOccurrences(of: "/", with: "%2F")
        var request = URLRequest(url: URL(string: "https://registry.npmjs.org/\(path)/latest")!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Skillori", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    public func info(for package: String) async -> Result<PackageInfo, UpstreamState.Reason> {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport(Self.request(for: package))
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch let error as URLError where error.code == .cancelled {
            return .failure(.cancelled)
        } catch {
            return .failure(.offline)
        }
        switch response.statusCode {
        case 200: break
        case 404: return .failure(.notFound)
        case 429: return .failure(.rateLimited)
        default: return .failure(.failed)
        }
        struct Latest: Decodable {
            let name: String
            let version: String?
            let description: String?
            let homepage: String?
        }
        guard let latest = try? JSONDecoder().decode(Latest.self, from: data), latest.name == package else {
            return .failure(.failed)
        }
        // Only an https page is offered to open; anything else is left out rather than mended.
        let site = latest.homepage.flatMap(URL.init(string:)).flatMap { url -> URL? in
            guard url.scheme?.lowercased() == "https", url.host?.contains(".") == true, url.user == nil else { return nil }
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.fragment = nil
            return components?.url
        }
        return .success(PackageInfo(package: latest.name, version: latest.version, summary: latest.description, site: site))
    }
}

extension NpmRegistry {
    /// A site's host as people name it: lowercased, without `www.`.
    public static func siteHost(_ host: String) -> String {
        let host = host.lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The search for a site's packages: `interfacecraft.dev` is searched as `interfacecraft`.
    /// Nil when nothing is left to search for.
    public static func searchRequest(for host: String) -> URLRequest? {
        let words = siteHost(host).split(separator: ".").dropLast().joined(separator: " ")
        guard !words.isEmpty, var components = URLComponents(string: "https://registry.npmjs.org/-/v1/search") else { return nil }
        components.queryItems = [URLQueryItem(name: "text", value: words), URLQueryItem(name: "size", value: "20")]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Skillori", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    /// Installers published by a site a skill came from: packages whose own homepage is that site
    /// and that say they install something. Only the site's name is sent. A package that merely
    /// shares a word with the site is never offered, since its homepage is elsewhere.
    public func installers(from host: String) async -> Result<[PackageInfo], UpstreamState.Reason> {
        guard let request = Self.searchRequest(for: host) else { return .success([]) }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport(request)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch let error as URLError where error.code == .cancelled {
            return .failure(.cancelled)
        } catch {
            return .failure(.offline)
        }
        switch response.statusCode {
        case 200: break
        case 429: return .failure(.rateLimited)
        default: return .failure(.failed)
        }
        return .success(Self.readInstallers(data, site: Self.siteHost(host)))
    }

    static func readInstallers(_ data: Data, site: String) -> [PackageInfo] {
        struct Answer: Decodable {
            struct Object: Decodable {
                struct Package: Decodable {
                    struct Links: Decodable { let homepage: String? }
                    let name: String
                    let version: String?
                    let description: String?
                    let links: Links?
                }
                let package: Package
            }
            let objects: [Object]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        let found = answer.objects.map(\.package).compactMap { package -> PackageInfo? in
            guard PackageInstaller.packageName(from: package.name) == package.name,
                  !PackageInstaller.notInstallers.contains(package.name),
                  let homepage = package.links?.homepage.flatMap(URL.init(string:)),
                  homepage.scheme?.lowercased() == "https", homepage.user == nil,
                  let host = homepage.host, siteHost(host) == site else { return nil }
            let words = (package.name + " " + (package.description ?? "")).lowercased()
            guard words.contains("install"), words.contains("skill") || package.name.contains("install") else { return nil }
            var components = URLComponents(url: homepage, resolvingAgainstBaseURL: false)
            components?.fragment = nil
            return PackageInfo(package: package.name, version: package.version, summary: package.description, site: components?.url)
        }
        // A package named for installing first, and never more than a few.
        return Array(found.sorted { ($0.package.contains("install") ? 0 : 1, $0.package) < ($1.package.contains("install") ? 0 : 1, $1.package) }
            .prefix(3))
    }
}

/// An installer that needs no key, and how Skillori runs it: quietly, writing the skill and
/// nothing that matters besides. Each one is known by name, since only its own options say how
/// to keep it from setting up anything else.
public struct InstallerRecipe: Sendable, Equatable {
    /// The npm package, without a version.
    public let package: String
    /// The name on the stamp it puts in the files it writes, when it stamps them.
    public let stamp: String?
    /// The folder name it always writes the skill under. An update is only for copies by that name.
    public let skill: String
    /// For a check, run with a folder of its own as home: it writes the skill there. A `~` is
    /// the installer's own to expand, so it points into that folder.
    public let checkArguments: [String]
    /// The skill folder each place it can write is known by, under the reader's home, and the
    /// option that names that place.
    let places: [(folder: String, option: String)]
    /// Options that put the skill in the places, given as one list.
    let placeOption: String
    /// The option for a folder of the reader's own; the installer writes `<folder>/<skill>`.
    let folderOption: String?
    /// What every update passes; `{scratch}` is a file of Skillori's own for what the installer
    /// would otherwise set up in an app.
    let updateArguments: [String]

    public static func == (lhs: InstallerRecipe, rhs: InstallerRecipe) -> Bool { lhs.package == rhs.package }

    /// ls.graphics' setup: it adds its MCP server to the apps it finds and stamps the skill it
    /// writes. Given an app config of Skillori's own and no helper, it writes only the skill.
    public static let lsGraphics = InstallerRecipe(
        package: "@ls.graphics/connect",
        stamp: "ls-graphics-connect",
        skill: "ls-graphics",
        checkArguments: ["--yes", "--no-helper", "--no-telemetry", "--client", "other", "--config", "~/skillori-mcp.json",
                         "--shape", "mcpServers:url", "--skill", "universal"],
        places: [(".claude/skills", "claude"), (".agents/skills", "universal"), (".hermes/skills", "hermes")],
        placeOption: "--skill",
        folderOption: "--skill-dir",
        updateArguments: ["--yes", "--no-helper", "--no-telemetry", "--client", "other", "--config", "{scratch}",
                          "--shape", "mcpServers:url"])

    public static let known: [InstallerRecipe] = [lsGraphics]

    public static func recipe(for package: String) -> InstallerRecipe? {
        known.first { $0.package == package.lowercased() }
    }

    /// The installer that stamps its files with this name.
    public static func recipe(forStamp tool: String) -> InstallerRecipe? {
        known.first { $0.stamp == tool }
    }

    /// What an update passes to put the skill in these folders and no others. Nil when a folder
    /// is one the installer can't be told to write: it would leave that copy behind.
    public func updateArguments(for folders: [String], skill: String, home: String, scratch: String) -> [String]? {
        // It writes under its own name whatever the copy is called: another name would get a new copy.
        guard skill == self.skill else { return nil }
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        var named: [String] = []
        var own: [String] = []
        for folder in folders {
            let parent = (folder as NSString).deletingLastPathComponent
            guard (folder as NSString).lastPathComponent == skill else { return nil }
            if let place = places.first(where: { home + "/" + $0.folder == parent }) {
                if !named.contains(place.option) { named.append(place.option) }
            } else if folderOption != nil, !own.contains(parent) {
                own.append(parent)
            } else if !own.contains(parent) {
                return nil
            }
        }
        // With no place named the installer picks its own, and "none" would turn the folder off
        // too: a folder of the reader's own goes only beside a named place.
        guard !named.isEmpty, own.count <= 1 else { return nil }
        var arguments = updateArguments.map { $0 == "{scratch}" ? scratch : $0 }
        arguments += [placeOption, named.joined(separator: ",")]
        if let folder = own.first, let option = folderOption { arguments += [option, folder] }
        return arguments
    }
}
