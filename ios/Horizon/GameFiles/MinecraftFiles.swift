import CryptoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Downloads the pinned Minecraft version from Mojang into the official launcher's layout, the
/// folder `horizon-prepare --minecraft-dir` reads: `versions/<version>/<version>.{json,jar}`,
/// `libraries/`, `assets/indexes/` and `assets/objects/`.
///
/// This follows the launcher's own downloader (launcher/src/mojang.rs), which cannot be linked
/// into the app: each file is checked against the size and SHA-1 Mojang lists, a file already
/// there and whole is kept, and a download stopped half way keeps what it finished.
enum MinecraftFiles {
    struct Pins: Sendable, Equatable {
        var version: String
        var clientSHA1: String
        /// The version file's SHA-1, then the earlier ones Mojang republished.
        var manifests: [String]
    }

    /// What research-lock.json pins for the game files (MinecraftFilesTests checks it against
    /// that file, so the two cannot drift apart).
    static let pinned = Pins(
        version: "26.3",
        clientSHA1: "e877b6a07acd633fb3bb475002175cec036e7b87",
        manifests: [
            "11f1aefe473eefba0af62e3286c33b692807b2eb",
            "4fe1aa1ef8da1cb95c5bad1fb98890ca56dd8ca3",
            "702fe59163c6ee6578607daa85811d9bc9c7cc40",
            "61fff1316bd50312624a858bbb5eb18fa45208ed",
            "5df1795e16eea19d75b923d66ecca9ce183353c5",
            "80608ff6753705b6a82e2cb86a5937d4d233abd4",
            "9f67e10ed013deeaad20ac3c800652765d493408",
        ])

    static let manifestBase = URL(string: "https://piston-meta.mojang.com/v1/packages")!
    static let objectsBase = URL(string: "https://resources.download.minecraft.net")!

    /// One file to download, with the size Mojang lists for it when it lists one.
    struct File: Sendable, Equatable {
        var url: URL
        var sha1: String
        var size: Int64?
        var path: URL
    }

    /// Where the download says what it is doing. The app points it at `LauncherLog`; the tests
    /// compile this file on its own and leave it unset.
    static let log = LogSink()

    final class LogSink: @unchecked Sendable {
        private let lock = NSLock()
        private var write: (@Sendable (String) -> Void)?

        func set(_ write: @escaping @Sendable (String) -> Void) {
            lock.lock()
            self.write = write
            lock.unlock()
        }

        func note(_ line: String) {
            lock.lock()
            let write = self.write
            lock.unlock()
            write?(line)
        }
    }

    private static func note(_ line: String) { log.note(line) }

    struct Progress: Sendable, Equatable {
        var filesDone = 0
        var filesTotal = 0
        var bytesDone: Int64 = 0
        var bytesTotal: Int64 = 0
        var name = ""
    }

    enum DownloadError: LocalizedError {
        case badVersionFile(String)
        case badAssetIndex
        case badAssetHash(String)
        case unsafePath(String)
        case http(URL, Int)
        case wrongSize(URL, Int64, Int64)
        case wrongHash(URL)
        case incomplete(String)
        case failed(URL, String)
        case notEnoughSpace(needed: Int64, free: Int64)

        var errorDescription: String? {
            switch self {
            case .badVersionFile(let why):
                return String(localized: "Minecraft's version file could not be read: \(why)")
            case .badAssetIndex:
                return String(localized: "Minecraft's asset index lists no files.")
            case .badAssetHash(let hash):
                return String(localized: "Bad asset hash: \(hash)")
            case .unsafePath(let path):
                return String(localized: "Unsafe path in the version file: \(path)")
            case .http(let url, let code):
                return String(localized: "Mojang's server answered \(code): \(url.lastPathComponent)")
            case .wrongSize(_, let listed, let got):
                return String(localized: "The file is \(got) bytes, Mojang lists \(listed).")
            case .wrongHash(let url):
                return String(localized: "The file does not match Mojang's SHA-1: \(url.lastPathComponent)")
            case .incomplete(let name):
                return String(localized: "The download did not finish: \(name)")
            case .failed(let url, let why):
                return String(localized: "Not downloaded: \(url.lastPathComponent) — \(why)")
            case .notEnoughSpace(let needed, let free):
                return String(localized: "Not enough space: \(MinecraftFiles.gigabytes(needed)) needed, \(MinecraftFiles.gigabytes(free)) free. Free some space and try again.")
            }
        }
    }

    // MARK: Transport

    /// Where the bytes come from: Mojang through URLSession, or a test's answers.
    protocol Transport: Sendable {
        /// Writes `url`'s body into `path`, continuing the bytes already in it when the server
        /// allows it (a `Range` request), so a download stopped half way resumes.
        func download(_ url: URL, to path: URL) async throws
    }

    struct URLSessionTransport: Transport {
        func download(_ url: URL, to path: URL) async throws {
            let existing = MinecraftFiles.sizeOf(path) ?? 0
            var request = URLRequest(url: url)
            // A body that stalls fails in a minute and is resumed from the part file, instead of
            // holding one of the four downloads for the session's seven-day default.
            request.timeoutInterval = 60
            if existing > 0 { request.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range") }
            let (temp, response) = try await URLSession.shared.download(for: request)
            guard let http = response as? HTTPURLResponse else { throw DownloadError.http(url, 0) }
            switch http.statusCode {
            case 200:
                // The whole body: the bytes already there are not the ones Mojang lists.
                try? FileManager.default.removeItem(at: path)
                try FileManager.default.moveItem(at: temp, to: path)
            case 206 where existing > 0:
                try MinecraftFiles.append(temp, to: path)
                try? FileManager.default.removeItem(at: temp)
            default:
                try? FileManager.default.removeItem(at: temp)
                throw DownloadError.http(url, http.statusCode)
            }
        }
    }

    /// Appends one file's bytes to another, a chunk at a time.
    static func append(_ source: URL, to destination: URL) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try output.seekToEnd()
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
        }
    }

    // MARK: Download

    /// Downloads the pinned version into `dir`: the version file, the client jar, this system's
    /// libraries, the logging setup, the asset index and every object it names.
    static func download(into dir: URL, pins: Pins = MinecraftFiles.pinned, os: String = "osx",
                         natives: Bool = true, transport: Transport = URLSessionTransport(),
                         jobs: Int = 4, progress: ProgressBox = ProgressBox()) async throws {
        let versions = dir.appendingPathComponent("versions", isDirectory: true)
            .appendingPathComponent(pins.version, isDirectory: true)
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)

        let manifestURL = versions.appendingPathComponent("\(pins.version).json")
        note("download: \(pins.version) into \(dir.path)")
        try await versionFile(pins: pins, at: manifestURL, transport: transport)
        let manifest = try readJSON(manifestURL)
        let planned = try plan(version: manifest, pins: pins, dir: dir, os: os, natives: natives)
        note("download: version file read, \(planned.files.count) files and the index")

        // The asset index first: it names the objects that make up the rest of the download.
        try await fetch([planned.index], transport: transport, jobs: 1, progress: nil)
        let objects = try self.objects(index: try readJSON(planned.index.path), dir: dir)
        let pending = planned.files + objects
        let needed = neededBytes(for: pending)
        let free = freeSpace(at: dir)
        note("download: index read, \(objects.count) objects, \(needed) bytes needed, "
                         + "\(free.map(String.init) ?? "?") free")
        if let problem = spaceProblem(needed: needed, free: free) {
            throw problem
        }
        try await fetch(pending, transport: transport, jobs: jobs, progress: progress)
        note("download: done")
    }

    /// The version file at `path`, from piston-meta by its SHA-1 unless a pinned copy is there.
    private static func versionFile(pins: Pins, at path: URL, transport: Transport) async throws {
        if let sha1 = sha1(of: path), pins.manifests.contains(sha1) { return }
        let url = manifestBase
            .appendingPathComponent(pins.manifests[0])
            .appendingPathComponent("\(pins.version).json")
        try await fetch([File(url: url, sha1: pins.manifests[0], size: nil, path: path)],
                        transport: transport, jobs: 1, progress: nil)
    }

    /// The files a version file lists, laid out as the official launcher does; `index` is the
    /// asset index, whose objects come next.
    static func plan(version manifest: [String: Any], pins: Pins, dir: URL,
                     os: String = "osx", natives: Bool = true) throws -> (files: [File], index: File) {
        let versions = dir.appendingPathComponent("versions", isDirectory: true)
            .appendingPathComponent(pins.version, isDirectory: true)
        guard let downloads = manifest["downloads"] as? [String: Any],
              let client = downloads["client"] as? [String: Any] else {
            throw DownloadError.badVersionFile("no client download")
        }
        let clientSHA1 = pins.clientSHA1.isEmpty ? try text(client, "sha1") : pins.clientSHA1
        var files = [File(url: try url(client), sha1: clientSHA1, size: size(client),
                          path: versions.appendingPathComponent("\(pins.version).jar"))]

        guard let libraries = manifest["libraries"] as? [[String: Any]] else {
            throw DownloadError.badVersionFile("no libraries")
        }
        for library in libraries where allowed(library, os: os) {
            var artifacts: [[String: Any]] = []
            if let artifact = (library["downloads"] as? [String: Any])?["artifact"] as? [String: Any] {
                artifacts.append(artifact)
            }
            // Before 1.19 a library's natives for this system are a classifier of its own. They
            // are only needed by the desktop game; `horizon-prepare` reads the jars alone (its
            // classpath never names a natives jar), so the iOS app leaves them out.
            if natives, let key = nativeClassifier(library, os: os),
               let native = ((library["downloads"] as? [String: Any])?["classifiers"] as? [String: Any])?[key] as? [String: Any] {
                artifacts.append(native)
            }
            for artifact in artifacts {
                let path = try relative(try text(artifact, "path"))
                files.append(File(url: try url(artifact), sha1: try text(artifact, "sha1"),
                                  size: size(artifact),
                                  path: dir.appendingPathComponent("libraries").appendingPathComponent(path)))
            }
        }

        // The logging setup the game is started with (`logging.client.argument`).
        if let client = (manifest["logging"] as? [String: Any])?["client"] as? [String: Any],
           let logging = client["file"] as? [String: Any] {
            files.append(File(url: try url(logging), sha1: try text(logging, "sha1"),
                              size: size(logging),
                              path: dir.appendingPathComponent("assets/log_configs")
                                  .appendingPathComponent(try relative(try text(logging, "id")))))
        }

        guard let index = manifest["assetIndex"] as? [String: Any] else {
            throw DownloadError.badVersionFile("no asset index")
        }
        let indexFile = File(url: try url(index), sha1: try text(index, "sha1"), size: size(index),
                             path: dir.appendingPathComponent("assets/indexes")
                                 .appendingPathComponent(try relative("\(try text(index, "id")).json")))
        return (files, indexFile)
    }

    /// The asset index's objects, once each, in the store's `<first two>/<hash>` layout.
    static func objects(index: [String: Any], dir: URL) throws -> [File] {
        guard let objects = index["objects"] as? [String: Any] else { throw DownloadError.badAssetIndex }
        var sizes: [String: Int64] = [:]
        var hashes: Set<String> = []
        for value in objects.values {
            guard let object = value as? [String: Any], let hash = object["hash"] as? String else { continue }
            hashes.insert(hash)
            if let size = size(object) { sizes[hash] = size }
        }
        return try hashes.sorted().map { hash in
            guard hash.count == 40, hash.allSatisfy(\.isHexDigit) else { throw DownloadError.badAssetHash(hash) }
            let path = "\(hash.prefix(2))/\(hash)"
            return File(url: objectsBase.appendingPathComponent(path), sha1: hash, size: sizes[hash],
                        path: dir.appendingPathComponent("assets/objects").appendingPathComponent(path))
        }
    }

    /// Whether a library's rules let this system (`osx`, `windows`, `linux`) use it: the last
    /// rule that matches decides.
    static func allowed(_ library: [String: Any], os: String) -> Bool {
        guard let rules = library["rules"] as? [[String: Any]] else { return true }
        let matches: ([String: Any]) -> Bool = { rule in
            guard let name = (rule["os"] as? [String: Any])?["name"] as? String else { return true }
            return name == os
        }
        guard let rule = rules.last(where: matches) else { return false }
        return rule["action"] as? String == "allow"
    }

    /// The classifier holding a library's natives for `os` (`natives-osx`); `${arch}` is this
    /// system's word size, as old versions name Windows' natives.
    static func nativeClassifier(_ library: [String: Any], os: String) -> String? {
        guard let key = (library["natives"] as? [String: Any])?[os] as? String else { return nil }
        return key.replacingOccurrences(of: "${arch}", with: "64")
    }

    /// A path from a version file, refused if it could leave the folder.
    static func relative(_ path: String) throws -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let safe = !path.contains("\\") && !path.hasPrefix("/")
            && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
        guard safe else { throw DownloadError.unsafePath(path) }
        return path
    }

    // MARK: Files

    /// Downloads the files not already there, `jobs` at a time; stops at the first error.
    private static func fetch(_ files: [File], transport: Transport, jobs: Int,
                              progress: ProgressBox?) async throws {
        // A version file can name one file twice (an artifact and its natives classifier);
        // downloading it twice at once would have the two writes fight.
        var seen: Set<String> = []
        let files = files.filter { seen.insert($0.path.path).inserted }
        progress?.begin(files: files.count, bytes: files.reduce(Int64(0)) { $0 + ($1.size ?? 0) })
        var doneCount = 0
        try await withThrowingTaskGroup(of: File.self) { group in
            var next = 0
            let width = min(max(jobs, 1), max(files.count, 1))
            while next < files.count, next < width {
                let file = files[next]
                next += 1
                group.addTask { try await fetchOne(file, transport: transport); return file }
            }
            while let done = try await group.next() {
                progress?.finished(done)
                doneCount += 1
                if doneCount % 250 == 0 {
                    note("download: \(doneCount)/\(files.count) files")
                }
                guard next < files.count else { continue }
                let file = files[next]
                next += 1
                group.addTask { try await fetchOne(file, transport: transport); return file }
            }
        }
    }

    /// One file: kept when it is there and whole, resumed from its `.part`, checked against the
    /// SHA-1 Mojang lists, and tried again when the network fails.
    private static func fetchOne(_ file: File, transport: Transport) async throws {
        try Task.checkCancellation()
        if autoreleasepool(invoking: { sha1(of: file.path) == file.sha1 }) { return }
        try FileManager.default.createDirectory(at: file.path.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let partial = URL(fileURLWithPath: file.path.path + ".part")
        var lastError = DownloadError.incomplete(file.path.lastPathComponent).localizedDescription
        for attempt in 1...3 {
            try Task.checkCancellation()
            do {
                try await transport.download(file.url, to: partial)
                if let listed = file.size, let got = sizeOf(partial), got != listed {
                    throw DownloadError.wrongSize(file.url, listed, got)
                }
                guard sha1(of: partial) == file.sha1 else { throw DownloadError.wrongHash(file.url) }
                try autoreleasepool {
                    try? FileManager.default.removeItem(at: file.path)
                    try FileManager.default.moveItem(at: partial, to: file.path)
                }
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error.localizedDescription
                note("download: \(file.url.lastPathComponent) attempt \(attempt): \(lastError)")
                if Task.isCancelled { throw CancellationError() }
                // A body that is not the one Mojang lists starts again from the beginning; a
                // connection that failed keeps its bytes for the next attempt.
                switch error as? DownloadError {
                case .wrongHash, .wrongSize: try? FileManager.default.removeItem(at: partial)
                default: break
                }
                if attempt < 3 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 500_000_000) }
            }
        }
        throw DownloadError.failed(file.url, lastError)
    }

    // MARK: Files and hashes

    static func sha1(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = Insecure.SHA1()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func sha1(of data: Data) -> String {
        Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sizeOf(_ url: URL) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return nil }
        return size.int64Value
    }

    /// Bytes free where `dir` lives, or nil when the system does not say (a test's folder).
    static func freeSpace(at dir: URL) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: dir.path),
              let free = attributes[.systemFreeSize] as? NSNumber else { return nil }
        return free.int64Value
    }

    /// Why `needed` more bytes would not fit in `free`, or nil when they would (or when the
    /// free space is unknown: the download then fails on the write, with its own message).
    static func spaceProblem(needed: Int64, free: Int64?) -> DownloadError? {
        guard let free, needed > free else { return nil }
        return .notEnoughSpace(needed: needed, free: free)
    }

    /// The bytes still to write for `files`: a file that is there whole needs none.
    static func neededBytes(for files: [File]) -> Int64 {
        files.reduce(0) { sum, file in
            guard let size = file.size else { return sum }
            return sum + max(0, size - (sizeOf(file.path) ?? 0))
        }
    }

    static func gigabytes(_ bytes: Int64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }

    private static func readJSON(_ url: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: url),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw DownloadError.badVersionFile(url.lastPathComponent)
        }
        return json
    }

    private static func text(_ value: [String: Any], _ key: String) throws -> String {
        guard let text = value[key] as? String, !text.isEmpty else {
            throw DownloadError.badVersionFile("no \(key) in \(value)")
        }
        return text
    }

    private static func url(_ value: [String: Any]) throws -> URL {
        guard let url = URL(string: try text(value, "url")) else {
            throw DownloadError.badVersionFile("bad url in \(value)")
        }
        return url
    }

    private static func size(_ value: [String: Any]) -> Int64? {
        (value["size"] as? NSNumber)?.int64Value
    }

    /// What the download under way has done, read by the launcher while it runs.
    final class ProgressBox: @unchecked Sendable {
        private let lock = NSLock()
        private var state = Progress()

        var current: Progress {
            lock.lock()
            defer { lock.unlock() }
            return state
        }

        func begin(files: Int, bytes: Int64) {
            lock.lock()
            defer { lock.unlock() }
            state = Progress(filesDone: 0, filesTotal: files, bytesDone: 0, bytesTotal: bytes, name: "")
        }

        func finished(_ file: File) {
            lock.lock()
            defer { lock.unlock() }
            state.filesDone += 1
            state.bytesDone += file.size ?? 0
            state.name = file.path.lastPathComponent
        }
    }
}
