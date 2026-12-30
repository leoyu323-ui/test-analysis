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

    if ":::BEGIN:::" not in bat or ":::END:::" not in bat:
        fail("bat is missing the embedded repair script")
    if "PROXY_URL" not in bat:
        fail("bat missing PROXY_URL override")

    import base64
    import re

    start = bat.rfind(":::BEGIN:::")
    end = bat.rfind(":::END:::")
    if start < 0 or end <= start:
        fail("bat payload markers are malformed")
    packed = base64.b64decode(re.sub(r"\s+", "", bat[start + len(":::BEGIN:::") : end]))
    if packed != repair_ps1.read_bytes():
        fail("embedded bat payload does not match repair-antigravity.ps1")

    for needle in ("HTTP_PROXY", "Antigravity.exe", "LOCALAPPDATA", "NO_PROXY"):
        if needle not in vbs:
            fail(f"start-antigravity.vbs missing `{needle}`")

    if "repair-antigravity.bat" not in md:
        fail("README missing usage for repair-antigravity.bat")
    if "只需要一个文件" not in md:
        fail("README should tell the user to download one file")
    if "AntigravityProxy" not in md:
        fail("README missing stable launcher directory")

    # Launcher must live outside the install directory so updates do not delete it.
    if "AntigravityProxy" not in ps1:
        fail("repair script does not use a stable launcher directory")

    print("PASS: files present and content checks OK")


if __name__ == "__main__":
    main()
