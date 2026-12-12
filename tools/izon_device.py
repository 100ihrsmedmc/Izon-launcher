#!/usr/bin/env python3
"""Install, run and measure IZON on a physical iPhone or iPad from any host.

Xcode's device window needs macOS. This drives the same device services through
`pymobiledevice3` (USB, Developer Mode, iOS 17+), so a Linux or Windows machine can
install the IPA, launch the app, and record what the device actually presented: the
Core Animation frame rate, GPU samples, the unified log, energy, per-process CPU and
memory, and screenshots. `measure` bundles a session and summarises it.

What stays on macOS: Xcode's GPU frame debugger and the Metal System Trace template.
`measure` says so in its summary instead of pretending the trace exists; the app's own
`MTLCounterSampleBuffer` pass timings cover the GPU question in their place.

    python3 tools/izon_device.py setup
    python3 tools/izon_device.py devices
    python3 tools/izon_device.py install IZON-10.0.4.ipa
    python3 tools/izon_device.py measure --seconds 120 --env HORIZON_PACK_DIAG=1

`pymobiledevice3` resolves from `$PYMOBILEDEVICE3`, else from `PATH`.
"""

import argparse
import json
import os
import shutil
import statistics
import subprocess
import sys
import time
import zipfile
from pathlib import Path

BUNDLE = os.environ.get("IZON_BUNDLE", "dev.neosay.horizon")
udid: str | None = None
open_files: list = []

MAC_ONLY = (
    "Xcode's GPU frame debugger and the Metal System Trace template are macOS only. "
    "This report holds the presented frame rate, GPU samples and the unified log; "
    "the app's own per-pass GPU timings stand in for the trace."
)


def pmd3() -> list[str]:
    exe = os.environ.get("PYMOBILEDEVICE3") or shutil.which("pymobiledevice3")
    if not exe:
        sys.exit(
            "pymobiledevice3 is not installed. Run `python3 tools/izon_device.py setup` "
            "or `pip install pymobiledevice3`."
        )
    return [exe]


def env() -> dict[str, str]:
    out = dict(os.environ)
    if udid:
        out["PYMOBILEDEVICE3_UDID"] = udid
    return out


def run(args: list[str]) -> int:
    return subprocess.call(pmd3() + args, env=env())


def spawn(args: list[str], out: Path) -> subprocess.Popen:
    out.parent.mkdir(parents=True, exist_ok=True)
    handle = out.open("wb")
    open_files.append(handle)
    return subprocess.Popen(
        pmd3() + args, env=env(), stdout=handle, stderr=subprocess.STDOUT
    )


def stop(proc: subprocess.Popen) -> None:
    if proc.poll() is not None:
        return
    proc.terminate()
    try:
        proc.wait(timeout=10)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()


def stream(args: list[str], out: Path, seconds: float) -> int:
    proc = spawn(args, out)
    try:
        proc.wait(timeout=seconds)
    except subprocess.TimeoutExpired:
        stop(proc)
    except KeyboardInterrupt:
        stop(proc)
        raise
    return out.stat().st_size


def ndjson(path: Path) -> list[dict]:
    rows = []
    if not path.exists():
        return rows
    for line in path.read_text(errors="replace").splitlines():
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            rows.append(json.loads(line))
        except json.JSONDecodeError:
            continue
    return rows


def numbers(obj, prefix: str = ""):
    if isinstance(obj, dict):
        for key, value in obj.items():
            yield from numbers(value, f"{prefix}{key}.")
    elif isinstance(obj, list):
        for value in obj:
            yield from numbers(value, prefix)
    elif isinstance(obj, (int, float)) and not isinstance(obj, bool):
        yield prefix.rstrip("."), float(obj)


def series(rows: list[dict], wanted: str) -> list[float]:
    """The values under the first numeric key whose name contains `wanted`."""
    counts: dict[str, int] = {}
    for row in rows:
        for key, _ in numbers(row):
            if wanted in key.rsplit(".", 1)[-1].lower():
                counts[key] = counts.get(key, 0) + 1
    if not counts:
        return []
    key = max(counts, key=counts.get)
    values = []
    for row in rows:
        for name, value in numbers(row):
            if name == key:
                values.append(value)
    return values


def describe(values: list[float]) -> str:
    if not values:
        return "no samples"
    ordered = sorted(values)
    return (
        f"n={len(values)} min={ordered[0]:.2f} p50={statistics.median(ordered):.2f} "
        f"mean={statistics.fmean(ordered):.2f} max={ordered[-1]:.2f}"
    )


def cmd_setup(args) -> int:
    venv = Path(args.venv).expanduser()
    if not venv.exists():
        if subprocess.call([sys.executable, "-m", "venv", str(venv)]) != 0:
            return 1
    pip = venv / ("Scripts" if os.name == "nt" else "bin") / "pip"
    if subprocess.call([str(pip), "install", "-q", "--upgrade", "pymobiledevice3"]) != 0:
        return 1
    exe = venv / ("Scripts" if os.name == "nt" else "bin") / "pymobiledevice3"
    print(f"installed: {exe}")
    print(f"add to the shell, then run `{sys.argv[0]} devices`:")
    print(f'  export PYMOBILEDEVICE3="{exe}"')
    return 0


def cmd_devices(_args) -> int:
    return run(["usbmux", "list"])


def cmd_devmode(args) -> int:
    if args.enable:
        return run(["amfi", "enable-developer-mode"])
    return run(["amfi", "developer-mode-status"])


def cmd_info(args) -> int:
    out = Path(args.out) if args.out else None
    if out:
        out.parent.mkdir(parents=True, exist_ok=True)
        with out.open("wb") as fh:
            return subprocess.call(
                pmd3() + ["developer", "dvt", "device-information"], env=env(), stdout=fh
            )
    return run(["developer", "dvt", "device-information"])


def cmd_install(args) -> int:
    ipa = Path(args.ipa)
    if not ipa.exists():
        sys.exit(f"no such IPA: {ipa}")
    return run(["apps", "install", "--developer", str(ipa)])


def cmd_uninstall(args) -> int:
    return run(["apps", "uninstall", args.bundle])


def cmd_launch(args) -> int:
    argv = ["developer", "dvt", "launch", args.bundle]
    if args.stream:
        argv.append("--stream")
    for item in args.env or []:
        argv += ["--env", item]
    return run(argv)


def cmd_screenshot(args) -> int:
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    return run(["developer", "dvt", "screenshot", args.out])


def _stream_cmd(argv: list[str], args, name: str) -> int:
    out = Path(args.out)
    size = stream(argv, out, args.seconds)
    print(f"{name}: {size} bytes -> {out}")
    return 0


def cmd_log(args) -> int:
    argv = ["developer", "dvt", "oslog", "--format", "json"]
    if args.pid:
        argv += ["--pid", str(args.pid)]
    return _stream_cmd(argv, args, "log")


def cmd_fps(args) -> int:
    return _stream_cmd(["developer", "dvt", "fps"], args, "fps")


def cmd_gpu(args) -> int:
    return _stream_cmd(["developer", "dvt", "graphics"], args, "gpu")


def cmd_sysmon(args) -> int:
    return _stream_cmd(["developer", "dvt", "sysmon"], args, "sysmon")


def cmd_measure(args) -> int:
    out = Path(args.out or time.strftime("izon-measure-%Y%m%d-%H%M%S"))
    out.mkdir(parents=True, exist_ok=True)
    seconds = args.seconds

    print(f"report: {out}")
    print("device information...")
    with (out / "device.json").open("wb") as fh:
        subprocess.call(
            pmd3() + ["developer", "dvt", "device-information"], env=env(), stdout=fh
        )
    run(["developer", "dvt", "screenshot", str(out / "before.png")])

    if not args.no_launch:
        print(f"launching {args.bundle}...")
        run(["developer", "dvt", "launch", args.bundle])
        time.sleep(args.warmup)

    print(f"recording for {seconds:.0f}s (log, fps, gpu, sysmon)...")
    procs = [
        (spawn(["developer", "dvt", "oslog", "--format", "json"], out / "log.ndjson"), "log"),
        (spawn(["developer", "dvt", "fps"], out / "fps.ndjson"), "fps"),
        (spawn(["developer", "dvt", "graphics"], out / "gpu.ndjson"), "gpu"),
        (spawn(["developer", "dvt", "sysmon"], out / "sysmon.ndjson"), "sysmon"),
    ]
    try:
        time.sleep(seconds)
    finally:
        for proc, _ in procs:
            stop(proc)
    for proc, name in procs:
        path = out / f"{name}.ndjson"
        print(f"  {name}: {path.stat().st_size if path.exists() else 0} bytes")

    run(["developer", "dvt", "screenshot", str(out / "after.png")])

    fps = series(ndjson(out / "fps.ndjson"), "fps")
    gpu = series(ndjson(out / "gpu.ndjson"), "utilization")
    summary = {
        "bundle": args.bundle,
        "seconds": seconds,
        "fps": describe(fps),
        "fps_samples": len(fps),
        "gpu": describe(gpu),
        "gpu_samples": len(ndjson(out / "gpu.ndjson")),
        "log_lines": len(ndjson(out / "log.ndjson")),
        "mac_only": MAC_ONLY,
    }
    (out / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")

    lines = [
        f"# IZON device report: {out.name}",
        "",
        f"- bundle: `{args.bundle}`",
        f"- recorded: {seconds:.0f}s",
        f"- presented frame rate: {summary['fps']} ({summary['fps_samples']} samples)",
        f"- GPU: {summary['gpu']} ({summary['gpu_samples']} samples)",
        f"- log lines: {summary['log_lines']}",
        "",
        f"Not recorded: {MAC_ONLY}",
        "",
        "Raw: `device.json`, `fps.ndjson`, `gpu.ndjson`, `sysmon.ndjson`, `log.ndjson`, "
        "`before.png`, `after.png`.",
        "",
    ]
    (out / "summary.md").write_text("\n".join(lines))

    archive = out.with_suffix(".zip")
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as bundle:
        for path in sorted(out.iterdir()):
            bundle.write(path, path.name)
    print(f"archive: {archive} ({archive.stat().st_size} bytes)")
    print(f"  presented frame rate: {summary['fps']}")
    print(f"  GPU: {summary['gpu']}")
    print(f"  {MAC_ONLY}")
    return 0


def main() -> int:
    global udid
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--udid", help="device to target (default: the first USB device)")
    parser.add_argument("--bundle", default=BUNDLE, help=f"app bundle id (default: {BUNDLE})")
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("setup", help="create a venv and install pymobiledevice3")
    p.add_argument("--venv", default="~/.izon-device")
    p.set_defaults(func=cmd_setup)

    sub.add_parser("devices", help="list devices known to usbmuxd").set_defaults(
        func=cmd_devices
    )

    p = sub.add_parser("devmode", help="Developer Mode status, or --enable")
    p.add_argument("--enable", action="store_true")
    p.set_defaults(func=cmd_devmode)

    p = sub.add_parser("info", help="hardware and OS information as JSON")
    p.add_argument("--out")
    p.set_defaults(func=cmd_info)

    p = sub.add_parser("install", help="install a signed IPA")
    p.add_argument("ipa")
    p.set_defaults(func=cmd_install)

    p = sub.add_parser("uninstall", help="remove the app and its data")
    p.set_defaults(func=cmd_uninstall)

    p = sub.add_parser("launch", help="launch the app")
    p.add_argument("--stream", action="store_true", help="print stdout/stderr until Ctrl+C")
    p.add_argument("--env", action="append", metavar="KEY=VALUE")
    p.set_defaults(func=cmd_launch)

    p = sub.add_parser("screenshot", help="save the screen as PNG")
    p.add_argument("out")
    p.set_defaults(func=cmd_screenshot)

    for name, func, help_text in (
        ("log", cmd_log, "stream the unified log"),
        ("fps", cmd_fps, "stream the presented frame rate"),
        ("gpu", cmd_gpu, "stream GPU samples"),
        ("sysmon", cmd_sysmon, "stream CPU and memory samples"),
    ):
        p = sub.add_parser(name, help=help_text)
        p.add_argument("--seconds", type=float, default=60)
        p.add_argument("--out", default=f"{name}.ndjson")
        if name == "log":
            p.add_argument("--pid", type=int)
        p.set_defaults(func=func)

    p = sub.add_parser("measure", help="record a session and write a summary and a zip")
    p.add_argument("--seconds", type=float, default=60)
    p.add_argument("--warmup", type=float, default=8.0)
    p.add_argument("--out")
    p.add_argument("--no-launch", action="store_true")
    p.set_defaults(func=cmd_measure)

    args = parser.parse_args()
    udid = args.udid
    try:
        return args.func(args)
    finally:
        for handle in open_files:
            handle.close()


if __name__ == "__main__":
    sys.exit(main())
