#!/usr/bin/env python3
"""Classify the shader-pack constructs that can paint a black polygon in Horizon.

The probe reads a pack (zip or directory) and reports, per program:

* whether the vertex stage hides its geometry (`gl_Position = vec4(-1)`,
  `vec4(-1.0 / 0.0)`, ...), a pattern that relies on the driver clipping it;
* whether the fragment stage writes opaque or transparent black;
* uses of `dh*` / `vx*` uniforms outside a `DISTANT_HORIZONS` / `VOXY` guard:
  Horizon provides neither, so such a use reads zero;
* the pack's `shaders.properties` switches that change the draw path
  (`clouds=off`, `blend.<program>`, `alphaTest.<program>`, colortex clears)
  and its `dimension.properties` folder mapping.

It is a diagnostic: it changes nothing, and its report is JSON so a device run
can be diffed against a desktop Iris run of the same pack.
"""

from __future__ import annotations

import json
import re
import sys
import zipfile
from pathlib import Path

# Horizon's `Macros::standard` (crates/horizon-shaders/src/macros.rs): 26.3.
BASE_MACROS = {"MC_VERSION": "260300"}

PROGRAM_RE = re.compile(r"^([A-Za-z0-9_]+)\.(vsh|fsh|gsh|glsl|csh)$")
DEFINE_RE = re.compile(r"^\s*#\s*define\s+([A-Za-z_]\w*)(?:\s+(.*))?$")
IF_RE = re.compile(r"^\s*#\s*(ifdef|ifndef|if|elif|else|endif)\b(.*)$")
INCLUDE_RE = re.compile(r'^\s*#\s*include\s+"([^"]+)"')
UNIFORM_USE_RE = re.compile(r"\b((?:dh|vx)[A-Z]\w*)\b")
GEOMETRY_HIDE_RE = re.compile(
    r"gl_Position\s*=\s*vec4\s*\(\s*(-?\s*1(?:\.0*)?\s*/\s*0(?:\.0*)?|-\s*1(?:\.0*)?)"
)
INF_VERTEX_RE = re.compile(r"gl_Position\s*=\s*vec4\s*\([^;]*/\s*0(?:\.0*)?")
BLACK_WRITE_RE = re.compile(
    r"(?:gl_FragData\s*\[\s*\d+\s*\]|gl_FragColor|Color)\s*=\s*vec4\s*\(\s*0(?:\.0*)?\s*(?:,\s*0(?:\.0*)?\s*){2,3}\)"
)
GUARD_WORDS = ("DISTANT_HORIZONS", "VOXY")
DECL_RE = re.compile(r"^\s*(?:layout\s*\([^)]*\)\s*)?uniform\b")


def read_pack(path: Path) -> dict[str, str]:
    """The pack's `shaders/` files, keyed by their path inside it."""
    if path.is_dir():
        root = path / "shaders" if (path / "shaders").is_dir() else path
        return {
            str(p.relative_to(root)): p.read_text(errors="ignore")
            for p in sorted(root.rglob("*"))
            if p.is_file()
        }
    files: dict[str, str] = {}
    with zipfile.ZipFile(path) as z:
        for name in z.namelist():
            if name.endswith("/"):
                continue
            rel = name[len("shaders/") :] if name.startswith("shaders/") else name
            files[rel] = z.read(name).decode("utf-8", "ignore")
    return files


def _strip_comments(text: str) -> str:
    """Remove comments while keeping line structure and newlines."""
    out = []
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif c == "/" and i + 1 < n and text[i + 1] == "*":
            j = text.find("*/", i + 2)
            block = text[i : (n if j < 0 else j + 2)]
            out.append("\n" * block.count("\n"))
            i = n if j < 0 else j + 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def _eval(expr: str, macros: dict[str, str]) -> bool | None:
    """`defined(X)` / `!` / `&&` / `||` over macro names; None when unknown."""
    tokens = re.findall(
        r"defined\s*\(\s*[A-Za-z_]\w*\s*\)|defined\s+[A-Za-z_]\w*|[A-Za-z_]\w*|\d+|[!()]|&&|\|\||==|!=|<|>|<=|>=",
        expr,
    )
    pos = 0

    def peek() -> str | None:
        return tokens[pos] if pos < len(tokens) else None

    def take() -> str:
        nonlocal pos
        t = tokens[pos]
        pos += 1
        return t

    def primary() -> bool | None:
        t = peek()
        if t is None:
            return None
        if t == "!":
            take()
            v = primary()
            return None if v is None else not v
        if t == "(":
            take()
            v = or_expr()
            if peek() == ")":
                take()
            return v
        if t.startswith("defined"):
            take()
            name = re.sub(r"^defined\s*\(?\s*|\s*\)?$", "", t)
            return name in macros
        if re.fullmatch(r"\d+", t):
            return int(take()) != 0
        if re.fullmatch(r"[A-Za-z_]\w*", t):
            name = take()
            if name in ("true", "TRUE"):
                return True
            if name in ("false", "FALSE"):
                return False
            return None if name not in macros else macros[name].strip() not in ("", "0")
        return None

    def not_expr() -> bool | None:
        return primary()

    def and_expr() -> bool | None:
        v = not_expr()
        while peek() == "&&":
            take()
            r = not_expr()
            v = None if v is None or r is None else (v and r)
        return v

    def or_expr() -> bool | None:
        v = and_expr()
        while peek() == "||":
            take()
            r = and_expr()
            v = None if v is None or r is None else (v or r)
        return v

    return or_expr()


def _guard_label(text: str) -> tuple[str, bool] | None:
    """`(macro, positive)` for a condition that names a feature guard.

    `#ifdef X` and `#if defined(X)` are positive; `#ifndef X` and
    `#if !defined(X)` are negative. Anything else has no label.
    """
    m = re.match(r"^\s*#\s*(ifdef|ifndef|if|elif)\b(.*)$", text)
    if not m:
        return None
    kind, expr = m.group(1), m.group(2)
    name = next((w for w in GUARD_WORDS if re.search(rf"\b{w}\b", expr)), None)
    if name is None:
        return None
    negative = kind == "ifndef" or "!defined" in expr or "! defined" in expr
    return (name, not negative)


def expand(
    files: dict[str, str],
    name: str,
    macros: dict[str, str],
    stack: tuple[str, ...] = (),
    depth: int = 0,
) -> list[tuple[str, tuple[tuple[str, bool], ...], bool]]:
    """`(line, guard labels, active)` for one stage file, includes followed.

    A label says the line sits under `#ifdef DISTANT_HORIZONS`/`VOXY` (positive)
    or under its `#ifndef`/`#else` (negative). Unknown conditions count as
    active: the probe reports more, never less.
    """
    if depth > 16 or name in stack or name not in files:
        return []
    text = _strip_comments(files[name])
    out: list[tuple[str, tuple[tuple[str, bool], ...], bool]] = []
    # (parent_active, this_branch_active, any_branch_taken, label)
    cond: list[tuple[bool, bool, bool, tuple[str, bool] | None]] = []

    def active() -> bool:
        return all(c[1] for c in cond)

    def guards() -> tuple[tuple[str, bool], ...]:
        return tuple(c[3] for c in cond if c[3] is not None)

    for raw in text.splitlines():
        m_if = IF_RE.match(raw)
        if m_if:
            kind, rest = m_if.group(1), m_if.group(2).strip()
            if kind == "endif":
                if cond:
                    cond.pop()
            elif kind == "else":
                if cond:
                    parent, _, taken, label = cond[-1]
                    flipped = None if label is None else (label[0], not label[1])
                    cond[-1] = (parent, parent and not taken, True, flipped)
            elif kind == "elif":
                if cond:
                    parent, _, taken, _ = cond[-1]
                    v = _eval(rest, macros)
                    on = parent and not taken and (v is not False)
                    cond[-1] = (parent, on, taken or on, _guard_label(f"#if {rest}"))
            else:
                parent = active()
                if kind == "ifdef":
                    on = parent and rest.split()[0] in macros if rest else False
                elif kind == "ifndef":
                    on = parent and rest.split()[0] not in macros if rest else False
                else:
                    v = _eval(rest, macros)
                    on = parent and (v is not False)
                cond.append((parent, on, on, _guard_label(raw)))
            continue
        m_inc = INCLUDE_RE.match(raw)
        if m_inc:
            target = m_inc.group(1)
            base = "" if target.startswith("/") else str(Path(name).parent)
            target = target.lstrip("/")
            relative = str((Path(base) / target)) if base and base != "." else target
            # Iris resolves a quoted include from the including file; packs also
            # write root-relative paths, so fall back to the pack root.
            inc = relative if relative in files else target
            if inc in files:
                # Includes inherit the stage's macros, plus what the stage defined.
                out.extend(expand(files, inc, macros, stack + (name,), depth + 1))
            continue
        on = active()
        m_def = DEFINE_RE.match(raw)
        if m_def and on:
            macros[m_def.group(1)] = (m_def.group(2) or "").strip()
        # Inactive branches are kept too: a `dh*`/`vx*` use there is guarded by
        # the branch's own condition, and the report says so.
        out.append((raw, guards(), on))
    return out


def _line_uses(code, names: set[str]):
    guarded, unguarded, lines = set(), set(), []
    for line, labels, _ in code:
        if DECL_RE.match(line):
            continue
        for use in UNIFORM_USE_RE.findall(line):
            if use not in names:
                continue
            if any(positive for _, positive in labels):
                guarded.add(use)
            else:
                unguarded.add(use)
                lines.append(line.strip()[:160])
    return sorted(guarded), sorted(unguarded), lines[:5]


def _stage(files: dict[str, str], program: str, ext: str) -> str | None:
    if f"{program}.{ext}" in files:
        return f"{program}.{ext}"
    return None


def _properties(files: dict[str, str]) -> dict[str, str]:
    text = files.get("shaders.properties", "")
    props = {}
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        props[k.strip()] = v.strip()
    return props


def _properties_defines(files: dict[str, str]) -> dict[str, str]:
    macros = {}
    for raw in files.get("shaders.properties", "").splitlines():
        line = raw.strip()
        if line.startswith("#define ") or line.startswith("#undef "):
            parts = line.split()
            if parts[0] == "#define" and len(parts) >= 2:
                macros[parts[1]] = parts[2] if len(parts) > 2 else ""
            elif parts[0] == "#undef" and len(parts) >= 2:
                macros.pop(parts[1], None)
    return macros


def _dimension_folders(files: dict[str, str]) -> dict[str, str]:
    text = files.get("dimension.properties", "")
    mapping = {}
    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith("dimension.") and "=" in line:
            k, v = line.split("=", 1)
            mapping[k[len("dimension.") :].strip()] = v.strip()
    return mapping


def _overworld_folder(files: dict[str, str]) -> str:
    mapping = _dimension_folders(files)
    for folder, names in mapping.items():
        if "minecraft:overworld" in names.split() or "overworld" in names.split():
            return folder
    for folder in ("world0", "world1", "world-1"):
        if any(k.startswith(folder + "/") for k in files):
            # Legacy Iris: the overworld is the root folder.
            return ""
    return ""


def _resolve(files: dict[str, str], folder: str, program: str, ext: str) -> str | None:
    if folder:
        name = f"{folder}/{program}.{ext}"
        if name in files:
            return name
    return _stage(files, program, ext)


def report(files: dict[str, str]) -> dict:
    props = _properties(files)
    macros = dict(BASE_MACROS)
    macros.update(_properties_defines(files))
    folder = _overworld_folder(files)
    programs = sorted(
        {
            m.group(1)
            for name in files
            for m in [PROGRAM_RE.match(Path(name).name)]
            if m
        }
    )
    names = {
        m.group(1)
        for text in files.values()
        for m in re.finditer(r"^\s*uniform\s+(?:lowp |mediump |highp )?\w+\s+((?:dh|vx)[A-Za-z0-9_]*)\s*;", text, re.M)
    }
    stages: dict[str, dict] = {}
    for program in programs:
        info: dict = {}
        for ext in ("vsh", "fsh"):
            path = _resolve(files, folder, program, ext)
            if path is None:
                continue
            local = dict(macros)
            code = expand(files, path, local)
            text = "\n".join(line for line, _, on in code if on)
            guarded, unguarded, lines = _line_uses(code, names)
            info[ext] = {
                "path": path,
                "hides_geometry": bool(GEOMETRY_HIDE_RE.search(text)),
                "inf_vertices": bool(INF_VERTEX_RE.search(text)),
                "writes_black": bool(BLACK_WRITE_RE.search(text)),
                "dh_vx_guarded": guarded,
                "dh_vx_unguarded": unguarded,
                "dh_vx_unguarded_lines": lines,
                "length": len(text),
            }
        if info:
            stages[program] = info
    sky = stages.get("gbuffers_skybasic", {})
    notes = []
    if sky.get("vsh", {}).get("hides_geometry"):
        notes.append(
            "gbuffers_skybasic hides its geometry in the vertex stage; the pack "
            "expects the driver to clip it, and any sky it wants is drawn later"
        )
    if sky.get("fsh", {}).get("writes_black"):
        notes.append(
            "gbuffers_skybasic writes black; Horizon draws this program over the "
            "whole sphere (the enclosing cube), not vanilla's upper disc"
        )
    for program, info in stages.items():
        for ext, s in info.items():
            if s["dh_vx_unguarded"]:
                notes.append(
                    f"{program}.{ext} reads {', '.join(s['dh_vx_unguarded'])} outside a "
                    "DISTANT_HORIZONS/VOXY guard; Horizon does not provide them (they are zero)"
                )
    return {
        "programs": programs,
        "overworld_folder": folder,
        "dimension_folders": _dimension_folders(files),
        "properties": {
            k: props[k]
            for k in sorted(props)
            if k.startswith(("clouds", "blend.", "alphaTest.", "colortex", "size.", "flip."))
        },
        "properties_defines": sorted(_properties_defines(files)),
        "stages": stages,
        "notes": notes,
    }


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print(f"usage: {Path(argv[0]).name} <pack.zip|pack-dir> [--pretty]", file=sys.stderr)
        return 2
    result = report(read_pack(Path(argv[1])))
    json.dump(result, sys.stdout, indent=2 if "--pretty" in argv else None, sort_keys=True)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
