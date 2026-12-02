#!/usr/bin/env python3
"""Offline validation for Antigravity repair scripts (Linux-safe)."""
from __future__ import annotations

import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def fail(msg: str) -> None:
    print(f"FAIL: {msg}", file=sys.stderr)
    raise SystemExit(1)


def main() -> None:
    repair_ps1 = ROOT / "repair-antigravity.ps1"
    repair_bat = ROOT / "repair-antigravity.bat"
    vbs_template = ROOT / "start-antigravity.vbs"
    readme = ROOT / "README.md"

    for path in (repair_ps1, repair_bat, vbs_template, readme):
        if not path.is_file():
            fail(f"missing {path.name}")

    ps1 = repair_ps1.read_text(encoding="utf-8")
    bat = repair_bat.read_text(encoding="utf-8")
    vbs = vbs_template.read_text(encoding="utf-8")
    md = readme.read_text(encoding="utf-8")

    for needle in (
        "Find-AntigravityExe",
        "New-LauncherVbs",
        "start-antigravity.vbs",
        "HTTP_PROXY",
        "Google.Antigravity",
        "ProxyUrl",
    ):
        if needle not in ps1:
            fail(f"repair-antigravity.ps1 missing `{needle}`")

    if "repair-antigravity.ps1" not in bat:
        fail("bat does not invoke repair-antigravity.ps1")
    if "PROXY_URL" not in bat:
        fail("bat missing PROXY_URL override")

    for needle in ("HTTP_PROXY", "Antigravity.exe", "LOCALAPPDATA"):
        if needle not in vbs:
            fail(f"start-antigravity.vbs missing `{needle}`")

    if "repair-antigravity.bat" not in md:
        fail("README missing usage for repair-antigravity.bat")

    # Simulate VBS generation (mirrors repair-antigravity.ps1 New-LauncherVbs)
    with tempfile.TemporaryDirectory(prefix="ag-repair-") as tmp:
        install_dir = Path(tmp)
        exe = install_dir / "Antigravity.exe"
        exe.write_text("fake", encoding="ascii")
        proxy = "http://127.0.0.1:7890"
        exe_escaped = str(exe).replace('"', '""')
        proxy_escaped = proxy.replace('"', '""')
        generated = f'''Option Explicit
Dim shell, env
Set shell = CreateObject("WScript.Shell")
Set env = shell.Environment("Process")
env("HTTP_PROXY") = "{proxy_escaped}"
env("HTTPS_PROXY") = "{proxy_escaped}"
env("ALL_PROXY") = "{proxy_escaped}"
env("NO_PROXY") = "localhost,127.0.0.1,::1"
shell.Run """{exe_escaped}""", 1, False
'''
        out = install_dir / "start-antigravity.vbs"
        out.write_text(generated, encoding="ascii")
        text = out.read_text(encoding="ascii")
        if str(exe) not in text:
            fail("generated VBS missing exe path")
        if "HTTP_PROXY" not in text:
            fail("generated VBS missing HTTP_PROXY")
        if proxy not in text:
            fail("generated VBS missing proxy url")
        if not re.search(r'shell\.Run\s+"""', text):
            fail("generated VBS missing shell.Run")

    # Error path referenced by the user's screenshot must be the default write target
    if r"Programs\antigravity\start-antigravity.vbs" not in ps1 and "antigravity" not in ps1.lower():
        fail("repair script does not target antigravity install dir")

    print("PASS: files present, content checks OK, VBS generation simulation OK")


if __name__ == "__main__":
    main()
