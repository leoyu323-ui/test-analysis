#!/usr/bin/env python3
"""Offline validation for the Antigravity login repair kit."""
from __future__ import annotations

import sys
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
        "Find-LocalProxyUrl",
        "New-LauncherVbs",
        "Get-LoginDiagnosis",
        "AntigravityProxy",
        "HTTP_PROXY",
        "NO_PROXY",
        "ResetSession",
        "DiagnoseOnly",
        "oauth2.googleapis.com",
        "Google.Antigravity",
    ):
        if needle not in ps1:
            fail(f"repair-antigravity.ps1 missing `{needle}`")

    if "repair-antigravity.ps1" not in bat:
        fail("bat does not invoke repair-antigravity.ps1")
    if "PROXY_URL" not in bat:
        fail("bat missing PROXY_URL override")

    for needle in ("HTTP_PROXY", "Antigravity.exe", "LOCALAPPDATA", "NO_PROXY"):
        if needle not in vbs:
            fail(f"start-antigravity.vbs missing `{needle}`")

    if "repair-antigravity.bat" not in md:
        fail("README missing usage for repair-antigravity.bat")
    if "AntigravityProxy" not in md:
        fail("README missing stable launcher directory")

    # Launcher must live outside the install directory so updates do not delete it.
    if "AntigravityProxy" not in ps1:
        fail("repair script does not use a stable launcher directory")

    print("PASS: files present and content checks OK")


if __name__ == "__main__":
    main()
