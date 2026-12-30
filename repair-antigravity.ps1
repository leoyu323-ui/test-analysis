#Requires -Version 5.1
<#
.SYNOPSIS
  Repair Google Antigravity sign-in when the local proxy is not reaching the app.

.DESCRIPTION
  Updates often wipe the custom proxy launcher and restore shortcuts that start
  Antigravity.exe directly. The browser can finish Google sign-in while the app
  itself never reaches Google's token service. This script:

  - finds Antigravity.exe
  - detects a reachable local proxy (Clash mixed port and common alternatives)
  - writes a launcher outside the install directory so the next update does not delete it
  - points desktop / Start Menu shortcuts at that launcher
  - reads recent logs and classifies the sign-in failure
  - optionally renames stale local session files

.PARAMETER ProxyUrl
  HTTP proxy URL. Empty means auto-detect, then fall back to http://127.0.0.1:7890.

.PARAMETER SkipReinstall
  Do not attempt winget reinstall when Antigravity.exe is missing.

.PARAMETER NoShortcut
  Do not create or update shortcuts.

.PARAMETER SkipLaunch
  Do not start Antigravity after the repair.

.PARAMETER DiagnoseOnly
  Inspect proxy, launcher, and logs. Do not change files or start the app.

.PARAMETER ResetSession
  Stop Antigravity and rename local session files so the next launch asks to sign in again.

.PARAMETER NoWatch
  Do not install the logon task that restores shortcuts after an update.

.PARAMETER ReportPath
  Where to write the repair report. Defaults to the desktop, then the current directory.
#>
[CmdletBinding()]
param(
    [string]$ProxyUrl = "",
    [switch]$SkipReinstall,
    [switch]$NoShortcut,
    [switch]$SkipLaunch,
    [switch]$DiagnoseOnly,
    [switch]$ResetSession,
    [switch]$NoWatch,
    [string]$ReportPath = ""
)

$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
} catch {
    # Console encoding is optional.
}

$script:ReportLines = New-Object System.Collections.Generic.List[string]

function Add-Report {
    param([string]$Line)
    $script:ReportLines.Add($Line) | Out-Null
}

function Write-Step {
    param([string]$Message)
    Write-Host "[*] $Message" -ForegroundColor Cyan
    Add-Report "[*] $Message"
}

function Write-Ok {
    param([string]$Message)
    Write-Host "[OK] $Message" -ForegroundColor Green
    Add-Report "[OK] $Message"
}

function Write-WarnMsg {
    param([string]$Message)
    Write-Host "[!] $Message" -ForegroundColor Yellow
    Add-Report "[!] $Message"
}

function Write-Bad {
    param([string]$Message)
    Write-Host "[X] $Message" -ForegroundColor Red
    Add-Report "[X] $Message"
}

function Test-IsWindowsHost {
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        return [bool]$IsWindows
    }
    return $true
}

function Get-LocalAppData {
    if ($env:LOCALAPPDATA) { return $env:LOCALAPPDATA }
    if ($env:USERPROFILE) { return (Join-Path $env:USERPROFILE "AppData\Local") }
    return (Join-Path $HOME ".local/share")
}

function Get-RoamingAppData {
    if ($env:APPDATA) { return $env:APPDATA }
    if ($env:USERPROFILE) { return (Join-Path $env:USERPROFILE "AppData\Roaming") }
    return (Join-Path $HOME ".config")
}

function Get-UserProfile {
    if ($env:USERPROFILE) { return $env:USERPROFILE }
    return $HOME
}

function Find-AntigravityExe {
    $local = Get-LocalAppData
    $candidates = @(
        (Join-Path $local "Programs/antigravity/Antigravity.exe"),
        (Join-Path $local "Programs/Antigravity/Antigravity.exe"),
        (Join-Path $local "Programs/Antigravity IDE/Antigravity.exe"),
        (Join-Path $local "Programs/Antigravity IDE/Antigravity IDE.exe")
    )

    if (Test-IsWindowsHost) {
        $programFiles = ${env:ProgramFiles}
        if (-not $programFiles) { $programFiles = "C:\Program Files" }
        $candidates += @(
            (Join-Path $programFiles "Antigravity\Antigravity.exe"),
            (Join-Path $programFiles "Google\Antigravity\Antigravity.exe")
        )
    }

    foreach ($path in $candidates) {
        if ($path -and (Test-Path -LiteralPath $path)) {
            return (Resolve-Path -LiteralPath $path).Path
        }
    }

    $cmd = Get-Command "Antigravity.exe" -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) {
        return $cmd.Source
    }

    return $null
}

function Get-AntigravityVersion {
    param([string]$ExePath)
    try {
        $info = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($ExePath)
        if ($info.ProductVersion) { return $info.ProductVersion }
        if ($info.FileVersion) { return $info.FileVersion }
    } catch {
        # Version resource is optional.
    }

    $installDir = Split-Path -Parent $ExePath
    foreach ($rel in @("resources/app/package.json", "resources/app/product.json", "version")) {
        $candidate = Join-Path $installDir $rel
        if (-not (Test-Path -LiteralPath $candidate)) { continue }
        try {
            $raw = Get-Content -LiteralPath $candidate -Raw -ErrorAction Stop
            if ($rel -eq "version") { return $raw.Trim() }
            $json = $raw | ConvertFrom-Json
            if ($json.version) { return [string]$json.version }
            if ($json.productVersion) { return [string]$json.productVersion }
        } catch {
            continue
        }
    }
    return $null
}

function Test-TcpPort {
    param(
        [string]$HostName,
        [int]$Port,
        [int]$TimeoutMs = 800
    )
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar = $client.BeginConnect($HostName, $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne($TimeoutMs)
        if ($ok -and $client.Connected) {
            $client.EndConnect($iar) | Out-Null
            return $true
        }
        return $false
    } catch {
        return $false
    } finally {
        if ($client) { $client.Close() }
    }
}

function ConvertTo-ProxyUrl {
    param([string]$Raw)
    if (-not $Raw) { return $null }
    $value = $Raw.Trim()
    if (-not $value) { return $null }
    if ($value -match "=") {
        # Windows ProxyServer can be "http=127.0.0.1:7890;https=127.0.0.1:7890"
        $parts = $value.Split(";")
        $picked = $null
        foreach ($part in $parts) {
            if ($part -match "^(https?)=(.+)$") {
                $picked = $Matches[2]
                if ($Matches[1] -eq "https" -or $Matches[1] -eq "http") { break }
            }
        }
        if (-not $picked) { return $null }
        $value = $picked
    }
    if ($value -notmatch "^[a-zA-Z][a-zA-Z0-9+.-]*://") {
        $value = "http://$value"
    }
    return $value.TrimEnd("/")
}

function Get-SystemProxyUrl {
    if (-not (Test-IsWindowsHost)) { return $null }
    try {
        $settings = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction Stop
        if (-not $settings.ProxyEnable) { return $null }
        return (ConvertTo-ProxyUrl -Raw ([string]$settings.ProxyServer))
    } catch {
        return $null
    }
}

function Get-ProxyEndpoint {
    param([string]$Url)
    $uri = [Uri]$Url
    $port = $uri.Port
    if ($port -lt 0) {
        if ($uri.Scheme -eq "https") { $port = 443 } else { $port = 80 }
    }
    return @{ Host = $uri.Host; Port = $port }
}

function Test-ProxyReachable {
    param([string]$Url)
    try {
        $endpoint = Get-ProxyEndpoint -Url $Url
        return (Test-TcpPort -HostName $endpoint.Host -Port $endpoint.Port)
    } catch {
        return $false
    }
}

function Find-LocalProxyUrl {
    param([string]$Preferred)

    $tried = New-Object System.Collections.Generic.List[string]

    $ordered = New-Object System.Collections.Generic.List[string]
    if ($Preferred) { $ordered.Add((ConvertTo-ProxyUrl -Raw $Preferred)) | Out-Null }
    if ($env:PROXY_URL) { $ordered.Add((ConvertTo-ProxyUrl -Raw $env:PROXY_URL)) | Out-Null }
    if ($env:HTTPS_PROXY) { $ordered.Add((ConvertTo-ProxyUrl -Raw $env:HTTPS_PROXY)) | Out-Null }
    if ($env:HTTP_PROXY) { $ordered.Add((ConvertTo-ProxyUrl -Raw $env:HTTP_PROXY)) | Out-Null }

    $system = Get-SystemProxyUrl
    if ($system) { $ordered.Add($system) | Out-Null }

    foreach ($port in @(7890, 7897, 7891, 10808, 10809, 20171, 20172, 1080, 8080, 8888)) {
        $ordered.Add("http://127.0.0.1:$port") | Out-Null
    }

    foreach ($candidate in $ordered) {
        if (-not $candidate) { continue }
        if ($tried.Contains($candidate)) { continue }
        $tried.Add($candidate) | Out-Null
        if (Test-ProxyReachable -Url $candidate) {
            return $candidate
        }
    }

    if ($Preferred) { return (ConvertTo-ProxyUrl -Raw $Preferred) }
    if ($system) { return $system }
    return "http://127.0.0.1:7890"
}

function Test-GoogleViaProxy {
    param([string]$Url)
    $targets = @(
        "https://www.google.com/generate_204",
        "https://accounts.google.com/generate_204",
        "https://oauth2.googleapis.com/"
    )
    foreach ($target in $targets) {
        try {
            $request = [System.Net.HttpWebRequest]::Create($target)
            $request.Method = "GET"
            $request.Timeout = 8000
            $request.ReadWriteTimeout = 8000
            $request.AllowAutoRedirect = $false
            $request.Proxy = New-Object System.Net.WebProxy($Url)
            $response = $null
            try {
                $response = $request.GetResponse()
                $code = [int]$response.StatusCode
                if ($code -ge 200 -and $code -lt 500) { return $true }
            } catch [System.Net.WebException] {
                if ($_.Exception.Response) {
                    $code = [int]$_.Exception.Response.StatusCode
                    if ($code -ge 200 -and $code -lt 500) { return $true }
                }
            } finally {
                if ($response) { $response.Close() }
            }
        } catch {
            continue
        }
    }
    return $false
}

function Get-LauncherDir {
    return (Join-Path (Get-LocalAppData) "AntigravityProxy")
}

function Write-TextFile {
    param(
        [string]$Path,
        [string]$Content,
        [ValidateSet("utf16", "utf8", "ascii")]
        [string]$EncodingName = "utf8"
    )
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    switch ($EncodingName) {
        "utf16" { $encoding = New-Object System.Text.UnicodeEncoding $false, $true }
        "ascii" { $encoding = [System.Text.Encoding]::ASCII }
        default { $encoding = New-Object System.Text.UTF8Encoding $false }
    }
    [System.IO.File]::WriteAllText($Path, $Content, $encoding)
}

function New-LauncherVbs {
    param(
        [Parameter(Mandatory = $true)][string]$LauncherDir,
        [Parameter(Mandatory = $true)][string]$ExePath,
        [Parameter(Mandatory = $true)][string]$Proxy
    )

    if (-not (Test-Path -LiteralPath $LauncherDir)) {
        New-Item -ItemType Directory -Path $LauncherDir -Force | Out-Null
    }

    $vbsPath = Join-Path $LauncherDir "start-antigravity.vbs"
    $proxyPath = Join-Path $LauncherDir "proxy.txt"
    $exeCfgPath = Join-Path $LauncherDir "exe.txt"

    Write-TextFile -Path $proxyPath -Content ($Proxy.Trim() + "`r`n") -EncodingName ascii
    Write-TextFile -Path $exeCfgPath -Content ($ExePath.Trim() + "`r`n") -EncodingName utf16

    $content = @"
' Antigravity proxy launcher. Lives outside the install directory so updates do not delete it.
' proxy.txt and exe.txt next to this script are written by repair-antigravity.ps1.
Option Explicit
Dim shell, env, fso, launcherDir, proxyFile, exeFile, PROXY, EXE, stream

Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
launcherDir = fso.GetParentFolderName(WScript.ScriptFullName)
proxyFile = fso.BuildPath(launcherDir, "proxy.txt")
exeFile = fso.BuildPath(launcherDir, "exe.txt")

PROXY = "http://127.0.0.1:7890"
If fso.FileExists(proxyFile) Then
  Set stream = fso.OpenTextFile(proxyFile, 1, False, 0)
  If Not stream.AtEndOfStream Then PROXY = Trim(stream.ReadLine)
  stream.Close
End If

EXE = ""
If fso.FileExists(exeFile) Then
  Set stream = fso.OpenTextFile(exeFile, 1, False, -1)
  If Not stream.AtEndOfStream Then EXE = Trim(stream.ReadLine)
  stream.Close
End If
If EXE = "" Or Not fso.FileExists(EXE) Then
  EXE = shell.ExpandEnvironmentStrings("%LOCALAPPDATA%\Programs\antigravity\Antigravity.exe")
End If
If Not fso.FileExists(EXE) Then
  EXE = shell.ExpandEnvironmentStrings("%LOCALAPPDATA%\Programs\Antigravity\Antigravity.exe")
End If
If Not fso.FileExists(EXE) Then
  MsgBox "Antigravity.exe not found." & vbCrLf & "Run repair-antigravity.bat first.", vbCritical, "Antigravity"
  WScript.Quit 1
End If

Set env = shell.Environment("Process")
env("HTTP_PROXY") = PROXY
env("HTTPS_PROXY") = PROXY
env("http_proxy") = PROXY
env("https_proxy") = PROXY
env("ALL_PROXY") = PROXY
env("all_proxy") = PROXY
env("NO_PROXY") = "localhost,127.0.0.1,::1"
env("no_proxy") = "localhost,127.0.0.1,::1"

shell.Run """" & EXE & """", 1, False
"@

    Write-TextFile -Path $vbsPath -Content $content -EncodingName utf16
    return $vbsPath
}

function Get-ShortcutPaths {
    $paths = New-Object System.Collections.Generic.List[string]
    $desktop = $null
    try { $desktop = [Environment]::GetFolderPath("Desktop") } catch { $desktop = $null }
    if (-not $desktop) {
        $desktop = Join-Path (Get-UserProfile) "Desktop"
    }
    $startMenu = Join-Path (Get-RoamingAppData) "Microsoft\Windows\Start Menu\Programs"

    foreach ($name in @("Antigravity.lnk", "Antigravity (Proxy).lnk", "Antigravity IDE.lnk")) {
        $paths.Add((Join-Path $desktop $name)) | Out-Null
        $paths.Add((Join-Path $startMenu $name)) | Out-Null
    }
    return $paths
}

function New-OrUpdate-Shortcut {
    param(
        [Parameter(Mandatory = $true)][string]$ShortcutPath,
        [Parameter(Mandatory = $true)][string]$VbsPath,
        [Parameter(Mandatory = $true)][string]$ExePath,
        [Parameter(Mandatory = $true)][string]$WorkingDir
    )

    $parent = Split-Path -Parent $ShortcutPath
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    $wscript = Join-Path $env:WINDIR "System32\wscript.exe"
    if (-not $env:WINDIR) { $wscript = "wscript.exe" }
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($ShortcutPath)
    $shortcut.TargetPath = $wscript
    $shortcut.Arguments = "//B //NoLogo `"$VbsPath`""
    $shortcut.WorkingDirectory = $WorkingDir
    if (Test-Path -LiteralPath $ExePath) {
        $shortcut.IconLocation = "$ExePath,0"
    }
    $shortcut.Description = "Antigravity (proxy launcher)"
    $shortcut.Save()
    return $ShortcutPath
}

function Install-ShortcutWatch {
    param(
        [string]$LauncherDir,
        [string]$VbsPath,
        [string]$ExePath
    )
    if (-not (Test-IsWindowsHost)) { return $false }

    $refresh = Join-Path $LauncherDir "refresh-shortcuts.ps1"
    $refreshBody = @"
`$ErrorActionPreference = 'Stop'
`$vbs = '$($VbsPath.Replace("'", "''"))'
`$exe = '$($ExePath.Replace("'", "''"))'
if (-not (Test-Path -LiteralPath `$vbs)) { exit 0 }
`$wscript = Join-Path `$env:WINDIR 'System32\wscript.exe'
`$shell = New-Object -ComObject WScript.Shell
`$desktop = [Environment]::GetFolderPath('Desktop')
`$startMenu = Join-Path `$env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
`$targets = @(
  (Join-Path `$desktop 'Antigravity.lnk'),
  (Join-Path `$desktop 'Antigravity (Proxy).lnk'),
  (Join-Path `$startMenu 'Antigravity.lnk')
)
foreach (`$lnk in `$targets) {
  `$parent = Split-Path -Parent `$lnk
  if (-not (Test-Path -LiteralPath `$parent)) { continue }
  `$shortcut = `$shell.CreateShortcut(`$lnk)
  `$shortcut.TargetPath = `$wscript
  `$shortcut.Arguments = '//B //NoLogo "' + `$vbs + '"'
  `$shortcut.WorkingDirectory = (Split-Path -Parent `$exe)
  if (Test-Path -LiteralPath `$exe) { `$shortcut.IconLocation = "`$exe,0" }
  `$shortcut.Description = 'Antigravity (proxy launcher)'
  `$shortcut.Save()
}
"@
    Write-TextFile -Path $refresh -Content $refreshBody -EncodingName utf8

    $taskName = "AntigravityProxyShortcutRefresh"
    $tr = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$refresh`""
    & schtasks.exe /Create /TN $taskName /SC ONLOGON /RL LIMITED /F /TR $tr | Out-Null
    return ($LASTEXITCODE -eq 0)
}

function Stop-AntigravityProcesses {
    $names = @("Antigravity", "Antigravity IDE", "language_server", "language_server_windows_x64")
    $stopped = @()
    foreach ($name in $names) {
        $procs = Get-Process -Name $name -ErrorAction SilentlyContinue
        foreach ($proc in @($procs)) {
            try {
                Stop-Process -Id $proc.Id -Force -ErrorAction Stop
                $stopped += "$($proc.ProcessName) ($($proc.Id))"
            } catch {
                Write-WarnMsg "Could not stop $($proc.ProcessName) ($($proc.Id))"
            }
        }
    }
    return $stopped
}

function Get-AntigravityLogFiles {
    $roots = @(
        (Join-Path (Get-RoamingAppData) "Antigravity\logs"),
        (Join-Path (Get-RoamingAppData) "Antigravity IDE\logs"),
        (Join-Path (Get-UserProfile) ".gemini\antigravity"),
        (Join-Path (Get-UserProfile) ".gemini\antigravity-ide")
    )
    $files = @()
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $files += Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -match '\.(log|txt)$' -or $_.Name -match 'log' } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 8
    }
    return $files
}

function Read-LogTail {
    param(
        [string]$Path,
        [int]$MaxLines = 200
    )
    try {
        $lines = Get-Content -LiteralPath $Path -Tail $MaxLines -ErrorAction Stop
        return ($lines -join "`n")
    } catch {
        return ""
    }
}

function Get-LoginDiagnosis {
    param([string]$LogText)

    $text = ""
    if ($LogText) { $text = $LogText.ToLowerInvariant() }

    $result = [ordered]@{
        Kind = "unknown"
        Summary = "日志里没有看到明确的登录失败原因。"
        Detail = "如果还是登不上，把桌面上的 antigravity-login-repair.txt 发回来。"
    }

    if (-not $text) {
        $result.Kind = "no_logs"
        $result.Summary = "还没有找到 Antigravity 日志。"
        $result.Detail = "先用修复后的快捷方式打开一次，再重新登录。失败后再运行本脚本。"
        return [pscustomobject]$result
    }

    if ($text -match "not eligible|ineligible|not currently available in your location|eligibility check failed|further action is required|validation_required|verify your account") {
        $result.Kind = "account"
        $result.Summary = "日志显示这是账号资格或验证问题，不是启动脚本坏了。"
        $result.Detail = "按 Antigravity 窗口里的提示完成验证。代理修复解决不了账号资格提示。"
        return [pscustomobject]$result
    }

    if ($text -match "exchanging authorization code|oauth2\.googleapis\.com/token|token exchange failed|failed to exchange authorization code") {
        $result.Kind = "token_exchange"
        $result.Summary = "浏览器登录多半已经成功，但 Antigravity 自己去换 token 时失败了。"
        $result.Detail = "这通常是应用进程没有走到本地代理。用修复后的快捷方式启动，并确认代理软件开着。"
        return [pscustomobject]$result
    }

    if ($text -match "tls handshake timeout|context deadline exceeded|i/o timeout|connection timed out|dial tcp|eof|network is unreachable|no such host") {
        $result.Kind = "network"
        $result.Summary = "日志显示访问 Google 超时或连接被断开。"
        $result.Detail = "先确认代理已启动、端口可达，再从桌面 Antigravity 快捷方式重新打开。"
        return [pscustomobject]$result
    }

    if ($text -match "awaiting authentication|authentication required|unexpectedly signed|signed out|not logged in|no auth token") {
        $result.Kind = "session"
        $result.Summary = "本地登录状态已经失效，需要重新登录。"
        $result.Detail = "完全退出 Antigravity 后重新登录。若反复掉线，可加 -ResetSession 清掉旧会话再登。"
        return [pscustomobject]$result
    }

    return [pscustomobject]$result
}

function Reset-AntigravitySession {
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $renamed = @()
    $roots = @(
        (Join-Path (Get-RoamingAppData) "Antigravity"),
        (Join-Path (Get-RoamingAppData) "Antigravity IDE"),
        (Join-Path (Get-UserProfile) ".gemini\antigravity"),
        (Join-Path (Get-UserProfile) ".gemini\antigravity-ide")
    )

    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $matches = Get-ChildItem -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue |
            Where-Object {
                -not $_.PSIsContainer -and
                $_.Name -match '(auth|token|session|credential|oauth|login)' -and
                $_.FullName -notmatch '[\\/]logs[\\/]'
            }
        foreach ($file in @($matches)) {
            $dest = "$($file.FullName).bak-$stamp"
            try {
                Move-Item -LiteralPath $file.FullName -Destination $dest -Force
                $renamed += $dest
            } catch {
                Write-WarnMsg "Could not rename $($file.FullName)"
            }
        }
    }
    return $renamed
}

function Get-DefaultReportPath {
    $desktop = $null
    try { $desktop = [Environment]::GetFolderPath("Desktop") } catch { $desktop = $null }
    if ($desktop -and (Test-Path -LiteralPath $desktop)) {
        return (Join-Path $desktop "antigravity-login-repair.txt")
    }
    return (Join-Path (Get-Location) "antigravity-login-repair.txt")
}

function Install-AntigravityViaWinget {
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if (-not $winget) {
        Write-WarnMsg "winget not found. Install Antigravity from https://antigravity.google/download then run this script again."
        return $false
    }

    Write-Step "Antigravity.exe missing, trying winget install Google.Antigravity"
    & winget install --id Google.Antigravity --force --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) {
        Write-WarnMsg "winget install exited with code $LASTEXITCODE"
        return $false
    }
    return $true
}

# --- main ---

Write-Host ""
Write-Host "=== Antigravity login repair ===" -ForegroundColor White
Add-Report "=== Antigravity login repair ==="
Add-Report ("Time: " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss"))
Add-Report ""

$resolvedProxy = Find-LocalProxyUrl -Preferred $ProxyUrl
Write-Step "Proxy candidate: $resolvedProxy"

$proxyUp = Test-ProxyReachable -Url $resolvedProxy
if ($proxyUp) {
    Write-Ok "Proxy port is reachable ($resolvedProxy)"
} else {
    Write-WarnMsg "Proxy port is not reachable ($resolvedProxy). Start Clash / your proxy first."
}

$googleOk = $false
if ($proxyUp) {
    Write-Step "Checking whether Google sign-in hosts are reachable through the proxy"
    $googleOk = Test-GoogleViaProxy -Url $resolvedProxy
    if ($googleOk) {
        Write-Ok "Google sign-in hosts responded through the proxy"
    } else {
        Write-WarnMsg "Proxy port is open, but Google sign-in hosts did not respond through it. Switch to a working node, then retry."
    }
}

$systemProxy = Get-SystemProxyUrl
if ($systemProxy) {
    Write-Ok "Windows system proxy is on: $systemProxy"
} else {
    Write-WarnMsg "Windows system proxy is off or unavailable. The launcher will still inject HTTP_PROXY into Antigravity."
}

$exe = Find-AntigravityExe
if (-not $exe -and -not $DiagnoseOnly -and -not $SkipReinstall) {
    Write-WarnMsg "Antigravity.exe not found."
    $installed = Install-AntigravityViaWinget
    if ($installed) {
        Start-Sleep -Seconds 2
        $exe = Find-AntigravityExe
    }
}

if (-not $exe) {
    Write-Bad "Could not locate Antigravity.exe."
    if (-not $ReportPath) { $ReportPath = Get-DefaultReportPath }
    Write-TextFile -Path $ReportPath -Content (($script:ReportLines -join "`r`n") + "`r`n") -EncodingName utf8
    exit 1
}

$installDir = Split-Path -Parent $exe
$version = Get-AntigravityVersion -ExePath $exe
Write-Ok "Found Antigravity: $exe"
if ($version) {
    Write-Ok "Version: $version"
    Add-Report "Version: $version"
} else {
    Write-WarnMsg "Could not read Antigravity version."
}

$launcherDir = Get-LauncherDir
$stableVbs = Join-Path $launcherDir "start-antigravity.vbs"
$legacyVbs = Join-Path $installDir "start-antigravity.vbs"

if (Test-Path -LiteralPath $legacyVbs) {
    Write-Ok "Legacy launcher still present: $legacyVbs"
} else {
    Write-WarnMsg "Install-dir launcher is missing (updates often delete it): $legacyVbs"
}

if (Test-Path -LiteralPath $stableVbs) {
    Write-Ok "Stable launcher present: $stableVbs"
} else {
    Write-WarnMsg "Stable launcher is missing: $stableVbs"
}

$logFiles = @(Get-AntigravityLogFiles)
$logText = ""
if ($logFiles.Count -gt 0) {
    Write-Step ("Reading recent logs: " + (($logFiles | Select-Object -First 4 | ForEach-Object { $_.FullName }) -join "; "))
    foreach ($file in ($logFiles | Select-Object -First 6)) {
        $logText += "`n" + (Read-LogTail -Path $file.FullName)
    }
} else {
    Write-WarnMsg "No Antigravity logs found yet."
}

$diagnosis = Get-LoginDiagnosis -LogText $logText
Write-Host ""
Write-Host $diagnosis.Summary -ForegroundColor White
Write-Host $diagnosis.Detail
Add-Report ""
Add-Report ("Diagnosis: " + $diagnosis.Kind)
Add-Report $diagnosis.Summary
Add-Report $diagnosis.Detail

if ($DiagnoseOnly) {
    if (-not $ReportPath) { $ReportPath = Get-DefaultReportPath }
    Add-Report ""
    Add-Report "DiagnoseOnly: no files changed."
    Write-TextFile -Path $ReportPath -Content (($script:ReportLines -join "`r`n") + "`r`n") -EncodingName utf8
    Write-Host ""
    Write-Host "Report: $ReportPath"
    exit 0
}

if ($ResetSession) {
    Write-Step "Stopping Antigravity and renaming local session files"
    $stopped = @(Stop-AntigravityProcesses)
    if ($stopped.Count -gt 0) {
        Write-Ok ("Stopped: " + ($stopped -join ", "))
    }
    $renamed = @(Reset-AntigravitySession)
    if ($renamed.Count -gt 0) {
        Write-Ok ("Renamed session files: " + $renamed.Count)
    } else {
        Write-WarnMsg "No local session files matched. Sign out from the app if it still opens."
    }
}

$vbsPath = New-LauncherVbs -LauncherDir $launcherDir -ExePath $exe -Proxy $resolvedProxy
Write-Ok "Wrote stable launcher: $vbsPath"

# Keep a compatibility copy for old shortcuts that still point at the install directory.
$compat = New-LauncherVbs -LauncherDir $installDir -ExePath $exe -Proxy $resolvedProxy
Write-Ok "Wrote compatibility launcher: $compat"

if (-not $NoShortcut) {
    if (Test-IsWindowsHost) {
        foreach ($lnk in (Get-ShortcutPaths)) {
            $leaf = Split-Path -Leaf $lnk
            $parent = Split-Path -Parent $lnk
            $isDesktopPrimary = ($leaf -eq "Antigravity.lnk" -or $leaf -eq "Antigravity (Proxy).lnk") -and ($parent -like "*Desktop*")
            if ((Test-Path -LiteralPath $lnk) -or $isDesktopPrimary) {
                try {
                    $created = New-OrUpdate-Shortcut -ShortcutPath $lnk -VbsPath $vbsPath -ExePath $exe -WorkingDir $installDir
                    Write-Ok "Shortcut ready: $created"
                } catch {
                    Write-WarnMsg "Could not write shortcut $lnk : $($_.Exception.Message)"
                }
            }
        }
    } else {
        Write-WarnMsg "Shortcut update skipped on this non-Windows host."
    }
}

if (-not $NoWatch) {
    try {
        $watched = Install-ShortcutWatch -LauncherDir $launcherDir -VbsPath $vbsPath -ExePath $exe
        if ($watched) {
            Write-Ok "Logon task installed: AntigravityProxyShortcutRefresh"
        } elseif (Test-IsWindowsHost) {
            Write-WarnMsg "Could not install the logon shortcut refresh task."
        }
    } catch {
        Write-WarnMsg "Shortcut refresh task skipped: $($_.Exception.Message)"
    }
}

if (-not $SkipLaunch) {
    if (Test-IsWindowsHost) {
        Write-Step "Restarting Antigravity through the proxy launcher"
        $null = Stop-AntigravityProcesses
        Start-Sleep -Seconds 1
        $wscript = Join-Path $env:WINDIR "System32\wscript.exe"
        Start-Process -FilePath $wscript -ArgumentList @("//B", "//NoLogo", $vbsPath) | Out-Null
        Write-Ok "Launched Antigravity with proxy $resolvedProxy"
    } else {
        Write-WarnMsg "Launch skipped on this non-Windows host."
    }
}

if (-not $ReportPath) { $ReportPath = Get-DefaultReportPath }
Add-Report ""
Add-Report "Launcher: $vbsPath"
Add-Report "Proxy: $resolvedProxy"
Add-Report "Next: sign in from the Antigravity window. If it still fails, send this report."
Write-TextFile -Path $ReportPath -Content (($script:ReportLines -join "`r`n") + "`r`n") -EncodingName utf8

Write-Host ""
Write-Host "Done. Sign in from the desktop Antigravity shortcut." -ForegroundColor Green
Write-Host "Report: $ReportPath"
Write-Host ""
Write-Host "If login still fails after this, re-run with session reset:" -ForegroundColor Yellow
Write-Host "  powershell -ExecutionPolicy Bypass -File .\repair-antigravity.ps1 -ResetSession"
Write-Host ""
exit 0
