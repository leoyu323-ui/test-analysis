# Antigravity 登录修复

浏览器里 Google 已经登录成功，回到 Antigravity 却还是登不上时，用这套脚本。

## 原因

Antigravity 更新后，安装目录里的代理启动脚本经常被清掉，桌面快捷方式又会改回直接打开 `Antigravity.exe`。浏览器走了代理，应用自己去 `oauth2.googleapis.com` 换 token 时却没走代理，就会表现为「又登不上了」。

官方较新版本在 Windows 上可以跟随系统代理。如果你的 Clash 只开了混合端口、没开系统代理，或者后台进程仍然不读系统代理，还是需要用带 `HTTP_PROXY` 的启动方式。

## 用法（在你的 Windows 电脑上）

如果这台电脑访问 GitHub 失败，不要下载文件。先打开 Clash，再把 `repair-local.ps1` 的全部内容粘贴到 PowerShell 里运行。

如果 GitHub 可以访问，再用下面的下载方式。只需要一个文件：`repair-antigravity.bat`。

1. **先打开 Clash / 代理**。脚本会自动探测 `7890`、`7897` 等常见端口。
2. 打开 PowerShell，粘贴下面这一整段，按回车：

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$bat = Join-Path ([Environment]::GetFolderPath('Desktop')) 'repair-antigravity.bat'
$url = 'https://raw.githubusercontent.com/leoyu323-ui/test-analysis/4aaa5e8e0286f035a858bc698492cbfc0862c7f8/repair-antigravity.bat'
$proxy = $null
foreach ($port in 7890,7897,7891,10808,10809) {
  $tcp = New-Object Net.Sockets.TcpClient
  try {
    $iar = $tcp.BeginConnect('127.0.0.1', $port, $null, $null)
    if ($iar.AsyncWaitHandle.WaitOne(400) -and $tcp.Connected) { $proxy = "http://127.0.0.1:$port"; break }
  } catch {}
  finally { $tcp.Close() }
}
if (-not $proxy) { throw '没有找到本地代理端口。请先打开 Clash，再重试。' }
Write-Host "Downloading via $proxy"
Invoke-WebRequest -Uri $url -OutFile $bat -Proxy $proxy -UseBasicParsing
Start-Process -FilePath $bat -Wait
```

3. 等窗口跑完。不用自己去下载或打开 `.ps1`。

脚本会：

- 查找 `Antigravity.exe`
- 检测当前能连上的本地代理，并确认能否通过它访问 Google 登录相关地址
- 把启动脚本写到 `%LOCALAPPDATA%\AntigravityProxy\`（更新 Antigravity 时不会被清掉）
- 在安装目录再留一份兼容用的 `start-antigravity.vbs`
- 把桌面快捷方式改回代理启动
- 注册登录时自动修复快捷方式的任务，避免下次更新后又直接打开官方 exe
- 读取最近日志，判断是代理没挂上、网络超时，还是账号验证
- 重新拉起 Antigravity
- 在桌面生成 `antigravity-login-repair.txt`

修完后，在 Antigravity 窗口里重新登录即可。

### 只检查、先不改

```powershell
powershell -ExecutionPolicy Bypass -File .\repair-antigravity.ps1 -DiagnoseOnly
```

### 反复掉登录时清掉旧会话

```powershell
powershell -ExecutionPolicy Bypass -File .\repair-antigravity.ps1 -ResetSession
```

这会结束 Antigravity 进程，并把本地名字里带 auth / token / session 的文件改名为 `.bak-时间`，不会直接删除。

### 代理端口指定

```bat
set PROXY_URL=http://127.0.0.1:7897
repair-antigravity.bat
```

## 修完还是登不上

把桌面上的 `antigravity-login-repair.txt` 发回来。如果窗口提示账号不可用、需要验证，或当前地区不受支持，那是账号资格问题，换启动方式解决不了。
