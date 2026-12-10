import Foundation

/// What the Mods page installs, and the game folder each kind goes to (`--game-dir`): content
/// mods (`.hmod`, no code: iOS can't build native mods), resource packs and shader packs.
enum ModKind: String, CaseIterable, Codable {
    case mod, resourcepack, shader

    var folder: String {
        switch self {
        case .mod: return "horizon-mods"
        case .resourcepack: return "resourcepacks"
        case .shader: return "shaderpacks"
        }
    }

    var title: String {
        switch self {
        case .mod: return "Mods"
        case .resourcepack: return "Resource packs"
        case .shader: return "Shaders"
        }
    }

    var one: String {
        switch self {
        case .mod: return "mod"
        case .resourcepack: return "resource pack"
        case .shader: return "shader"
        }
    }
}

enum ModSource: String, Codable { case horizon, modrinth }

/// One project of a list.
struct ModItem: Identifiable, Equatable {
    var source: ModSource
    var projectID: String
    var kind: ModKind
    var name: String
    var summary: String
    var author: String
    var downloads: Int
    var icon: URL?
    /// The registry's file (Modrinth's is asked for when installing).
    var file: RegistryFile?

    var id: String { "\(source.rawValue):\(projectID)" }
}

struct RegistryFile: Equatable {
    var name: String
    var url: URL
    var size: Int
    /// Lowercase hex; empty for Modrinth, which gives SHA-1.
    var sha256: String
    var sha1: String? = nil
}

/// Why the registry couldn't be read. Each case says what answered, so the page can show the
/// cause instead of Foundation's "isn't in the correct format".
enum RegistryError: LocalizedError, Equatable {
    case badStatus(Int)
    case notJSON(String?)
    case tooLarge(Int)
    case empty
    case malformed(String)
    case unsupportedSchema(Int)
    case noProjects
    case unreachable(String)

    var errorDescription: String? {
        switch self {
        case .badStatus(404):
            return "Horizon's registry is unavailable: the registry answered 404 (not found). It may have moved or been taken offline."
        case .badStatus(410):
            return "Horizon's registry is unavailable: the registry answered 410 (gone)."
        case .badStatus(403):
            return "Horizon's registry is unavailable: the registry answered 403 (access denied)."
        case .badStatus(429):
            return "Horizon's registry is unavailable: the registry answered 429 (too many requests). Try again in a minute."
        case .badStatus(let code):
            return "Horizon's registry is unavailable: the registry answered HTTP \(code)."
        case .notJSON(let contentType):
            let type = contentType.map { " (\($0))" } ?? ""
            if contentType?.lowercased().contains("html") == true {
                return "Horizon's registry answered with a web page instead of its data\(type). The address may be wrong."
            }
            return "Horizon's registry answered with data that is not JSON\(type)."
        case .tooLarge(let bytes):
            return "Horizon's registry is larger than this launcher reads (\(bytes) bytes)."
        case .empty:
            return "Horizon's registry answered with an empty file."
        case .malformed(let detail):
            return "Horizon's registry data is not valid: \(detail)."
        case .unsupportedSchema(let schema):
            return "Horizon's registry uses schema \(schema); this build reads schema \(RegistryIndex.schema). Update IZON."
        case .noProjects:
            return "Horizon's registry has no projects."
        case .unreachable(let detail):
            return "Horizon's registry can't be reached: \(detail)."
        }
    }
}

/// Horizon's registry index (`index.json`, docs/api/mod-index.md), read with the same rules the
/// Rust launcher and the in-game browser use. It is data only: no UIKit, no Combine, so the
/// tests can build it alone.
enum RegistryIndex {
    static let schema = 1
    /// Larger than any index should be (the Rust readers' `MAX_INDEX`).
    static let maxBytes = 16 << 20
    /// The registry's largest file (docs/api/mod-index.md).
    static let maxFileBytes = 64 << 20
    /// The mod API level this game serves (`horizon_mods::api_level::LEVEL`).
    static let modAPILevel = 7

    /// The registry's published index. The GitHub Pages address the Rust readers still name
    /// (`horizon-rust.github.io/horizon-mods`) answers 404 since the registry moved; the site
    /// and the CDN serve it here.
    static let defaultURL = URL(string: "https://dl.playhorizon.dev/mods/pages/index.json")!
    /// Where the CDN keeps the registry's files and icons, as playhorizon.dev links them.
    static let mirror = URL(string: "https://dl.playhorizon.dev/mods/")!

    /// `IZONRegistryURL` (Info.plist) for a licensed mirror, else the published index.
    static func indexURL(_ bundle: Bundle = .main) -> URL {
        if let text = bundle.object(forInfoDictionaryKey: "IZONRegistryURL") as? String,
           !text.isEmpty, let url = URL(string: text),
           url.scheme?.lowercased() == "https" {
            return url
        }
        return defaultURL
    }

    struct Parsed: Equatable {
        var items: [ModItem]
        /// Projects of kinds this build doesn't install, and versions it can't use, by kind.
        var skipped: [String: Int]
    }

    /// A 200 body that is JSON and small enough to read; everything else is refused here, before
    /// a parser can turn a web page into "isn't in the correct format".
    static func validate(status: Int, contentType: String?, data: Data,
                         maxBytes: Int = maxBytes) throws -> Data {
        guard (200...299).contains(status) else { throw RegistryError.badStatus(status) }
        guard data.count <= maxBytes else { throw RegistryError.tooLarge(data.count) }
        guard !data.isEmpty else { throw RegistryError.empty }
        let type = contentType?.lowercased()
        if let type, type.contains("html") || type.contains("xml") {
            throw RegistryError.notJSON(contentType)
        }
        let first = data.first { !isSpace($0) }
        guard let first, first == UInt8(ascii: "{") || first == UInt8(ascii: "[") else {
            throw RegistryError.notJSON(first == UInt8(ascii: "<") ? "text/html" : contentType)
        }
        return data
    }

    /// The projects this build can install: content mods without code for `game`, resource packs
    /// and shader packs. Versions are newest first in the index; the first usable one is picked.
    static func parse(_ data: Data, game: String = "26.3", base: URL? = nil,
                      maxFileBytes: Int = maxFileBytes) throws -> Parsed {
        struct Head: Decodable { let schema: Int }
        let head: Head
        do {
            head = try JSONDecoder().decode(Head.self, from: data)
        } catch {
            throw RegistryError.malformed(detail(error))
        }
        guard head.schema == schema else { throw RegistryError.unsupportedSchema(head.schema) }

        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: data)
        } catch {
            throw RegistryError.malformed(detail(error))
        }
        guard !document.projects.isEmpty else { throw RegistryError.noProjects }

        let revokedIDs = Set((document.revoked ?? []).filter { $0.sha256 == nil }.map(\.id))
        let revokedHashes = Set((document.revoked ?? []).compactMap { $0.sha256?.lowercased() })
        let base = base ?? defaultURL.deletingLastPathComponent()

        var items: [ModItem] = []
        var skipped: [String: Int] = [:]
        var seen = Set<String>()
        for project in document.projects {
            guard validID(project.id), seen.insert(project.id).inserted else {
                skipped["invalid", default: 0] += 1
                continue
            }
            if revokedIDs.contains(project.id) {
                skipped["revoked", default: 0] += 1
                continue
            }
            guard let name = project.name, !name.trimmingCharacters(in: .whitespaces).isEmpty,
                  let license = project.license, !license.trimmingCharacters(in: .whitespaces).isEmpty,
                  let source = project.source, isHTTPS(source) else {
                skipped["invalid", default: 0] += 1
                continue
            }
            guard let kind = kind(of: project.kind, skipped: &skipped) else { continue }
            guard let chosen = (project.versions ?? []).first(where: { version in
                usable(version, kind: kind, game: game, revoked: revokedHashes, base: base,
                       maxFileBytes: maxFileBytes)
            }), let file = chosen.file, let fileURL = absolute(file.url, base: base) else {
                skipped["\(project.kind)-no-version", default: 0] += 1
                continue
            }
            let icon = project.icon
                .flatMap { absolute($0, base: base) }
                .flatMap { isHTTPS($0.absoluteString) ? rewrite($0) : nil }
            items.append(ModItem(
                source: .horizon,
                projectID: project.id,
                kind: kind,
                name: name,
                summary: project.summary ?? "",
                author: (project.authors ?? []).joined(separator: ", "),
                downloads: project.downloads ?? 0,
                icon: icon,
                file: RegistryFile(name: file.name, url: rewrite(fileURL),
                                   size: file.size ?? 0, sha256: (file.sha256 ?? "").lowercased())))
        }
        items.sort {
            $0.downloads != $1.downloads
                ? $0.downloads > $1.downloads
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        return Parsed(items: items, skipped: skipped)
    }

    /// The registry's own files are published on its private GitHub repository; the CDN is the
    /// public copy the website links. A project's own repository release is left alone.
    static func rewrite(_ url: URL) -> URL {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return url }
        let path = url.path
        var target: (prefix: String, replacement: String)?
        if host == "github.com", path.hasPrefix("/horizon-rust/horizon-mods/releases/download/") {
            target = ("/horizon-rust/horizon-mods/releases/download/", "/mods/releases/")
        } else if host == "horizon-rust.github.io", path.hasPrefix("/horizon-mods/icons/") {
            target = ("/horizon-mods/icons/", "/mods/pages/icons/")
        }
        guard let target else { return url }
        let rest = String(path.dropFirst(target.prefix.count))
        guard !rest.isEmpty, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        parts.host = mirror.host
        parts.port = mirror.port
        parts.path = target.replacement + rest
        return parts.url ?? url
    }

    // MARK: Rules

    private static func kind(of name: String, skipped: inout [String: Int]) -> ModKind? {
        switch name {
        case "mod": return .mod
        case "resourcepack": return .resourcepack
        case "shader", "shaderpack": return .shader
        default:
            // Native mods, modpacks and data packs can't be installed on an iPhone at runtime.
            skipped[name, default: 0] += 1
            return nil
        }
    }

    private static func usable(_ version: Document.Version, kind: ModKind, game: String,
                               revoked: Set<String>, base: URL, maxFileBytes: Int) -> Bool {
        guard version.game == game, let file = version.file,
              let sha = file.sha256, isHex64(sha), !revoked.contains(sha.lowercased()),
              let url = absolute(file.url, base: base), isAllowedFileURL(url),
              plainName(file.name), extensionMatches(file.name, kind: kind),
              let size = file.size, size > 0, size <= maxFileBytes else { return false }
        if let level = version.apiLevel, level > modAPILevel { return false }
        if kind == .mod {
            // `needs_port`: a `.hmod` that may do more than add registries has code, which this
            // game doesn't run. A missing list is not content-only; an empty one is.
            guard let caps = version.capabilities,
                  caps.allSatisfy({ $0 == "registries" }) else { return false }
        }
        return true
    }

    private static func extensionMatches(_ name: String, kind: ModKind) -> Bool {
        switch kind {
        case .mod: return name.hasSuffix(".hmod")
        case .resourcepack: return name.hasSuffix(".zip")
        case .shader: return name.hasSuffix(".hshader") || name.hasSuffix(".zip")
        }
    }

    private static func absolute(_ text: String, base: URL) -> URL? {
        guard let url = URL(string: text, relativeTo: base)?.absoluteURL else { return nil }
        return url
    }

    private static func isHTTPS(_ text: String) -> Bool {
        guard let url = URL(string: text) else { return false }
        return url.scheme?.lowercased() == "https" && !text.contains(" ")
    }

    /// A file comes from the registry's CDN or from a project's own GitHub release, the two
    /// shapes docs/api/mod-index.md allows: not from wherever an index happens to point.
    private static func isAllowedFileURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return false
        }
        let path = url.path
        if host == "dl.playhorizon.dev" { return path.hasPrefix("/mods/releases/") }
        if host == "github.com" {
            let parts = path.split(separator: "/")
            return parts.count >= 5 && parts[2] == "releases" && parts[3] == "download"
        }
        return false
    }

    private static func validID(_ id: String) -> Bool {
        (1...64).contains(id.utf8.count) && id.utf8.allSatisfy {
            ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 95
        }
    }

    private static func isHex64(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy {
            ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102)
        }
    }

    /// One plain file name, as the Rust reader requires: no folder, no hidden file.
    private static func plainName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 128, !name.hasPrefix(".") else { return false }
        return name.utf8.allSatisfy {
            ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122)
                || $0 == 46 || $0 == 95 || $0 == 45 || $0 == 43
        }
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0a || byte == 0x0d
    }

    private static func detail(_ error: Error) -> String {
        guard let error = error as? DecodingError else { return error.localizedDescription }
        switch error {
        case .keyNotFound(let key, let context):
            return "missing \"\(key.stringValue)\"" + path(context.codingPath)
        case .typeMismatch(_, let context):
            return "wrong type" + path(context.codingPath)
        case .valueNotFound(_, let context):
            return "null" + path(context.codingPath)
        case .dataCorrupted(let context):
            return context.debugDescription
        @unknown default:
            return error.localizedDescription
        }
    }

    private static func path(_ keys: [CodingKey]) -> String {
        keys.isEmpty ? "" : " at " + keys.map {
            $0.intValue.map { "[\($0)]" } ?? $0.stringValue
        }.joined(separator: ".")
    }

    // MARK: The index's shape (docs/api/mod-index.md)

    private struct Document: Decodable {
        struct Project: Decodable {
            let id: String
            let kind: String
            let name: String?
            let summary: String?
            let license: String?
            let source: String?
            let authors: [String]?
            let downloads: Int?
            let icon: String?
            let versions: [Version]?
        }
        struct Version: Decodable {
            let version: String?
            let game: String?
            let capabilities: [String]?
            let apiLevel: Int?
            let file: File?
            enum CodingKeys: String, CodingKey {
                case version, game, capabilities, file
                case apiLevel = "api_level"
            }
        }
        struct File: Decodable {
            let name: String
            let url: String
            let size: Int?
            let sha256: String?
        }
        struct Revoked: Decodable {
            let id: String
            let sha256: String?
        }
        let schema: Int
        let projects: [Project]
        let revoked: [Revoked]?
    }
}

/// Modrinth's rules for this build, separate from the network so the tests can check them.
enum ModrinthRules {
    /// The search facets: the kind, plus what can install here.
    static func facets(kind: ModKind, game: String) -> String {
        switch kind {
        case .resourcepack:
            return "[[\"project_type:resourcepack\"],[\"versions:\(game)\"]]"
        case .shader:
            return "[[\"project_type:shader\"],[\"categories:iris\",\"categories:optifine\"]]"
        case .mod:
            return "[[\"project_type:mod\"]]"
        }
    }

    /// A resource pack must list `game`; a shader must have an Iris or OptiFine version (the
    /// `shaders/` format Horizon reads). A Java mod is not offered: its loader doesn't run here.
    static func usable(_ version: [String: Any], kind: ModKind, game: String) -> Bool {
        switch kind {
        case .shader:
            let loaders = (version["loaders"] as? [String]) ?? []
            return loaders.contains("iris") || loaders.contains("optifine")
        case .resourcepack:
            let games = (version["game_versions"] as? [String]) ?? []
            return games.contains(game)
        case .mod:
            return false
        }
    }
}

/// Where the projects shown came from.
enum RegistrySource: String, Equatable {
    case live, cache, bundled

    var label: String {
        switch self {
        case .live: return "Live from playhorizon.dev"
        case .cache: return "Saved copy on this device"
        case .bundled: return "Copy built into this app"
        }
    }
}

struct RegistryLoad: Equatable {
    var items: [ModItem]
    var skipped: [String: Int]
    var source: RegistrySource
    /// Why the live index wasn't used, when a saved or built-in copy was.
    var notice: String?
    /// The failure when nothing could be read.
    var error: RegistryError?
}

/// Reads the index and falls back to the last good copy, then the build's copy, as the Rust
/// launcher does with `mod-browser/horizon-index.json`. The fetcher is injected so the tests can
/// play 404s, web pages, malformed JSON and a working server without a network.
struct RegistryLoader {
    var fetch: (URL) async throws -> (status: Int, contentType: String?, data: Data)
    var cache: URL?
    var bundled: Data?

    func load(url: URL, game: String = "26.3") async -> RegistryLoad {
        do {
            let answer = try await fetch(url)
            let data = try RegistryIndex.validate(status: answer.status,
                                                  contentType: answer.contentType,
                                                  data: answer.data)
            let parsed = try RegistryIndex.parse(data, game: game, base: url.deletingLastPathComponent())
            if let cache {
                try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try? data.write(to: cache, options: .atomic)
            }
            return RegistryLoad(items: parsed.items, skipped: parsed.skipped, source: .live)
        } catch {
            let reason = (error as? RegistryError) ?? .unreachable(error.localizedDescription)
            if let cache, let data = try? Data(contentsOf: cache),
               let parsed = try? RegistryIndex.parse(data, game: game) {
                return RegistryLoad(items: parsed.items, skipped: parsed.skipped, source: .cache,
                                    notice: "\(reason.errorDescription ?? "") Showing the copy saved on this device.",
                                    error: reason)
            }
            if let bundled, let parsed = try? RegistryIndex.parse(bundled, game: game) {
                return RegistryLoad(items: parsed.items, skipped: parsed.skipped, source: .bundled,
                                    notice: "\(reason.errorDescription ?? "") Showing the copy built into this app.",
                                    error: reason)
            }
            return RegistryLoad(items: [], skipped: [:], source: .live, error: reason)
        }
    }
}
