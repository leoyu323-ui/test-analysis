# Local Antigravity login repair. Paste this whole file into PowerShell.
# It does not download anything from GitHub.
$ErrorActionPreference = 'Stop'

$proxy = $null
foreach ($port in 7890, 7897, 7891, 10808, 10809) {
    $tcp = New-Object Net.Sockets.TcpClient
    try {
        $iar = $tcp.BeginConnect('127.0.0.1', $port, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne(500) -and $tcp.Connected) {
            $proxy = "http://127.0.0.1:$port"
            break
        }
    } catch {
    } finally {
        $tcp.Close()
    }
}
if (-not $proxy) {
    throw '没有找到本地代理端口。请先打开 Clash，再重新粘贴运行。'
}
Write-Host "Proxy: $proxy"

$exe = @(
    "$env:LOCALAPPDATA\Programs\antigravity\Antigravity.exe",
    "$env:LOCALAPPDATA\Programs\Antigravity\Antigravity.exe",
    "$env:LOCALAPPDATA\Programs\Antigravity IDE\Antigravity.exe",
    "$env:ProgramFiles\Antigravity\Antigravity.exe"
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $exe) {
    throw '找不到 Antigravity.exe。请确认 Antigravity 已经安装。'
}
Write-Host "Antigravity: $exe"

$dir = Join-Path $env:LOCALAPPDATA 'AntigravityProxy'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$vbs = Join-Path $dir 'start-antigravity.vbs'
$vbsText = @"
Option Explicit
Dim shell, env
Set shell = CreateObject("WScript.Shell")
Set env = shell.Environment("Process")
env("HTTP_PROXY") = "$proxy"
env("HTTPS_PROXY") = "$proxy"
env("http_proxy") = "$proxy"
env("https_proxy") = "$proxy"
env("ALL_PROXY") = "$proxy"
env("NO_PROXY") = "localhost,127.0.0.1,::1"
env("no_proxy") = "localhost,127.0.0.1,::1"
shell.Run """$exe""", 1, False
"@
Set-Content -LiteralPath $vbs -Value $vbsText -Encoding ASCII

$desktop = [Environment]::GetFolderPath('Desktop')
$shell = New-Object -ComObject WScript.Shell
foreach ($name in @('Antigravity.lnk', 'Antigravity (Proxy).lnk')) {
    $lnk = $shell.CreateShortcut((Join-Path $desktop $name))
    $lnk.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'
    $lnk.Arguments = "//B //NoLogo `"$vbs`""
    $lnk.WorkingDirectory = Split-Path -Parent $exe
    $lnk.IconLocation = "$exe,0"
    $lnk.Description = 'Antigravity (proxy launcher)'
    $lnk.Save()
    Write-Host "Shortcut: $name"
}

Get-Process -Name 'Antigravity' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1
Start-Process -FilePath (Join-Path $env:WINDIR 'System32\wscript.exe') -ArgumentList @('//B', '//NoLogo', $vbs)
Write-Host 'Done. 请在 Antigravity 窗口里重新登录。以后请用桌面上的 Antigravity 快捷方式打开。'
