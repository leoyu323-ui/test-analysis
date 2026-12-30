#!/usr/bin/env python3
"""Pack repair-antigravity.ps1 into one double-clickable .bat file."""
from __future__ import annotations

import base64
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PS1 = ROOT / "repair-antigravity.ps1"
BAT = ROOT / "repair-antigravity.bat"
WIDTH = 76


def main() -> None:
    payload = base64.b64encode(PS1.read_bytes()).decode("ascii")
    lines = [payload[i : i + WIDTH] for i in range(0, len(payload), WIDTH)]
    body = "\r\n".join(
        [
            "@echo off",
            "setlocal",
            "cd /d \"%~dp0\"",
            "chcp 65001 >nul",
            "echo.",
            "echo Repairing Antigravity login...",
            "echo Start Clash / proxy first, then wait.",
            "echo.",
            "set \"SELF=%~f0\"",
            "set \"OUT=%TEMP%\\repair-antigravity.ps1\"",
            "powershell.exe -NoProfile -ExecutionPolicy Bypass -Command \"$self=$env:SELF; $out=$env:OUT; $t=[IO.File]::ReadAllText($self); $s=$t.LastIndexOf(':::BEGIN:::'); $e=$t.LastIndexOf(':::END:::'); if ($s -lt 0 -or $e -le $s) { throw 'payload missing' }; $b64=($t.Substring($s+11, $e-$s-11) -replace '[^A-Za-z0-9+/=]',''); [IO.File]::WriteAllBytes($out, [Convert]::FromBase64String($b64))\"",
            "if errorlevel 1 (",
            "  echo Failed to unpack the repair script.",
            "  pause",
            "  exit /b 1",
            ")",
            "set \"EXTRA=\"",
            "if not \"%PROXY_URL%\"==\"\" set \"EXTRA=-ProxyUrl %PROXY_URL%\"",
            "powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"%OUT%\" %EXTRA% %*",
            "set \"ERR=%ERRORLEVEL%\"",
            "echo.",
            "if not \"%ERR%\"==\"0\" (",
            "  echo Repair failed with exit code %ERR%.",
            "  pause",
            "  exit /b %ERR%",
            ")",
            "echo Press any key to close...",
            "pause >nul",
            "exit /b 0",
            "",
            ":::BEGIN:::",
            *lines,
            ":::END:::",
            "",
        ]
    )
    BAT.write_bytes(body.encode("ascii"))
    print(f"wrote {BAT} ({BAT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
