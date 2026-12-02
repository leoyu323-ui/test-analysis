# Antigravity 启动修复

更新后出现 **Windows Script Host / 无法找到脚本文件**  
`...\Programs\antigravity\start-antigravity.vbs` 时，用本仓库一键修复。

## 原因

`start-antigravity.vbs` 是自定义代理启动脚本（给 Antigravity 注入 `HTTP_PROXY`），不是官方安装包自带。覆盖更新后脚本被清掉，桌面快捷方式仍指向旧路径，就会弹错；代理没挂上时也会表现为「访问不了」。

## 用法（在你的 Windows 电脑上）

1. 下载本仓库，或至少拿到这三个文件到同一文件夹：
   - `repair-antigravity.bat`
   - `repair-antigravity.ps1`
   - `start-antigravity.vbs`（模板；修复脚本会再生成一份到安装目录）
2. **先打开 Clash / 代理**（默认按 `http://127.0.0.1:7890`）。
3. 双击 `repair-antigravity.bat`。

脚本会：

- 查找 `Antigravity.exe`（常见路径）
- 找不到时尝试 `winget install --id Google.Antigravity --force`
- 在安装目录写入 `start-antigravity.vbs`
- 重建桌面快捷方式，目标指向该 VBS（静默，无黑窗）

### 代理端口不是 7890 时

CMD：

```bat
set PROXY_URL=http://127.0.0.1:7897
repair-antigravity.bat
```

或 PowerShell：

```powershell
powershell -ExecutionPolicy Bypass -File .\repair-antigravity.ps1 -ProxyUrl http://127.0.0.1:7897
```

## 修好后怎么开

点桌面上的 **Antigravity** / **Antigravity (Proxy)** 快捷方式即可。  
启动前请确保代理软件已运行。
