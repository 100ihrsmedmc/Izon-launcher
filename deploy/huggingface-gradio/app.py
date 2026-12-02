"""The prepare service on a Hugging Face Space a free account may host (the Gradio SDK).

Hugging Face now asks for a paid plan to create a Docker Space, but a free personal account may
still host two Gradio Spaces on ZeroGPU. The Gradio runtime only runs this file and watches one
port, so nothing here is Gradio: the Space fetches the two things a plain Space image lacks -- Java
25 for the exporters, and the horizon-prepare binary -- and then hands the port to
tools/prepare_service.py.
"""

import os
import sys
import tarfile
import urllib.request

PORT = os.environ.get("PORT", "7860")
CACHE = os.environ.get("IZON_CACHE", "/tmp/izon-cache")
SOURCE = os.environ.get("IZON_SOURCE", "/tmp/izon-source")
JDK = os.environ.get("IZON_JDK", "/tmp/jdk25")
REPO = os.environ.get("IZON_REPO", "100ihrsmedmc/Izon-launcher")
REF = os.environ.get("IZON_REF", "izon/ios-allocator-and-memory-fit")
JDK_URL = os.environ.get(
    "IZON_JDK_URL",
    "https://api.adoptium.net/v3/binary/latest/25/ga/linux/x64/jdk/hotspot/normal/eclipse")
PREPARE_URL = os.environ.get(
    "IZON_PREPARE_URL",
    f"https://github.com/{REPO}/releases/download/prepare-binary/horizon-prepare-linux-x86_64")
WANTED = ("research-lock.json", "mods", "tools/prepare_download.py", "tools/prepare_service.py")


def fetch(url, path):
    """Adoptium's CDN answers 403 to Python's default agent, so the download names itself."""
    print(f"fetching {url}", flush=True)
    request = urllib.request.Request(url, headers={"User-Agent": "izon-prepare/1"})
    with urllib.request.urlopen(request) as response, open(path, "wb") as out:
        while chunk := response.read(1 << 20):
            out.write(chunk)
    return path


def extract(archive, destination, only=None, strip=False):
    """Unpacks an archive. `strip` drops the single top folder the repository's tarball has."""
    os.makedirs(destination, exist_ok=True)
    with tarfile.open(archive) as tar:
        for member in tar.getmembers():
            name = member.name
            if strip:
                parts = name.split("/", 1)
                if len(parts) < 2 or not parts[1]:
                    continue
                name = parts[1]
            if only and not any(name == one or name.startswith(one + "/") for one in only):
                continue
            member.name = name
            try:
                tar.extract(member, destination, filter="data")
            except TypeError:
                tar.extract(member, destination)


def sources():
    """The files --prepare reads from --root: research-lock.json, mods/ and the two tools."""
    if os.path.exists(os.path.join(SOURCE, "research-lock.json")):
        return
    archive = fetch(f"https://codeload.github.com/{REPO}/tar.gz/refs/heads/{REF}",
                    "/tmp/izon-sources.tar.gz")
    extract(archive, SOURCE, WANTED, strip=True)


def java():
    """The JDK the exporters are compiled with, unpacked from Adoptium's archive."""
    if os.path.exists(os.path.join(JDK, "bin", "java")):
        return
    archive = fetch(JDK_URL, "/tmp/izon-jdk.tar.gz")
    unpacked = "/tmp/izon-jdk-unpacked"
    extract(archive, unpacked)
    folders = [entry for entry in os.listdir(unpacked)
               if os.path.isdir(os.path.join(unpacked, entry))]
    if len(folders) != 1:
        raise SystemExit(f"the JDK archive holds {len(folders)} folders, not one: {folders}")
    os.replace(os.path.join(unpacked, folders[0]), JDK)
    if not os.path.exists(os.path.join(JDK, "bin", "java")):
        raise SystemExit(f"no java under {JDK}")


def binary():
    path = os.path.join(SOURCE, "target", "release", "horizon-prepare")
    if os.path.exists(path):
        return path
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fetch(PREPARE_URL, path)
    os.chmod(path, 0o755)
    return path


def main():
    sources()
    java()
    binary()
    environment = dict(os.environ)
    environment["JAVA_HOME"] = JDK
    environment["PATH"] = os.path.join(JDK, "bin") + os.pathsep + environment.get("PATH", "")
    os.execvpe(sys.executable,
               [sys.executable, os.path.join(SOURCE, "tools", "prepare_service.py"),
                "--port", PORT, "--cache", CACHE, "--keep-gb", "35"],
               environment)


if __name__ == "__main__":
    main()
