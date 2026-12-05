#!/usr/bin/env python3
"""Static validator for the Aether repository.

Checks:
1. JSON validity for version.json and announcements.json.
2. Consistency between version.json and main.lua (REV / BUILD).
3. Manifest completeness (no missing/duplicate entries, no orphaned hub files, A.stage -> PLAN).
4. Luau/Lua lexical & block-balance checks across all .lua files.
5. Emulator inline JS syntax validation via node --check.
6. Cross-reference integrity across widgets, keybinds, help entries, commands, and global leaks.
"""

from __future__ import annotations

import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def check_json() -> list[str]:
    errors: list[str] = []
    for name in ("version.json", "announcements.json"):
        p = ROOT / name
        if not p.exists():
            errors.append(f"Missing {name}")
            continue
        try:
            json.loads(p.read_text(encoding="utf-8"))
        except Exception as exc:
            errors.append(f"Invalid JSON in {name}: {exc}")
    return errors


def check_manifest() -> list[str]:
    errors: list[str] = []
    main_lua = (ROOT / "main.lua").read_text(encoding="utf-8")
    ver = json.loads((ROOT / "version.json").read_text(encoding="utf-8"))

    m_build = re.search(r'local\s+BUILD\s*=\s*"([^"]+)"', main_lua)
    m_rev = re.search(r"local\s+REV\s*=\s*(\d+)", main_lua)
    if not m_build or m_build.group(1) != ver.get("build"):
        errors.append(
            f"BUILD mismatch: main.lua={m_build.group(1) if m_build else None} vs version.json={ver.get('build')}"
        )
    if not m_rev or int(m_rev.group(1)) != ver.get("rev"):
        errors.append(
            f"REV mismatch: main.lua={m_rev.group(1) if m_rev else None} vs version.json={ver.get('rev')}"
        )

    files_block = re.search(r"local\s+FILES\s*=\s*\{(.*?)\n\}", main_lua, re.DOTALL)
    if not files_block:
        errors.append("Could not find FILES table in main.lua")
        return errors

    manifest_set: set[str] = set()
    for rel in re.findall(r'\{\s*"([^"]+\.lua)"', files_block.group(1)):
        if rel in manifest_set:
            errors.append(f"Duplicate manifest entry: {rel}")
        manifest_set.add(rel)
        if not (ROOT / rel).is_file():
            errors.append(f"Missing manifest file: {rel}")

    for folder in ("core", "modules", "pages", "tail"):
        for fp in sorted((ROOT / folder).glob("*.lua")):
            rel = fp.relative_to(ROOT).as_posix()
            if rel not in manifest_set:
                errors.append(f"Orphaned file not in main.lua FILES: {rel}")

    plan_block = re.search(r"local\s+PLAN\s*=\s*\{(.*?)\n\}", main_lua, re.DOTALL)
    if plan_block:
        plan_stages = set(re.findall(r'\{\s*"([^"]+)"\s*,', plan_block.group(1)))
        for rel in manifest_set:
            fp = ROOT / rel
            if fp.is_file():
                text = fp.read_text(encoding="utf-8", errors="replace")
                for stage_name in re.findall(r'A\.stage\(\s*"([^"]+)"\s*\)', text):
                    if stage_name not in plan_stages:
                        errors.append(f"{rel}: A.stage({stage_name!r}) missing from main.lua PLAN")
    return errors


def check_emulator() -> tuple[list[str], int]:
    errors: list[str] = []
    emu = ROOT / "emulator" / "index.html"
    if not emu.is_file():
        return errors, 0
    node = shutil.which("node")
    if not node:
        return errors, 0
    html = emu.read_text(encoding="utf-8")
    scripts = re.findall(r"<script[^>]*>(.*?)</script>", html, re.DOTALL)
    for idx, script in enumerate(scripts):
        with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False, encoding="utf-8") as f:
            f.write(script)
            tmp = Path(f.name)
        try:
            res = subprocess.run([node, "--check", str(tmp)], capture_output=True, text=True)
            if res.returncode != 0:
                errors.append(f"emulator/index.html <script> #{idx + 1}: {res.stderr.strip()}")
        finally:
            tmp.unlink(missing_ok=True)
    return errors, len(scripts)


def check_cross_refs() -> list[str]:
    """Verify widget names, keybinds, help entries, commands, and no global function leaks."""
    errors: list[str] = []
    widgets: set[str] = set()
    keybinds: set[str] = set()

    hub_lua = (
        list((ROOT / "core").glob("*.lua"))
        + list((ROOT / "modules").glob("*.lua"))
        + list((ROOT / "pages").glob("*.lua"))
        + list((ROOT / "tail").glob("*.lua"))
    )
    for p in hub_lua:
        txt = p.read_text(encoding="utf-8", errors="replace")
        for m in re.finditer(r'(?:A\.)?(?:toggle|slider|dropdown|input|button|colorPicker)\(\s*[^,]+,\s*"([^"]+)"', txt):
            widgets.add(m.group(1))
        for m in re.finditer(r'A\.keybind\(\s*[^,]+,\s*"([^"]+)"', txt):
            keybinds.add(m.group(1))
        for idx, line in enumerate(txt.splitlines(), start=1):
            m_glob = re.match(r'^function\s+([A-Za-z_]\w*)\s*\(', line)
            if m_glob:
                errors.append(f"{p.relative_to(ROOT)}:{idx}: accidental global function {m_glob.group(1)}()")

    for rel in ("tail/commands.lua", "tail/keybinds.lua"):
        p = ROOT / rel
        if p.is_file():
            txt = p.read_text(encoding="utf-8", errors="replace")
            for m in re.finditer(r'(?:flip|setRow)\(\s*"([^"]+)"', txt):
                name = m.group(1)
                if name not in widgets:
                    errors.append(f"{rel}: target widget {name!r} not found in UI definitions")

    for rel in ("core/widgets.lua", "tail/keybinds.lua"):
        p = ROOT / rel
        if p.is_file():
            txt = p.read_text(encoding="utf-8", errors="replace")
            for m in re.finditer(r'KB\.binds\[\s*"([^"]+)"\s*\]\s*=\s*"([^"]+)"', txt):
                mod, bind = m.group(1), m.group(2)
                if mod not in widgets:
                    errors.append(f"{rel}: KB.binds key {mod!r} not found in widgets")
                if bind not in keybinds:
                    errors.append(f"{rel}: KB.binds target {bind!r} not found in A.keybind")

    wpath = ROOT / "core" / "widgets.lua"
    if wpath.is_file():
        wtxt = wpath.read_text(encoding="utf-8", errors="replace")
        m_idx = re.search(r"for i, n in ipairs\(\{(.*?)\}\)", wtxt, re.DOTALL)
        if m_idx:
            for mod in re.findall(r'"([^"]+)"', m_idx.group(1)):
                if mod not in widgets:
                    errors.append(f"core/widgets.lua: KB.index entry {mod!r} not found in widgets")

    hpath = ROOT / "tail" / "help.lua"
    if hpath.is_file():
        htxt = hpath.read_text(encoding="utf-8", errors="replace")
        m_ent = re.search(r"local ENTRIES = \{(.*?)\n\}", htxt, re.DOTALL)
        if m_ent:
            for name in re.findall(r'\["([^"]+)"\]\s*=', m_ent.group(1)):
                if name not in widgets:
                    errors.append(f"tail/help.lua: ENTRIES key {name!r} not found in widgets")

    cpath = ROOT / "tail" / "commands.lua"
    if cpath.is_file():
        ctxt = cpath.read_text(encoding="utf-8", errors="replace")
        seen_cmds: set[str] = set()
        for m in re.finditer(r'\bdef\(\s*"([^"]+)"', ctxt):
            cname = m.group(1)
            if cname in seen_cmds:
                errors.append(f"tail/commands.lua: duplicate command def {cname!r}")
            seen_cmds.add(cname)

    return errors


def strip_lua_comments_and_strings(src: str) -> tuple[str, list[str]]:
    """Replace strings and comments with spaces while preserving line numbers."""
    errors: list[str] = []
    out: list[str] = []
    i = 0
    n = len(src)
    line = 1

    while i < n:
        ch = src[i]
        if ch == "\n":
            line += 1
            out.append("\n")
            i += 1
            continue

        # Long comment --[=[ ... ]=]
        if src.startswith("--[", i):
            eq_end = i + 3
            while eq_end < n and src[eq_end] == "=":
                eq_end += 1
            if eq_end < n and src[eq_end] == "[":
                close_tag = "]" + ("=" * (eq_end - (i + 3))) + "]"
                end_idx = src.find(close_tag, eq_end + 1)
                if end_idx == -1:
                    errors.append(f"Unclosed long comment at line {line}")
                    break
                segment = src[i : end_idx + len(close_tag)]
                line += segment.count("\n")
                out.append("\n" * segment.count("\n"))
                i = end_idx + len(close_tag)
                continue

        # Line comment --
        if src.startswith("--", i):
            nl = src.find("\n", i)
            if nl == -1:
                break
            i = nl
            continue

        # Long string [=[ ... ]=]
        if ch == "[":
            eq_end = i + 1
            while eq_end < n and src[eq_end] == "=":
                eq_end += 1
            if eq_end < n and src[eq_end] == "[":
                close_tag = "]" + ("=" * (eq_end - (i + 1))) + "]"
                end_idx = src.find(close_tag, eq_end + 1)
                if end_idx == -1:
                    errors.append(f"Unclosed long string at line {line}")
                    break
                segment = src[i : end_idx + len(close_tag)]
                line += segment.count("\n")
                out.append(" " + ("\n" * segment.count("\n")) + " ")
                i = end_idx + len(close_tag)
                continue

        # Quoted or backtick string
        if ch in ('"', "'", "`"):
            quote = ch
            start_line = line
            i += 1
            closed = False
            while i < n:
                c = src[i]
                if c == "\\":
                    if i + 1 < n and src[i + 1] == "\n":
                        line += 1
                    i += 2
                    continue
                if c == "\n" and quote != "`":
                    break
                if c == "\n":
                    line += 1
                if c == quote:
                    closed = True
                    i += 1
                    break
                i += 1
            if not closed:
                errors.append(f"Unclosed {quote} string at line {start_line}")
                break
            out.append(" _STR_ ")
            continue

        out.append(ch)
        i += 1

    return "".join(out), errors


def check_lua_file(path: Path) -> list[str]:
    src = path.read_text(encoding="utf-8", errors="replace")
    cleaned, errors = strip_lua_comments_and_strings(src)
    if errors:
        return [f"{path.relative_to(ROOT)}: {e}" for e in errors]

    # Delimiter balance
    pairs = {"(": ")", "[": "]", "{": "}"}
    closing = {")": "(", "]": "[", "}": "{"}
    stack: list[tuple[str, int]] = []
    line = 1
    for ch in cleaned:
        if ch == "\n":
            line += 1
        elif ch in pairs:
            stack.append((ch, line))
        elif ch in closing:
            if not stack or stack[-1][0] != closing[ch]:
                errors.append(f"{path.relative_to(ROOT)}: unmatched '{ch}' at line {line}")
            else:
                stack.pop()
    for ch, ln in stack:
        errors.append(f"{path.relative_to(ROOT)}: unclosed '{ch}' from line {ln}")

    # Keyword block balance (ignoring table-field keys like .end or end =)
    block_stack: list[tuple[str, int]] = []
    for idx, raw_line in enumerate(cleaned.splitlines(), start=1):
        tokens = re.finditer(r"(?<![.:])\b(function|do|then|repeat|elseif|end|until)\b", raw_line)
        for m in tokens:
            kw = m.group(1)
            after = raw_line[m.end() :].lstrip()
            if after.startswith("=") and kw != "function":
                continue
            if kw in ("function", "do", "repeat"):
                block_stack.append((kw, idx))
            elif kw == "then":
                if block_stack and block_stack[-1][0] == "elseif":
                    block_stack.pop()
                else:
                    block_stack.append(("if/then", idx))
            elif kw == "elseif":
                block_stack.append(("elseif", idx))
            elif kw == "end":
                if not block_stack:
                    errors.append(f"{path.relative_to(ROOT)}: unexpected 'end' at line {idx}")
                else:
                    top, _ = block_stack[-1]
                    if top == "repeat":
                        errors.append(f"{path.relative_to(ROOT)}: 'repeat' closed by 'end' at line {idx}")
                    block_stack.pop()
            elif kw == "until":
                if not block_stack or block_stack[-1][0] != "repeat":
                    errors.append(f"{path.relative_to(ROOT)}: unexpected 'until' at line {idx}")
                else:
                    block_stack.pop()

    for kw, ln in block_stack:
        errors.append(f"{path.relative_to(ROOT)}: unclosed '{kw}' from line {ln}")

    return errors


def main() -> int:
    errors: list[str] = []
    errors.extend(check_json())
    errors.extend(check_manifest())

    lua_files = sorted(ROOT.rglob("*.lua"))
    for p in lua_files:
        errors.extend(check_lua_file(p))

    emu_errors, emu_scripts = check_emulator()
    errors.extend(emu_errors)
    errors.extend(check_cross_refs())

    if errors:
        print(f"FAILED ({len(errors)} issue(s)):")
        for e in errors:
            print("  -", e)
        return 1

    print(f"OK: {len(lua_files)} Lua files, {emu_scripts} emulator script(s), manifest, and JSON configs validated.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
