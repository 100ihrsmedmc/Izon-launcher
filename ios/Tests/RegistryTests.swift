import Foundation

/// Run with RegistryIndex.swift:
///
///     swiftc ios/Horizon/Launcher/RegistryIndex.swift ios/Tests/RegistryTests.swift -o registry-tests
///
/// No network: every answer is built here, including the 404 web page the Mods page used to
/// show as "isn't in the correct format".
@main
struct RegistryTests {
    static let sha = String(repeating: "a", count: 64)
    static let otherSHA = String(repeating: "b", count: 64)
    static let release = "https://github.com/horizon-rust/horizon-mods/releases/download/"

    static func main() async {
        var failures = 0
        func check(_ condition: Bool, _ what: String) {
            if !condition {
                print("FAIL: \(what)")
                failures += 1
            }
        }
        func caught(_ body: () throws -> Void) -> RegistryError? {
            do {
                try body()
                return nil
            } catch {
                return error as? RegistryError
            }
        }
        func json(_ object: Any) -> Data {
            (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        }
        func version(_ game: String = "26.3", caps: [String]? = ["registries"], name: String,
                     url: String, size: Int = 1024, sha: String = sha, api: Int? = nil) -> [String: Any] {
            var v: [String: Any] = ["version": "1.0.0", "game": game, "file": [
                "name": name, "url": url, "size": size, "sha256": sha,
            ]]
            if let caps { v["capabilities"] = caps }
            if let api { v["api_level"] = api }
            return v
        }
        func project(_ id: String, kind: String, name: String? = "A project",
                     license: String? = "MIT", source: String? = "https://github.com/example/x",
                     icon: String? = nil, downloads: Int = 0,
                     versions: [[String: Any]]) -> [String: Any] {
            var p: [String: Any] = ["id": id, "kind": kind, "downloads": downloads, "versions": versions]
            if let name { p["name"] = name }
            if let license { p["license"] = license }
            if let source { p["source"] = source }
            if let icon { p["icon"] = icon }
            return p
        }
        func index(_ projects: [[String: Any]], revoked: [[String: Any]] = [], schema: Int = 1) -> Data {
            json(["schema": schema, "generated": "2026-12-01T00:00:00Z", "projects": projects,
                  "revoked": revoked])
        }

        let contentURL = release + "content-1.0.0/content-1.0.0.hmod"
        let valid = index([
            project("content", kind: "mod", icon: "https://horizon-rust.github.io/horizon-mods/icons/content.png?v=1",
                    downloads: 5, versions: [version(name: "content-1.0.0.hmod", url: contentURL)]),
            project("pack", kind: "resourcepack", downloads: 20,
                    versions: [version(caps: nil, name: "pack-1.0.0.zip", url: release + "pack-1.0.0/pack-1.0.0.zip")]),
            project("shader", kind: "shader", downloads: 1,
                    versions: [version(caps: nil, name: "shader-1.0.0.hshader", url: release + "shader-1.0.0/shader-1.0.0.hshader")]),
            project("shaderpack", kind: "shaderpack", downloads: 2,
                    versions: [version(caps: nil, name: "sp-1.0.0.zip", url: release + "sp-1.0.0/sp-1.0.0.zip")]),
            project("code", kind: "mod", versions: [version(caps: ["hud"], name: "code.hmod", url: contentURL)]),
            project("nocaps", kind: "mod", versions: [version(caps: nil, name: "nocaps.hmod", url: contentURL)]),
            project("native", kind: "native-mod", versions: [version(caps: nil, name: "native.hmod", url: contentURL)]),
            project("packmod", kind: "modpack", versions: [version(caps: nil, name: "p.hpack", url: contentURL)]),
            project("data", kind: "datapack", versions: [version(caps: nil, name: "d.zip", url: contentURL)]),
            project("oldgame", kind: "mod", versions: [version("1.20", name: "old.hmod", url: contentURL)]),
            project("httpfile", kind: "mod",
                    versions: [version(name: "http.hmod", url: "http://example.com/http.hmod")]),
            project("foreignhost", kind: "mod",
                    versions: [version(name: "foreign.hmod", url: "https://example.com/foreign.hmod")]),
            project("badsha", kind: "mod", versions: [version(name: "bad.hmod", url: contentURL, sha: "xyz")]),
            project("zero", kind: "mod", versions: [version(name: "zero.hmod", url: contentURL, size: 0)]),
            project("taken", kind: "mod", versions: [version(name: "taken.hmod", url: contentURL)]),
            project("takenfile", kind: "mod",
                    versions: [version(name: "takenfile.hmod", url: contentURL, sha: otherSHA)]),
            project("Bad_ID", kind: "mod", versions: [version(name: "badid.hmod", url: contentURL)]),
            project("noname", kind: "mod", name: nil, versions: [version(name: "noname.hmod", url: contentURL)]),
            project("content", kind: "mod", versions: [version(name: "dup.hmod", url: contentURL)]),
        ], revoked: [
            ["id": "taken", "reason": "Taken down."],
            ["id": "takenfile", "sha256": otherSHA, "reason": "This file."],
        ])

        // MARK: A 404 web page is a status, not malformed JSON

        let html = Data("<!DOCTYPE html>\n<html><head><title>Site not found</title></head></html>".utf8)
        check(caught { _ = try RegistryIndex.validate(status: 404, contentType: "text/html; charset=utf-8", data: html) } == .badStatus(404),
              "a 404 is reported as 404")
        check(caught { _ = try RegistryIndex.validate(status: 403, contentType: "text/html", data: html) } == .badStatus(403),
              "a 403 is reported as 403")
        check(caught { _ = try RegistryIndex.validate(status: 503, contentType: "text/html", data: html) } == .badStatus(503),
              "a 5xx is reported as a status")
        check(caught { _ = try RegistryIndex.validate(status: 200, contentType: "text/html", data: html) } == .notJSON("text/html"),
              "a web page with 200 is named as one")
        check(caught { _ = try RegistryIndex.validate(status: 200, contentType: "application/json", data: html) } == .notJSON("text/html"),
              "an HTML body is named as a web page even when the type says JSON")
        check(caught { _ = try RegistryIndex.validate(status: 200, contentType: "application/json", data: Data("not json".utf8)) } == .notJSON("application/json"),
              "a non-JSON body is named as such")
        check(caught { _ = try RegistryIndex.validate(status: 200, contentType: "application/json", data: Data()) } == .empty,
              "an empty answer is named")
        check(caught { _ = try RegistryIndex.validate(status: 200, contentType: "application/json", data: valid) } == nil,
              "a 200 JSON index is accepted")
        check(caught { _ = try RegistryIndex.validate(status: 200, contentType: "application/octet-stream", data: valid) } == nil,
              "a JSON body with a generic type is accepted")
        check(caught { _ = try RegistryIndex.validate(status: 200, contentType: "application/json", data: valid, maxBytes: 4) } != nil,
              "an index over the limit is refused")
        check(RegistryError.badStatus(404).errorDescription?.contains("404") == true,
              "the 404 message names the status")
        check(RegistryError.notJSON("text/html").errorDescription?.contains("web page") == true,
              "the web-page message says so")
        check(RegistryError.notJSON("application/json").errorDescription?.contains("web page") == false,
              "a non-JSON answer is not called a web page")

        // MARK: What this build can install

        do {
            let parsed = try RegistryIndex.parse(valid)
            let kinds = parsed.items.map { "\($0.projectID):\($0.kind.rawValue)" }
            check(kinds == ["pack:resourcepack", "content:mod", "shaderpack:shader", "shader:shader"],
                  "only content mods without code, resource packs and shaders, most downloaded first (got \(kinds))")
            let content = parsed.items.first { $0.projectID == "content" }
            check(content?.file?.url.absoluteString == "https://dl.playhorizon.dev/mods/releases/content-1.0.0/content-1.0.0.hmod",
                  "the registry's file is read from the public CDN, not its private repository")
            check(content?.icon?.absoluteString == "https://dl.playhorizon.dev/mods/pages/icons/content.png?v=1",
                  "the registry's icon is read from the CDN, query kept")
            check(parsed.skipped["native-mod"] == 1, "a native mod is counted as not offered")
            check(parsed.skipped["modpack"] == 1, "a modpack is counted as not offered")
            check(parsed.skipped["datapack"] == 1, "a data pack is counted as not offered")
            check(parsed.skipped["revoked"] == 1, "a project taken down is counted")
            check(parsed.skipped["invalid"] == 3, "an invalid id, a missing name and a duplicate are counted")
            check(parsed.skipped["mod-no-version"] == 8,
                  "code, missing capabilities, another game, non-https and foreign-host files, a bad hash, an empty size and a revoked file are left out")
        } catch {
            check(false, "the valid index parses: \(error)")
        }

        // MARK: Schema, malformed and empty

        check(caught { _ = try RegistryIndex.parse(index([], schema: 2)) } == .unsupportedSchema(2),
              "schema 2 asks for an update instead of being misread")
        check(caught { _ = try RegistryIndex.parse(Data("{\"schema\":1,".utf8)) } != nil,
              "broken JSON is named")
        check(caught { _ = try RegistryIndex.parse(index([])) } == .noProjects,
              "an index with no projects is named")
        check(caught { _ = try RegistryIndex.parse(Data("[]".utf8)) } != nil,
              "a JSON array is not an index")
        check(RegistryError.unsupportedSchema(2).errorDescription?.contains("schema 2") == true,
              "the schema message names the version")

        // MARK: The canonical sample in this repository

        let sample = "crates/horizon-mods/tests/index/index-v1.json"
        if let data = FileManager.default.contents(atPath: sample) {
            do {
                let parsed = try RegistryIndex.parse(data)
                check(parsed.items.map(\.projectID) == ["glow"],
                      "the canonical sample offers its shader only (got \(parsed.items.map(\.projectID)))")
                check(parsed.skipped["modpack"] == 1 && parsed.skipped["world"] == 1
                        && parsed.skipped["mod-no-version"] == 1,
                      "its modpack, world and code mod are left out")
            } catch {
                check(false, "the canonical sample parses: \(error)")
            }
        } else {
            print("SKIP: \(sample) not found in \(FileManager.default.currentDirectoryPath)")
        }

        // MARK: Where the files come from

        let file = URL(string: release + "zoom-3.0.3/zoom-3.0.3.hmod")!
        check(RegistryIndex.rewrite(file).absoluteString
                == "https://dl.playhorizon.dev/mods/releases/zoom-3.0.3/zoom-3.0.3.hmod",
              "a registry release goes to the CDN")
        let icon = URL(string: "https://horizon-rust.github.io/horizon-mods/icons/zoom.png?v=abc")!
        check(RegistryIndex.rewrite(icon).absoluteString
                == "https://dl.playhorizon.dev/mods/pages/icons/zoom.png?v=abc",
              "a registry icon goes to the CDN with its version query")
        let foreign = URL(string: "https://github.com/alice/mod/releases/download/v1/a.hmod")!
        check(RegistryIndex.rewrite(foreign) == foreign, "a project's own release is left alone")
        let insecure = URL(string: "http://example.com/a.hmod")!
        check(RegistryIndex.rewrite(insecure) == insecure, "an http address is left alone")

        // MARK: What Modrinth may offer

        let packFacets = ModrinthRules.facets(kind: .resourcepack, game: "26.3")
        check(packFacets.contains("project_type:resourcepack") && packFacets.contains("versions:26.3"),
              "a resource-pack search asks Modrinth for this game")
        let shaderFacets = ModrinthRules.facets(kind: .shader, game: "26.3")
        check(shaderFacets.contains("categories:iris") && shaderFacets.contains("categories:optifine"),
              "a shader search asks for Iris or OptiFine")
        check(ModrinthRules.usable(["game_versions": ["26.3"]], kind: .resourcepack, game: "26.3"),
              "a resource pack that lists 26.3 installs")
        check(!ModrinthRules.usable(["game_versions": ["1.21.4"]], kind: .resourcepack, game: "26.3"),
              "a resource pack for another game is not offered")
        check(!ModrinthRules.usable([:], kind: .resourcepack, game: "26.3"),
              "a resource pack with no game list is not offered")
        check(ModrinthRules.usable(["loaders": ["iris"]], kind: .shader, game: "26.3"),
              "an Iris shader installs")
        check(ModrinthRules.usable(["loaders": ["optifine"]], kind: .shader, game: "26.3"),
              "an OptiFine shader installs")
        check(!ModrinthRules.usable(["loaders": ["canvas"]], kind: .shader, game: "26.3"),
              "a shader Horizon can't read is not offered")
        check(!ModrinthRules.usable(["loaders": ["iris"]], kind: .mod, game: "26.3"),
              "a Java mod is never offered")

        // MARK: The loader: live, saved, built in, and retry

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("izon-registry-tests-\(UUID().uuidString)", isDirectory: true)
        let cache = directory.appendingPathComponent("horizon-index.json")
        let url = URL(string: "https://example.com/index.json")!
        func answer(_ ignored: URL) async throws -> (status: Int, contentType: String?, data: Data) {
            (200, "application/json", valid)
        }

        let live = await RegistryLoader(fetch: answer, cache: cache, bundled: nil).load(url: url)
        check(live.source == RegistrySource.live && live.items.count == 4 && live.error == nil,
              "a working index is shown as live")
        check(FileManager.default.fileExists(atPath: cache.path), "the live index is kept for next time")

        let down = RegistryLoader(fetch: { _ in (404, "text/html", html) }, cache: nil, bundled: nil)
        let failed = await down.load(url: url)
        check(failed.error == .badStatus(404) && failed.items.isEmpty && failed.notice == nil,
              "with nothing saved, a 404 is an error")

        let saved = await RegistryLoader(fetch: { _ in (404, "text/html", html) }, cache: cache, bundled: nil)
            .load(url: url)
        check(saved.source == RegistrySource.cache && saved.items.count == 4 && saved.notice?.contains("404") == true,
              "a saved copy is shown when the registry is down, and the page says why")

        let builtIn = await RegistryLoader(fetch: { _ in throw URLError(.notConnectedToInternet) },
                                           cache: nil, bundled: valid).load(url: url)
        check(builtIn.source == RegistrySource.bundled && builtIn.items.count == 4
                && builtIn.notice?.contains("can't be reached") == true,
              "the build's own copy is shown when there is no network")

        let nothing = await RegistryLoader(fetch: { _ in throw URLError(.notConnectedToInternet) },
                                           cache: nil, bundled: nil).load(url: url)
        check(nothing.error != nil && nothing.items.isEmpty, "with no copy at all, the network error is shown")

        final class Attempts { var count = 0 }
        let attempts = Attempts()
        let retry = RegistryLoader(fetch: { _ in
            attempts.count += 1
            if attempts.count == 1 { throw URLError(.timedOut) }
            return (200, "application/json", valid)
        }, cache: nil, bundled: nil)
        let first = await retry.load(url: url)
        let second = await retry.load(url: url)
        check(first.error != nil && second.error == nil && second.items.count == 4,
              "Retry after a failed request loads the index")

        try? FileManager.default.removeItem(at: directory)

        if failures > 0 {
            print("\(failures) registry test(s) failed")
            precondition(failures == 0)
        }
        print("Registry tests passed")
    }
}
