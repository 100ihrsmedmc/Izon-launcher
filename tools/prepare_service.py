#!/usr/bin/env python3
"""Prepares the resources for one signed-in player and serves them to that player alone.

The phone cannot run the exporters (ios/PREPARATION.md), so this service runs them for it.
`POST /prepare` with the Minecraft access token the app holds after sign-in: the token is checked
against Mojang's own services first (`entitlements/mcstore`, then `minecraft/profile`), so only an
account that owns Java Edition is served, and the files are downloaded from Mojang's CDN for that
request. Each player's copy is cached under their own id; nothing prepared is handed to anyone else.

    python3 tools/prepare_service.py --port 8098 --cache /srv/izon-cache

The version's Mojang files are downloaded once, into `cache/shared`, and every player's preparation
reads them from there. A player's own folder is kept for their next launch and dropped, least
recently used first, once the cache passes `--keep-gb`.

Needs `horizon-prepare` built (`cargo build --release -p horizon-prepare`) and a JDK 25 on PATH.
A token is never logged: the log names the profile.
"""
import argparse
import json
import os
import shlex
import shutil
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import prepare_download  # noqa: E402  the same fetch the app's Download does

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
API = "https://api.minecraftservices.com"


def mojang(path, token, base):
    request = urllib.request.Request(base + path, headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def owner(token, base):
    """The profile whose account owns Java Edition, or None."""
    try:
        entitlements = mojang("/entitlements/mcstore", token, base)
        items = [item.get("name", "") for item in entitlements.get("items", [])]
        if not any("minecraft" in name for name in items):
            return None
        profile = mojang("/minecraft/profile", token, base)
    except urllib.error.HTTPError as error:
        if error.code in (401, 403, 404):
            return None
        raise
    except urllib.error.URLError:
        raise
    if not profile.get("id"):
        return None
    return {"id": profile["id"], "name": profile.get("name", "")}


def write_zip(folder, path):
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for base, _, names in os.walk(folder):
            for name in sorted(names):
                full = os.path.join(base, name)
                archive.write(full, os.path.relpath(full, folder))


class Service:
    def __init__(self, cache, version, system, prepare_cmd, check_cmd, fetch_cmd, jobs,
                 keep_bytes):
        self.cache = cache
        self.version = version
        self.system = system
        self.prepare_cmd = prepare_cmd
        self.check_cmd = check_cmd
        self.fetch_cmd = fetch_cmd
        self.keep_bytes = keep_bytes
        self.shared = os.path.join(cache, "shared", version)
        self.slots = threading.Semaphore(jobs)
        self.users = {}
        self.users_lock = threading.Lock()
        self.shared_lock = threading.Lock()

    def folder(self, uuid):
        return os.path.join(self.cache, uuid, self.version)

    def user_lock(self, uuid):
        with self.users_lock:
            return self.users.setdefault(uuid, threading.Lock())

    def raw(self):
        """The version's Mojang files, downloaded once for every player."""
        jar = os.path.join(self.shared, "versions", self.version, f"{self.version}.jar")
        if os.path.exists(jar):
            return self.shared
        with self.shared_lock:
            if os.path.exists(jar):
                return self.shared
            os.makedirs(self.shared, exist_ok=True)
            server = os.path.join(self.shared, "server.jar")
            if self.fetch_cmd:
                self.run(self.fetch_cmd.format(minecraft=self.shared, server=server))
            else:
                prepare_download.download(self.shared, version=self.version, system=self.system,
                                          server_jar=server)
        return self.shared

    def archive_for(self, uuid):
        """This player's zip, prepared now when the cache holds no current copy."""
        folder = self.folder(uuid)
        archive = folder + ".zip"
        if os.path.exists(archive):
            self.touch(uuid)
            return archive
        with self.slots, self.user_lock(uuid):
            if os.path.exists(archive):
                return archive
            game = self.raw()
            self.run(self.prepare_cmd.format(minecraft=game, out=folder, root=ROOT,
                                             server=os.path.join(game, "server.jar"),
                                             version=self.version))
            self.run(self.check_cmd.format(out=folder, root=ROOT, version=self.version))
            part = archive + ".part"
            write_zip(folder, part)
            os.replace(part, archive)
        self.touch(uuid)
        self.evict()
        return archive

    def touch(self, uuid):
        try:
            os.utime(self.folder(uuid), None)
        except OSError:
            pass

    def evict(self):
        """Drops the least recently used players' copies until the cache fits `--keep-gb`."""
        players = []
        for name in os.listdir(self.cache):
            folder = os.path.join(self.cache, name)
            if name == "shared" or not os.path.isdir(folder):
                continue
            size = 0
            newest = os.path.getmtime(folder)
            for base, _, names in os.walk(folder):
                for file in names:
                    full = os.path.join(base, file)
                    size += os.path.getsize(full)
                    newest = max(newest, os.path.getmtime(full))
            players.append((newest, size, folder))
        total = sum(size for _, size, _ in players)
        for _, size, folder in sorted(players):
            if total <= self.keep_bytes:
                break
            print(f"cache full: dropping {os.path.basename(folder)} ({size // (1 << 20)} MB)",
                  flush=True)
            shutil.rmtree(folder, ignore_errors=True)
            total -= size

    @staticmethod
    def run(command):
        finished = subprocess.run(shlex.split(command), capture_output=True, text=True)
        if finished.returncode != 0:
            tail = (finished.stderr or finished.stdout).strip().splitlines()[-5:]
            raise RuntimeError(" ".join(tail) or f"exit {finished.returncode}")


class Handler(BaseHTTPRequestHandler):
    service = None
    api = API

    def log_message(self, fmt, *args):  # the log line this service writes itself
        pass

    def reply(self, code, body=b"", kind="text/plain", headers=()):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        for name, value in headers:
            self.send_header(name, value)
        self.end_headers()
        if body:
            self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self.reply(200, b"ok")
        else:
            self.reply(404, b"not found")

    def do_POST(self):
        if self.path != "/prepare":
            self.reply(404, b"not found")
            return
        header = self.headers.get("Authorization", "")
        token = header[7:].strip() if header.lower().startswith("bearer ") else ""
        if not token:
            self.reply(401, b"no token")
            return
        try:
            who = owner(token, self.api)
        except Exception as error:  # Mojang unreachable: say so, never echo the token
            print(f"verify failed: {type(error).__name__}", flush=True)
            self.reply(502, b"cannot verify the account right now")
            return
        if not who:
            self.reply(403, b"this account does not own Minecraft: Java Edition")
            return
        print(f"{time.strftime('%H:%M:%S')} prepare for {who['name']} ({who['id'][:8]})", flush=True)
        try:
            archive = self.service.archive_for(who["id"])
        except Exception as error:
            print(f"prepare failed for {who['name']}: {error}", flush=True)
            self.reply(500, str(error).encode()[:500])
            return
        size = os.path.getsize(archive)
        self.send_response(200)
        self.send_header("Content-Type", "application/zip")
        self.send_header("Content-Length", str(size))
        self.send_header("X-IZON-Profile", who["name"])
        self.send_header("X-IZON-Version", self.service.version)
        self.end_headers()
        with open(archive, "rb") as handle:
            while True:
                chunk = handle.read(1 << 20)
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except (BrokenPipeError, ConnectionResetError):
                    return


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--port", type=int, default=8098)
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--cache", default="/tmp/izon-cache")
    parser.add_argument("--version", default=None, help="default: research-lock.json's")
    parser.add_argument("--os", default="linux", choices=["osx", "linux", "windows"],
                        help="whose libraries the exporters need (this machine's)")
    parser.add_argument("--api-base", default=API, help="Mojang's services (a test points this elsewhere)")
    parser.add_argument("--binary", default=os.path.join(ROOT, "target", "release", "horizon-prepare"))
    parser.add_argument("--prepare-cmd", default="{binary} --prepare --minecraft-dir {minecraft} "
                        "--server-jar {server} --root {root} --output {out} --complete --progress json")
    parser.add_argument("--check-cmd", default="{binary} --check --root {root} --output {out}")
    parser.add_argument("--fetch-cmd", default=None,
                        help="replaces the download (a test skips 700 MB with this)")
    parser.add_argument("--jobs", type=int, default=1, help="preparations at once")
    parser.add_argument("--keep-gb", type=float, default=100,
                        help="the cache keeps this many GB of players' copies, least recently "
                             "used dropped first")
    args = parser.parse_args()

    version = args.version or json.load(
        open(os.path.join(ROOT, "research-lock.json")))["minecraft"]["version"]
    prepare_cmd = args.prepare_cmd.replace("{binary}", args.binary)
    check_cmd = args.check_cmd.replace("{binary}", args.binary)
    os.makedirs(args.cache, exist_ok=True)
    Handler.service = Service(args.cache, version, args.os, prepare_cmd, check_cmd,
                              args.fetch_cmd, args.jobs, int(args.keep_gb * (1 << 30)))
    Handler.service.evict()
    Handler.api = args.api_base
    server = ThreadingHTTPServer((args.host, args.port), Handler)
    print(f"prepare service on {server.server_address[0]}:{server.server_address[1]}, "
          f"version {version}, cache {args.cache}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    sys.exit(main())
