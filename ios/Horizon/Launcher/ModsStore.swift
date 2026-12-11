import CryptoKit
import Foundation

/// A file the launcher put into the game folder.
struct InstalledMod: Codable, Identifiable, Equatable {
    var key: String
    var name: String
    var kind: ModKind
    var file: String
    var id: String { key }
}

/// Horizon's mod registry (the launcher's and the in-game browser's `index.json`), Modrinth's
/// resource packs and shaders, and what is installed.
@MainActor
final class ModsStore: ObservableObject {
    static let registryURL = RegistryIndex.indexURL()
    static let modrinth = "https://api.modrinth.com/v2"
    /// The Minecraft version of this game (horizon_core::version).
    static let game = "26.3"

    @Published var registry: [ModItem] = []
    @Published var registryError: String?
    /// Why a saved or built-in copy is shown instead of the live index.
    @Published var registryNotice: String?
    @Published var registrySource: RegistrySource?
    /// Projects of kinds this build can't install, by kind.
    @Published var registrySkipped: [String: Int] = [:]
    @Published var loadingRegistry = false
    @Published var modrinthHits: [ModItem] = []
    @Published var modrinthError: String?
    @Published var searching = false
    @Published var installed: [InstalledMod] = []
    @Published var busy: Set<String> = []
    @Published var message: String?

    private var searchTask: Task<Void, Never>?
    private let profile: RuntimeProfile

    /// The Rust (native) mods compiled into this build's game: always on, nothing to install.
    @Published var builtIn: [Built.Native] = []

    /// The game's switches: `mod.<id>:true|false` lines of horizon-mods.txt, beside options.txt.
    @Published private(set) var switches: [String: Bool] = [:]

    init(profile: RuntimeProfile) {
        self.profile = profile
        loadSwitches()
        installBundled()
        loadInstalled()
    }

    // MARK: On and off

    /// horizon-mods.txt, as the game's Options > Mods keeps it (mod_list.rs): a content mod is off until its line
    /// says `true`; a native (Rust) mod is built in, so on until its line says `false`, and does nothing then.
    private var switchesFile: URL { profile.modSwitchesFile }

    func loadSwitches() {
        let text = (try? String(contentsOf: switchesFile, encoding: .utf8)) ?? ""
        var found: [String: Bool] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard line.hasPrefix("mod."), let colon = line.lastIndex(of: ":") else { continue }
            let id = String(line[line.index(line.startIndex, offsetBy: 4)..<colon])
            found[id] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) == "true"
        }
        switches = found
    }

    func nativeOn(_ id: String) -> Bool { switches[id] != false }
    func contentOn(_ id: String) -> Bool { switches[id] == true }

    /// Sets mod `id` on or off, keeping every other line of the file (other mods, their keys).
    func setSwitch(_ id: String, on: Bool) {
        let text = (try? String(contentsOf: switchesFile, encoding: .utf8)) ?? ""
        var lines = text.split(whereSeparator: \.isNewline).map(String.init)
            .filter { !$0.hasPrefix("mod.\(id):") }
        lines.append("mod.\(id):\(on)")
        try? FileManager.default.createDirectory(at: profile.gameDir, withIntermediateDirectories: true)
        try? (lines.joined(separator: "\n") + "\n").write(to: switchesFile, atomically: true, encoding: .utf8)
        switches[id] = on
    }

    /// Every built-in (Rust) mod on or off at once.
    func setNative(on: Bool) {
        for mod in builtIn { setSwitch(mod.id, on: on) }
    }

    /// The registry id of an installed content mod (`horizon:<id>`), the one its switch uses.
    func contentID(_ mod: InstalledMod) -> String? {
        guard mod.kind == .mod, mod.key.hasPrefix("horizon:") else { return nil }
        return String(mod.key.dropFirst("horizon:".count))
    }

    // MARK: Built in

    /// What the build put in (ios/registry_mods.py, Horizon.app/Registry/registry.json).
    struct Built: Decodable {
        struct Native: Decodable, Identifiable { let id: String; let version: String }
        struct Content: Decodable { let id: String; let name: String; let kind: String; let version: String; let file: String }
        let native: [Native]
        let content: [Content]
    }

    /// The registry's files the build carries go into the game folder once each: a file removed afterwards stays
    /// removed.
    private func installBundled() {
        guard let root = Bundle.main.url(forResource: "Registry", withExtension: nil),
              let data = try? Data(contentsOf: root.appendingPathComponent("registry.json")),
              let built = try? JSONDecoder().decode(Built.self, from: data) else { return }
        builtIn = built.native
        let defaults = UserDefaults.standard
        let copiedKey = "bundled-registry-files.\(profile.kind.rawValue)"
        var copied = Set(defaults.stringArray(forKey: copiedKey) ?? [])
        var list = readManifest()
        for c in built.content {
            guard let kind = ModKind(rawValue: c.kind) else { continue }
            let key = "\(kind.rawValue)/\(c.file)"
            if copied.contains(key) { continue }
            let from = root.appendingPathComponent("game/\(kind.folder)/\(c.file)")
            let dir = profile.gameDir.appendingPathComponent(kind.folder, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let to = dir.appendingPathComponent(c.file)
            if !FileManager.default.fileExists(atPath: to.path) {
                guard (try? FileManager.default.copyItem(at: from, to: to)) != nil else { continue }
            }
            copied.insert(key)
            // The built-in content mods start on: they came with the game.
            if kind == .mod && switches[c.id] == nil { setSwitch(c.id, on: true) }
            list.removeAll { $0.kind == kind && $0.file == c.file }
            list.append(InstalledMod(key: "horizon:\(c.id)", name: c.name, kind: kind, file: c.file))
        }
        defaults.set(Array(copied), forKey: copiedKey)
        writeManifest(list)
    }

    private func readManifest() -> [InstalledMod] {
        let data = try? Data(contentsOf: profile.modsManifest)
        return data.flatMap { try? JSONDecoder().decode([InstalledMod].self, from: $0) } ?? []
    }

    private func writeManifest(_ list: [InstalledMod]) {
        try? FileManager.default.createDirectory(at: profile.modsManifest.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: profile.modsManifest, options: .atomic) }
    }

    // MARK: Installed

    func loadInstalled() {
        var list = readManifest()
        // A file removed in the Files app is gone from the list too.
        list.removeAll { !FileManager.default.fileExists(atPath: path(of: $0).path) }
        // Files put into the folders by hand are listed as well.
        for kind in ModKind.allCases {
            let dir = profile.gameDir.appendingPathComponent(kind.folder)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in names where !name.hasPrefix(".") && !name.hasSuffix(".txt") {
                if !list.contains(where: { $0.kind == kind && $0.file == name }) {
                    list.append(InstalledMod(key: "file:\(kind.rawValue):\(name)", name: name, kind: kind, file: name))
                }
            }
        }
        installed = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func saveInstalled() { writeManifest(installed) }

    private func path(of mod: InstalledMod) -> URL {
        profile.gameDir.appendingPathComponent(mod.kind.folder).appendingPathComponent(mod.file)
    }

    func isInstalled(_ item: ModItem) -> Bool { installed.contains { $0.key == item.id } }

    func count(_ kind: ModKind) -> Int { installed.filter { $0.kind == kind }.count }

    func remove(_ mod: InstalledMod) {
        try? FileManager.default.removeItem(at: path(of: mod))
        installed.removeAll { $0.key == mod.key }
        saveInstalled()
    }

    // MARK: Horizon's registry

    func loadRegistry() async {
        if loadingRegistry { return }
        loadingRegistry = true
        registryError = nil
        registryNotice = nil
        defer { loadingRegistry = false }
        do {
            var request = URLRequest(url: Self.registryURL)
            request.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                registryError = "The Horizon registry is offline right now. Use Modrinth for now."
                return
            }
            let parsed = try RegistryIndex.parse(data, game: Self.game)
            registry = parsed.items
            registrySkipped = parsed.skipped
        } catch {
            registryError = "The Horizon registry is unavailable right now. Use Modrinth for now."
        }
    }

    /// The index's HTTP answer; `RegistryLoader` refuses a non-2xx status and a web page.
    nonisolated private static func fetchIndex(_ url: URL) async throws -> (status: Int, contentType: String?, data: Data) {
        var request = URLRequest(url: url)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        request.cachePolicy = .reloadRevalidatingCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RegistryError.unreachable("no HTTP answer")
        }
        return (http.statusCode, http.value(forHTTPHeaderField: "Content-Type"), data)
    }

    /// The index a licensed build carries (registry_mods.py), for when the network isn't there.
    private static var bundledIndex: Data? {
        guard let url = Bundle.main.url(forResource: "index", withExtension: "json",
                                        subdirectory: "Registry") else { return nil }
        return try? Data(contentsOf: url)
    }

    // MARK: Modrinth

    func search(_ query: String, kind: ModKind) {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            // Typing: wait for a pause before asking.
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.runSearch(query, kind: kind)
        }
    }

    private func runSearch(_ query: String, kind: ModKind) async {
        searching = true
        modrinthError = nil
        defer { searching = false }
        // The same rules the install uses: a resource pack must say it is for this game, and a
        // shader must have an Iris or OptiFine version (the `shaders/` format Horizon reads).
        let facets = ModrinthRules.facets(kind: kind, game: Self.game)
        var parts = URLComponents(string: "\(Self.modrinth)/search")!
        parts.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "limit", value: "30"),
            URLQueryItem(name: "index", value: query.isEmpty ? "downloads" : "relevance"),
            URLQueryItem(name: "facets", value: facets),
        ]
        do {
            var request = URLRequest(url: parts.url!)
            request.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
            let object = try await Self.json(request)
            guard let root = object as? [String: Any] else { throw NetError.notJSON }
            if Task.isCancelled { return }
            let hits = (root["hits"] as? [[String: Any]]) ?? []
            modrinthHits = hits.compactMap { h in
                guard let id = h["project_id"] as? String else { return nil }
                return ModItem(
                    source: .modrinth, projectID: id, kind: kind,
                    name: h["title"] as? String ?? id,
                    summary: h["description"] as? String ?? "",
                    author: h["author"] as? String ?? "",
                    downloads: (h["downloads"] as? Int) ?? 0,
                    icon: (h["icon_url"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) },
                    file: nil)
            }
        } catch {
            if !Task.isCancelled { modrinthError = "Modrinth is unavailable: \(error.localizedDescription)" }
        }
    }

    /// The newest version's primary file; for shaders the one made for Iris or OptiFine (the
    /// `shaders/` format Horizon reads).
    private func modrinthFile(_ item: ModItem) async throws -> RegistryFile {
        let url = URL(string: "\(Self.modrinth)/project/\(item.projectID)/version")!
        var request = URLRequest(url: url)
        request.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
        let object = try await Self.json(request)
        guard let versions = object as? [[String: Any]] else { throw NetError.notJSON }
        let usable = versions.filter { ModrinthRules.usable($0, kind: item.kind, game: Self.game) }
        for v in usable {
            let files = (v["files"] as? [[String: Any]]) ?? []
            let file = files.first { ($0["primary"] as? Bool) == true } ?? files.first
            if let file, let name = file["filename"] as? String, let urlText = file["url"] as? String,
               let url = URL(string: urlText) {
                let hashes = file["hashes"] as? [String: Any]
                return RegistryFile(name: name, url: url, size: (file["size"] as? Int) ?? 0,
                                    sha256: "", sha1: hashes?["sha1"] as? String)
            }
        }
        throw ModError.noFile
    }

    // MARK: Install

    enum NetError: LocalizedError {
        case status(Int), notJSON
        var errorDescription: String? {
            switch self {
            case .status(let code): return "the server answered HTTP \(code)"
            case .notJSON: return "the server answered with a web page instead of data"
            }
        }
    }

    /// A JSON answer: a non-2xx status or a web page is an error, not an empty list.
    private static func json(_ request: URLRequest) async throws -> Any {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw NetError.notJSON }
        guard (200...299).contains(http.statusCode) else { throw NetError.status(http.statusCode) }
        if let type = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           type.contains("html") || type.contains("xml") {
            throw NetError.notJSON
        }
        do { return try JSONSerialization.jsonObject(with: data) } catch { throw NetError.notJSON }
    }

    enum ModError: LocalizedError {
        case noFile, size, hash
        var errorDescription: String? {
            switch self {
            case .noFile: return "The project has no file for this game."
            case .size: return "The file did not download completely."
            case .hash: return "The file did not match its checksum."
            }
        }
    }

    func install(_ item: ModItem) {
        guard !busy.contains(item.id) else { return }
        busy.insert(item.id)
        message = nil
        Task {
            defer { busy.remove(item.id) }
            do {
                let file: RegistryFile
                if let f = item.file { file = f } else { file = try await modrinthFile(item) }
                var request = URLRequest(url: file.url)
                request.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
                let (temp, response) = try await URLSession.shared.download(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw NetError.status(http.statusCode)
                }
                let data = try Data(contentsOf: temp)
                if file.size > 0 && data.count != file.size { throw ModError.size }
                if !file.sha256.isEmpty {
                    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    if digest != file.sha256 { throw ModError.hash }
                } else if let sha1 = file.sha1 {
                    let digest = Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    if digest != sha1.lowercased() { throw ModError.hash }
                }
                let dir = profile.gameDir.appendingPathComponent(item.kind.folder, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let safeName = file.name.replacingOccurrences(of: "/", with: "_")
                let target = dir.appendingPathComponent(safeName)
                try? FileManager.default.removeItem(at: target)
                try data.write(to: target, options: .atomic)
                installed.removeAll { $0.key == item.id || ($0.kind == item.kind && $0.file == safeName) }
                installed.append(InstalledMod(key: item.id, name: item.name, kind: item.kind, file: safeName))
                installed.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                saveInstalled()
                message = "Installed: \(item.name). Turn it on in game: Options → \(item.kind == .mod ? "Mods" : item.kind == .shader ? "Shaders" : "Resource Packs")."
            } catch {
                message = "\(item.name): \(error.localizedDescription)"
            }
        }
    }

    nonisolated static let agent = "neosay-dev/izon-ios (iOS launcher)"
}
