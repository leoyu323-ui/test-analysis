#!/usr/bin/env python3
"""Run the PowerShell repair against a fake Antigravity install."""
from __future__ import annotations

import os
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROXY_PORT = 17890


def fail(msg: str) -> None:
    print(f"FAIL: {msg}", file=sys.stderr)
    raise SystemExit(1)


def wait_port(port: int, timeout: float = 5.0) -> None:
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.3):
                return
        except OSError:
            time.sleep(0.05)
    fail(f"proxy did not start on port {port}")


def run_repair(env: dict[str, str], args: list[str]) -> subprocess.CompletedProcess[str]:
    cmd = [
        "pwsh",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(ROOT / "repair-antigravity.ps1"),
        *args,
    ]
    return subprocess.run(cmd, env=env, text=True, capture_output=True)


def main() -> None:
    parse = subprocess.run(
        [
            "pwsh",
            "-NoProfile",
            "-Command",
            "$errs=$null; $tok=$null; "
            "[void][System.Management.Automation.Language.Parser]::ParseFile("
            f"'{ROOT / 'repair-antigravity.ps1'}', [ref]$tok, [ref]$errs); "
            "if ($errs) { $errs | ForEach-Object { $_ }; exit 1 }",
        ],
        text=True,
        capture_output=True,
    )
    if parse.returncode != 0:
        fail(f"PowerShell parse failed:\n{parse.stdout}\n{parse.stderr}")

    proxy = subprocess.Popen(
        [sys.executable, str(ROOT / "tests" / "connect_proxy.py"), "--port", str(PROXY_PORT)],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    try:
        wait_port(PROXY_PORT)

        with tempfile.TemporaryDirectory(prefix="ag-login-") as tmp:
            home = Path(tmp)
            local = home / "AppData" / "Local"
            roaming = home / "AppData" / "Roaming"
            desktop = home / "Desktop"
            install = local / "Programs" / "antigravity"
            logs = roaming / "Antigravity" / "logs"
            for path in (install, logs, desktop, roaming / "Microsoft" / "Windows" / "Start Menu" / "Programs"):
                path.mkdir(parents=True, exist_ok=True)

            exe = install / "Antigravity.exe"
            exe.write_text("fake-antigravity", encoding="ascii")
            (install / "resources" / "app").mkdir(parents=True)
            (install / "resources" / "app" / "package.json").write_text(
                '{"version":"2.43.1"}', encoding="utf-8"
            )

            (logs / "main.log").write_text(
                "\n".join(
                    [
                        "step=callback_received",
                        "Sign-in failed while exchanging authorization code",
                        "Post https://oauth2.googleapis.com/token: TLS handshake timeout",
                    ]
                )
                + "\n",
                encoding="utf-8",
            )
            token = roaming / "Antigravity" / "auth-token.json"
            token.write_text('{"token":"stale"}', encoding="utf-8")

            report = home / "report.txt"
            env = os.environ.copy()
            env.update(
                {
                    "HOME": str(home),
                    "USERPROFILE": str(home),
                    "LOCALAPPDATA": str(local),
                    "APPDATA": str(roaming),
                    "PROXY_URL": f"http://127.0.0.1:{PROXY_PORT}",
                }
            )

            diagnose = run_repair(
                env,
                [
                    "-DiagnoseOnly",
                    "-ProxyUrl",
                    f"http://127.0.0.1:{PROXY_PORT}",
                    "-ReportPath",
                    str(report),
                    "-SkipLaunch",
                    "-NoShortcut",
                    "-NoWatch",
                    "-SkipReinstall",
                ],
            )
            if diagnose.returncode != 0:
                fail(f"diagnose failed:\n{diagnose.stdout}\n{diagnose.stderr}")
            diagnose_text = report.read_text(encoding="utf-8")
            if "token_exchange" not in diagnose_text:
                fail(f"expected token_exchange diagnosis, got:\n{diagnose_text}")
            if "2.43.1" not in diagnose.stdout and "2.43.1" not in diagnose_text:
                fail("version 2.43.1 was not detected")
            if (local / "AntigravityProxy" / "start-antigravity.vbs").exists():
                fail("DiagnoseOnly wrote the launcher")

            repaired = run_repair(
                env,
                [
                    "-ProxyUrl",
                    f"http://127.0.0.1:{PROXY_PORT}",
                    "-ReportPath",
                    str(report),
                    "-SkipLaunch",
                    "-NoShortcut",
                    "-NoWatch",
                    "-SkipReinstall",
                    "-ResetSession",
                ],
            )
            if repaired.returncode != 0:
                fail(f"repair failed:\n{repaired.stdout}\n{repaired.stderr}")

            stable = local / "AntigravityProxy" / "start-antigravity.vbs"
            proxy_txt = local / "AntigravityProxy" / "proxy.txt"
            exe_txt = local / "AntigravityProxy" / "exe.txt"
            legacy = install / "start-antigravity.vbs"
            for path in (stable, proxy_txt, exe_txt, legacy):
                if not path.is_file():
                    fail(f"missing {path}")

            proxy_value = proxy_txt.read_text(encoding="ascii").strip()
            if proxy_value != f"http://127.0.0.1:{PROXY_PORT}":
                fail(f"proxy.txt has {proxy_value!r}")

            vbs = stable.read_text(encoding="utf-16")
            for needle in ("HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "proxy.txt", "exe.txt"):
                if needle not in vbs:
                    fail(f"stable VBS missing {needle}")

            if token.exists():
                fail("ResetSession left auth-token.json in place")
            backups = list((roaming / "Antigravity").glob("auth-token.json.bak-*"))
            if not backups:
                fail("ResetSession did not rename auth-token.json")

            repair_text = report.read_text(encoding="utf-8")
            if "Google sign-in hosts responded through the proxy" not in repair_text:
                fail(f"Google-via-proxy check did not succeed:\n{repair_text}\n{repaired.stdout}")

            auto = run_repair(
                env,
                [
                    "-DiagnoseOnly",
                    "-ReportPath",
                    str(home / "auto-report.txt"),
                    "-SkipLaunch",
                    "-NoShortcut",
                    "-NoWatch",
                    "-SkipReinstall",
                ],
            )
            if auto.returncode != 0:
                fail(f"auto proxy detect failed:\n{auto.stdout}\n{auto.stderr}")
            if f"http://127.0.0.1:{PROXY_PORT}" not in auto.stdout:
                fail(f"PROXY_URL was not auto-detected:\n{auto.stdout}")

            missing_env = env.copy()
            missing_env["LOCALAPPDATA"] = str(home / "missing-local")
            missing = run_repair(
                missing_env,
                [
                    "-SkipReinstall",
                    "-SkipLaunch",
                    "-NoShortcut",
                    "-NoWatch",
                    "-ReportPath",
                    str(home / "missing-report.txt"),
                ],
            )
            if missing.returncode == 0:
                fail("repair should fail when Antigravity.exe is missing")

        print("PASS: diagnose, proxy launch files, session reset, and missing-exe checks OK")
        print(repaired.stdout)
    finally:
        proxy.terminate()
        try:
            proxy.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proxy.kill()


if __name__ == "__main__":
    main()
