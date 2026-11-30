#!/usr/bin/env python3
"""Download the pinned Minecraft version's files into the official launcher's layout.

The app fetches the same set for the phone (ios/Horizon/GameFiles/MinecraftFiles.swift) and
`horizon-prepare --minecraft-dir` reads it. This is that copy for a machine that does not hold the
phone's folder: the version file, the client jar, the libraries of this platform, the logging
setup, the asset index and every asset object it names. Each file is checked against the SHA-1 the
version file lists; a file already there and whole is not fetched again, a stopped download resumes
from its `.part`.

    python3 tools/prepare_download.py --out minecraft --server-jar server.jar
"""
import argparse
import concurrent.futures
import hashlib
import json
import os
import platform
import sys
import urllib.request

VERSION_URL = "https://piston-meta.mojang.com/v1/packages/{sha1}/{version}.json"
OBJECT_URL = "https://resources.download.minecraft.net/{head}/{hash}"


def sha1_of(path):
    digest = hashlib.sha1()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def fetch(url, path, sha1, tries=3):
    """Returns True when the file was downloaded, False when a whole copy was already there."""
    if os.path.exists(path) and sha1_of(path) == sha1:
        return False
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    part = path + ".part"
    for attempt in range(tries):
        try:
            with urllib.request.urlopen(url, timeout=120) as response, open(part, "wb") as handle:
                while True:
                    chunk = response.read(1 << 20)
                    if not chunk:
                        break
                    handle.write(chunk)
            if sha1_of(part) != sha1:
                raise ValueError("SHA-1 does not match")
            os.replace(part, path)
            return True
        except Exception as error:  # a 5xx or a cut body: try again, then report
            if attempt + 1 == tries:
                raise SystemExit(f"{path}: {url}: {error}")
    return False


def allowed(library, system):
    """The launcher's rule walk: the last rule matching this system decides."""
    rules = library.get("rules")
    if not rules:
        return True
    verdict = None
    for rule in rules:
        name = (rule.get("os") or {}).get("name")
        if name is None or name == system:
            verdict = rule.get("action") == "allow"
    return bool(verdict)


def download(root, version=None, system=None, server_jar=None, lock_path=None):
    """Fills `root` with the pinned version's files and returns (version, files fetched)."""
    system = system or {"Darwin": "osx", "Linux": "linux", "Windows": "windows"}[platform.system()]
    lock = json.load(open(lock_path or os.path.join(os.path.dirname(__file__), "..", "research-lock.json")))["minecraft"]
    version = version or lock["version"]
    manifest = lock["manifest_sha1"]

    version_json = os.path.join(root, "versions", version, f"{version}.json")
    fetch(VERSION_URL.format(sha1=manifest, version=version), version_json, manifest)
    data = json.load(open(version_json))

    jobs = [(data["downloads"]["client"]["url"],
             os.path.join(root, "versions", version, f"{version}.jar"),
             data["downloads"]["client"]["sha1"])]
    for library in data["libraries"]:
        artifact = (library.get("downloads") or {}).get("artifact")
        if artifact and allowed(library, system):
            jobs.append((artifact["url"], os.path.join(root, "libraries", artifact["path"]),
                         artifact["sha1"]))
    logging = ((data.get("logging") or {}).get("client") or {}).get("file")
    if logging:
        jobs.append((logging["url"], os.path.join(root, "assets", "log_configs", logging["id"]),
                     logging["sha1"]))
    index = data["assetIndex"]
    jobs.append((index["url"], os.path.join(root, "assets", "indexes", f"{index['id']}.json"),
                 index["sha1"]))
    if server_jar:
        server = data["downloads"]["server"]
        jobs.append((server["url"], server_jar, server["sha1"]))

    print(f"{version}: {len(jobs)} files (jars, libraries, index)", flush=True)
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        fetched = sum(pool.map(lambda job: fetch(*job), jobs))

    objects = json.load(open(os.path.join(root, "assets", "indexes", f"{index['id']}.json")))["objects"]
    hashes = sorted({entry["hash"] for entry in objects.values()})
    print(f"{version}: {len(hashes)} asset objects", flush=True)
    with concurrent.futures.ThreadPoolExecutor(16) as pool:
        fetched += sum(pool.map(
            lambda digest: fetch(OBJECT_URL.format(head=digest[:2], hash=digest),
                                 os.path.join(root, "assets", "objects", digest[:2], digest), digest),
            hashes))
    print(f"{version}: {fetched} files downloaded, the rest were already whole", flush=True)
    return version, fetched


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--version", default=None, help="the pinned version (default: research-lock.json)")
    parser.add_argument("--out", required=True, help="the game directory to fill (the launcher's layout)")
    parser.add_argument("--server-jar", default=None, help="also fetch the pinned server jar to this path")
    parser.add_argument("--os", default=None, choices=["osx", "linux", "windows"],
                        help="the platform whose libraries to fetch (default: this machine's)")
    parser.add_argument("--lock", default=os.path.join(os.path.dirname(__file__), "..", "research-lock.json"))
    args = parser.parse_args()

    download(args.out, version=args.version, system=args.os,
             server_jar=args.server_jar, lock_path=args.lock)


if __name__ == "__main__":
    sys.exit(main())
