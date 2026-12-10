import Foundation

/// Run with MinecraftFiles.swift; the fake answers Mojang's servers, so no network is needed.
@main
struct MinecraftFilesTests {
    static func main() async {
        var failures = 0
        func check(_ condition: Bool, _ what: String) {
            if !condition {
                print("FAIL: \(what)")
                failures += 1
            }
        }

        func caught(_ body: () async throws -> Void) async -> Error? {
            do {
                try await body()
                return nil
            } catch {
                return error
            }
        }

        // MARK: The pins match research-lock.json

        if let data = FileManager.default.contents(atPath: "research-lock.json"),
           let lock = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let minecraft = lock["minecraft"] as? [String: Any] {
            check(MinecraftFiles.pinned.version == minecraft["version"] as? String,
                  "the pinned version matches research-lock.json")
            check(MinecraftFiles.pinned.clientSHA1 == minecraft["client_sha1"] as? String,
                  "the client's SHA-1 matches research-lock.json")
            var manifests = [minecraft["manifest_sha1"] as? String].compactMap { $0 }
            manifests += (minecraft["accepted_manifest_sha1"] as? [String]) ?? []
            check(MinecraftFiles.pinned.manifests == manifests,
                  "the version files' SHA-1s match research-lock.json")
        } else {
            print("SKIP: research-lock.json not found in \(FileManager.default.currentDirectoryPath)")
        }

        // MARK: What a version file lists

        let fixture = Fixture()
        do {
            let planned = try MinecraftFiles.plan(version: fixture.manifest, pins: fixture.pins, dir: fixture.dir)
            check(planned.files.count == 4, "the client, two libraries and the logging setup")
            check(planned.files[0].path.path.hasSuffix("/versions/26.3/26.3.jar"), "the client jar's place")
            check(planned.files[0].sha1 == MinecraftFiles.sha1(of: fixture.jar), "the client jar's SHA-1")
            check(planned.files.contains { $0.path.path.hasSuffix("/libraries/org/example/x.jar") },
                  "the library's place")
            check(planned.files.contains { $0.path.path.hasSuffix("/libraries/org/example/native.jar") },
                  "the natives' classifier")
            check(!planned.files.contains { $0.path.path.contains("win.jar") },
                  "a library for another system is left out")
            check(planned.files.contains { $0.path.path.hasSuffix("/assets/log_configs/client-1.12.xml") },
                  "the logging setup's place")
            check(planned.index.path.path.hasSuffix("/assets/indexes/34.json"), "the asset index's place")
        } catch {
            check(false, "plan: \(error)")
        }

        // The iOS app leaves the natives out: they are the desktop game's, and
        // `horizon-prepare` reads only the jars.
        do {
            let planned = try MinecraftFiles.plan(version: fixture.manifest, pins: fixture.pins,
                                                  dir: fixture.dir, natives: false)
            check(planned.files.count == 3, "without natives: the client, one library, the logging setup")
            check(!planned.files.contains { $0.path.path.contains("native.jar") },
                  "the natives' classifier is left out")
            check(planned.files.contains { $0.path.path.hasSuffix("/libraries/org/example/x.jar") },
                  "the library's jar is still there")
        } catch {
            check(false, "plan without natives: \(error)")
        }

        // A path that could leave the folder is refused.
        do {
            var manifest = fixture.manifest
            var libraries = manifest["libraries"] as! [[String: Any]]
            var artifact = (libraries[0]["downloads"] as! [String: Any])["artifact"] as! [String: Any]
            artifact["path"] = "../evil.jar"
            libraries[0]["downloads"] = ["artifact": artifact]
            manifest["libraries"] = libraries
            let error = await caught { _ = try MinecraftFiles.plan(version: manifest, pins: fixture.pins, dir: fixture.dir) }
            check(error is MinecraftFiles.DownloadError, "a path outside the folder is refused")
        }
        for path in ["/etc/passwd", "a/../../b", "a\\b", "a//b"] {
            let error = await caught { _ = try MinecraftFiles.relative(path) }
            check(error is MinecraftFiles.DownloadError, "\(path) is not a safe path")
        }
        check((try? MinecraftFiles.relative("org/example/x.jar")) == "org/example/x.jar", "a plain path is kept")

        // Library rules: the last one that matches decides.
        check(MinecraftFiles.allowed([:], os: "osx"), "a library without rules is used")
        check(!MinecraftFiles.allowed(["rules": [["action": "allow", "os": ["name": "windows"]]]], os: "osx"),
              "a library allowed on Windows only is left out")
        check(MinecraftFiles.allowed(["rules": [["action": "disallow"], ["action": "allow", "os": ["name": "osx"]]]],
                                     os: "osx"),
              "the last matching rule allows")
        check(!MinecraftFiles.allowed(["rules": [["action": "allow"], ["action": "disallow", "os": ["name": "osx"]]]],
                                      os: "osx"),
              "the last matching rule disallows")
        check(MinecraftFiles.nativeClassifier(["natives": ["osx": "natives-osx"]], os: "osx") == "natives-osx",
              "the natives' classifier is read")
        check(MinecraftFiles.nativeClassifier(["natives": ["windows": "natives-${arch}"]], os: "windows") == "natives-64",
              "${arch} is this system's word size")

        // The asset index's objects: once each, in the store's layout.
        do {
            let index: [String: Any] = ["objects": [
                "a": ["hash": String(repeating: "a", count: 40), "size": 3],
                "b": ["hash": String(repeating: "b", count: 40), "size": 4],
                "c": ["hash": String(repeating: "a", count: 40), "size": 3],
            ]]
            let objects = try MinecraftFiles.objects(index: index, dir: fixture.dir)
            check(objects.count == 2, "an object named twice is downloaded once")
            check(objects[0].path.path.hasSuffix("/assets/objects/aa/\(String(repeating: "a", count: 40))"),
                  "the object's place")
            check(objects[0].url.absoluteString
                == "https://resources.download.minecraft.net/aa/\(String(repeating: "a", count: 40))",
                  "the object's URL")
            let bad = await caught {
                _ = try MinecraftFiles.objects(index: ["objects": ["a": ["hash": "nope", "size": 1]]], dir: fixture.dir)
            }
            check(bad is MinecraftFiles.DownloadError, "a bad asset hash is refused")
        } catch {
            check(false, "objects: \(error)")
        }

        // The download says where it got to, for a device that dies in the middle of it.
        let recorder = LogRecorder()
        MinecraftFiles.log.set { recorder.add($0) }
        do {
            let net = FakeNet(fixture.bodies)
            try await MinecraftFiles.download(into: fixture.dir, pins: fixture.pins,
                                              transport: net, jobs: 2)
            let lines = recorder.lines
            check(lines.contains { $0.hasPrefix("download: \(fixture.pins.version) into") },
                  "the download logs its start")
            check(lines.contains { $0.hasPrefix("download: version file read") },
                  "the download logs the version file")
            check(lines.contains { $0.hasPrefix("download: index read") }, "the download logs the index")
            check(lines.last == "download: done", "the download logs its end")
        } catch {
            check(false, "logged download: \(error)")
        }
        MinecraftFiles.log.set { _ in }

        // MARK: A whole download, then a second that asks for nothing

        let net = FakeNet(fixture.bodies)
        do {
            let box = MinecraftFiles.ProgressBox()
            try await MinecraftFiles.download(into: fixture.dir, pins: fixture.pins,
                                              transport: net, jobs: 2, progress: box)
            check(fixture.file("versions/26.3/26.3.json") == fixture.manifestData, "the version file is written")
            check(fixture.file("versions/26.3/26.3.jar") == fixture.jar, "the client jar is written")
            check(fixture.file("libraries/org/example/x.jar") == fixture.library, "the library is written")
            check(fixture.file("libraries/org/example/native.jar") == fixture.native, "the natives are written")
            check(fixture.file("libraries/org/example/win.jar") == nil, "another system's library is not downloaded")
            check(fixture.file("assets/log_configs/client-1.12.xml") == fixture.logging, "the logging setup is written")
            check(fixture.file("assets/indexes/34.json") == fixture.index, "the asset index is written")
            check(fixture.file("assets/objects/\(fixture.objectHash.prefix(2))/\(fixture.objectHash)") == fixture.object,
                  "the asset is written")
            check(box.current.filesDone == 5, "every file is counted")
            check(box.current.filesTotal == 5, "the count is known before the files")
            check(box.current.bytesDone == box.current.bytesTotal, "every byte is counted")
        } catch {
            check(false, "download: \(error)")
        }

        net.reset()
        do {
            try await MinecraftFiles.download(into: fixture.dir, pins: fixture.pins, transport: net, jobs: 2)
            check(net.requests.isEmpty, "files already there and whole are not asked for again")
        } catch {
            check(false, "second download: \(error)")
        }

        // Without natives, the classifier is never asked for: the iOS app downloads for
        // `horizon-prepare`, whose classpath holds jars only.
        do {
            let app = Fixture()
            let net = FakeNet(app.bodies)
            try await MinecraftFiles.download(into: app.dir, pins: app.pins, natives: false,
                                              transport: net, jobs: 2)
            check(!net.requests.contains { $0.contains("native.jar") },
                  "the natives are not downloaded when they are left out")
            check(app.file("libraries/org/example/x.jar") == app.library, "the library is still downloaded")
        } catch {
            check(false, "download without natives: \(error)")
        }

        // A damaged file is fetched again.
        try? Data("broken".utf8).write(to: fixture.dir.appendingPathComponent("versions/26.3/26.3.jar"))
        net.reset()
        do {
            try await MinecraftFiles.download(into: fixture.dir, pins: fixture.pins, transport: net, jobs: 2)
            check(fixture.file("versions/26.3/26.3.jar") == fixture.jar, "a damaged file is replaced")
            check(net.requests == [fixture.clientJarURL], "only the damaged file is asked for")
        } catch {
            check(false, "repair: \(error)")
        }

        // A download stopped half way resumes from its .part.
        try? FileManager.default.removeItem(at: fixture.dir.appendingPathComponent("versions/26.3/26.3.jar"))
        let partial = fixture.dir.appendingPathComponent("versions/26.3/26.3.jar.part")
        try? fixture.jar.prefix(5).write(to: partial)
        net.reset()
        do {
            try await MinecraftFiles.download(into: fixture.dir, pins: fixture.pins, transport: net, jobs: 1)
            check(fixture.file("versions/26.3/26.3.jar") == fixture.jar, "a part file is completed, not restarted")
            check(net.resumed == [fixture.clientJarURL], "the part file is resumed with a range request")
        } catch {
            check(false, "resume: \(error)")
        }

        // A body that is not the one Mojang lists is tried again, then reported.
        let broken = Fixture(libraryBody: Data("not the library".utf8))
        let brokenNet = FakeNet(broken.bodies)
        do {
            try await MinecraftFiles.download(into: broken.dir, pins: broken.pins, transport: brokenNet, jobs: 1)
            check(false, "a body with the wrong SHA-1 must fail")
        } catch {
            check(error is MinecraftFiles.DownloadError, "a body with the wrong SHA-1 is reported")
            check(brokenNet.requests.filter { $0 == broken.libraryURL }.count == 3, "it is tried three times")
            check(broken.file("libraries/org/example/x.jar") == nil, "the wrong body never takes the file's place")
            check(!FileManager.default.fileExists(atPath: broken.dir.appendingPathComponent("libraries/org/example/x.jar.part").path),
                  "the wrong body leaves no part file behind")
        }

        // A download stopped between files keeps what it finished.
        let cancelled = Fixture()
        do {
            try await MinecraftFiles.download(into: cancelled.dir, pins: cancelled.pins,
                                              transport: CancellingNet(), jobs: 1)
            check(false, "a cancelled download must throw")
        } catch {
            check(error is CancellationError, "a cancelled download stops")
        }

        // Appending one file to another, as a range answer does.
        do {
            let a = fixture.dir.appendingPathComponent("append-a")
            let b = fixture.dir.appendingPathComponent("append-b")
            try Data("head".utf8).write(to: a)
            try Data("tail".utf8).write(to: b)
            try MinecraftFiles.append(b, to: a)
            check((try? Data(contentsOf: a)) == Data("headtail".utf8), "the bytes are appended")
        } catch {
            check(false, "append: \(error)")
        }

        // MARK: Room on the disk

        check(MinecraftFiles.spaceProblem(needed: 100, free: 200) == nil, "a download that fits starts")
        if case .notEnoughSpace(let needed, let free)? = MinecraftFiles.spaceProblem(needed: 300, free: 200) {
            check(needed == 300 && free == 200, "a download that does not fit reports both numbers")
        } else {
            check(false, "a download that does not fit is refused")
        }
        check(MinecraftFiles.spaceProblem(needed: 300, free: nil) == nil,
              "an unknown free space does not block the download")
        check(MinecraftFiles.spaceProblem(needed: 0, free: 0) == nil, "nothing to write needs no room")

        // A file already whole needs no bytes; a missing or partial one needs the rest.
        let wholeFile = fixture.dir.appendingPathComponent("whole.bin")
        let partialFile = fixture.dir.appendingPathComponent("partial.bin")
        do {
            try Data(count: 10).write(to: wholeFile)
            try Data(count: 4).write(to: partialFile)
            let files = [
                MinecraftFiles.File(url: URL(string: "https://example.invalid/a")!, sha1: "",
                                    size: 10, path: wholeFile),
                MinecraftFiles.File(url: URL(string: "https://example.invalid/b")!, sha1: "",
                                    size: 10, path: partialFile),
                MinecraftFiles.File(url: URL(string: "https://example.invalid/c")!, sha1: "",
                                    size: 10, path: fixture.dir.appendingPathComponent("missing.bin")),
                MinecraftFiles.File(url: URL(string: "https://example.invalid/d")!, sha1: "",
                                    size: nil, path: fixture.dir.appendingPathComponent("unknown.bin")),
            ]
            check(MinecraftFiles.neededBytes(for: files) == 16,
                  "a whole file needs nothing, a partial one the rest, an unknown size is not counted")
        } catch {
            check(false, "needed bytes: \(error)")
        }
        check(MinecraftFiles.gigabytes(1_500_000_000) == "1.5 GB", "bytes are shown in gigabytes")

        if failures == 0 {
            print("Minecraft file tests passed")
        } else {
            print("\(failures) Minecraft file test(s) failed")
            exit(1)
        }
    }
}

/// A pinned version small enough to check by eye: a client jar, two libraries (one for another
/// system), a natives classifier, a logging setup and one asset.
private struct Fixture {
    let dir: URL
    let jar: Data
    let library: Data
    let native: Data
    let logging: Data
    let object: Data
    let objectHash: String
    let index: Data
    let manifest: [String: Any]
    let manifestData: Data
    let pins: MinecraftFiles.Pins
    let bodies: [String: Data]

    let clientJarURL = "https://piston-meta.mojang.com/client.jar"
    let libraryURL = "https://libraries.example/x.jar"

    init(libraryBody: Data? = nil) {
        let jar = Data("the client jar".utf8)
        let library = Data("the library".utf8)
        let native = Data("the natives".utf8)
        let logging = Data("<log/>".utf8)
        let object = Data("ogg".utf8)
        let objectHash = MinecraftFiles.sha1(of: object)
        let index = (try? JSONSerialization.data(withJSONObject: [
            "objects": ["minecraft/sounds/a.ogg": ["hash": objectHash, "size": object.count]],
        ])) ?? Data()

        func artifact(_ url: String, _ sha1: String, _ size: Int, _ path: String) -> [String: Any] {
            ["url": url, "sha1": sha1, "size": size, "path": path]
        }

        let manifest: [String: Any] = [
            "downloads": ["client": ["url": "https://piston-meta.mojang.com/client.jar",
                                     "sha1": MinecraftFiles.sha1(of: jar), "size": jar.count]],
            "libraries": [
                ["downloads": ["artifact": artifact("https://libraries.example/x.jar",
                                                    MinecraftFiles.sha1(of: library),
                                                    library.count, "org/example/x.jar")]],
                ["rules": [["action": "allow", "os": ["name": "windows"]]],
                 "downloads": ["artifact": artifact("https://libraries.example/win.jar",
                                                    MinecraftFiles.sha1(of: library),
                                                    library.count, "org/example/win.jar")]],
                ["natives": ["osx": "natives-osx"],
                 "downloads": ["classifiers": ["natives-osx": artifact("https://libraries.example/native.jar",
                                                                       MinecraftFiles.sha1(of: native),
                                                                       native.count,
                                                                       "org/example/native.jar")]]],
            ],
            "logging": ["client": ["file": ["id": "client-1.12.xml",
                                            "url": "https://piston-meta.mojang.com/log.xml",
                                            "sha1": MinecraftFiles.sha1(of: logging),
                                            "size": logging.count]]],
            "assetIndex": ["id": "34", "url": "https://piston-meta.mojang.com/34.json",
                           "sha1": MinecraftFiles.sha1(of: index), "size": index.count],
        ]
        let manifestData = (try? JSONSerialization.data(withJSONObject: manifest)) ?? Data()
        let manifestHash = MinecraftFiles.sha1(of: manifestData)

        let bodies: [String: Data] = [
            "https://piston-meta.mojang.com/v1/packages/\(manifestHash)/26.3.json": manifestData,
            "https://piston-meta.mojang.com/client.jar": jar,
            "https://libraries.example/x.jar": libraryBody ?? library,
            "https://libraries.example/native.jar": native,
            "https://libraries.example/win.jar": library,
            "https://piston-meta.mojang.com/log.xml": logging,
            "https://piston-meta.mojang.com/34.json": index,
            "https://resources.download.minecraft.net/\(objectHash.prefix(2))/\(objectHash)": object,
        ]

        self.dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("horizon-game-files-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.jar = jar
        self.library = library
        self.native = native
        self.logging = logging
        self.object = object
        self.objectHash = objectHash
        self.index = index
        self.manifest = manifest
        self.manifestData = manifestData
        self.pins = MinecraftFiles.Pins(version: "26.3", clientSHA1: MinecraftFiles.sha1(of: jar),
                                        manifests: [manifestHash])
        self.bodies = bodies
    }

    /// A file of the download, by its path under the folder.
    func file(_ path: String) -> Data? {
        FileManager.default.contents(atPath: dir.appendingPathComponent(path).path)
    }
}

/// Answers Mojang's servers from a table, and counts what was asked for.
/// Collects the download's log lines: the sink is called from the download's tasks.
private final class LogRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [String] = []

    func add(_ line: String) {
        lock.lock()
        kept.append(line)
        lock.unlock()
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return kept
    }
}

private final class FakeNet: MinecraftFiles.Transport, @unchecked Sendable {
    private let lock = NSLock()
    private let bodies: [String: Data]
    private var asked: [String] = []
    private var continued: [String] = []

    init(_ bodies: [String: Data]) {
        self.bodies = bodies
    }

    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    var resumed: [String] {
        lock.lock()
        defer { lock.unlock() }
        return continued
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        asked = []
        continued = []
    }

    func download(_ url: URL, to path: URL) async throws {
        guard let body = next(url) else { throw URLError(.fileDoesNotExist) }
        // A part file is continued the way a 206 answer continues it.
        if let existing = MinecraftFiles.sizeOf(path), existing > 0, existing < Int64(body.count) {
            noteResume(url)
            let rest = body.subdata(in: Int(existing)..<body.count)
            let handle = try FileHandle(forWritingTo: path)
            try handle.seekToEnd()
            try handle.write(contentsOf: rest)
            try handle.close()
        } else {
            try body.write(to: path)
        }
    }

    /// Records the request and takes its body; sync so the lock is not taken from async code.
    private func next(_ url: URL) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        asked.append(url.absoluteString)
        return bodies[url.absoluteString]
    }

    private func noteResume(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        continued.append(url.absoluteString)
    }
}

/// A network that answers nothing because the download was cancelled.
private final class CancellingNet: MinecraftFiles.Transport, @unchecked Sendable {
    func download(_ url: URL, to path: URL) async throws {
        throw CancellationError()
    }
}
