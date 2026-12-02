' Template launcher for Google Antigravity with process-level proxy env.
' Prefer running repair-antigravity.ps1 / repair-antigravity.bat — that writes
' a copy next to Antigravity.exe with the correct absolute paths.
'
' If you place this file manually, edit PROXY and EXE below.
Option Explicit
Dim shell, env, PROXY, EXE
PROXY = "http://127.0.0.1:7890"
EXE = CreateObject("WScript.Shell").ExpandEnvironmentStrings("%LOCALAPPDATA%\Programs\antigravity\Antigravity.exe")

Set shell = CreateObject("WScript.Shell")
Set env = shell.Environment("Process")
env("HTTP_PROXY") = PROXY
env("HTTPS_PROXY") = PROXY
env("http_proxy") = PROXY
env("https_proxy") = PROXY
env("ALL_PROXY") = PROXY
env("NO_PROXY") = "localhost,127.0.0.1,::1"
env("no_proxy") = "localhost,127.0.0.1,::1"

Dim fso
Set fso = CreateObject("Scripting.FileSystemObject")
If Not fso.FileExists(EXE) Then
  ' Fallback casing used by some installs
  EXE = shell.ExpandEnvironmentStrings("%LOCALAPPDATA%\Programs\Antigravity\Antigravity.exe")
End If
If Not fso.FileExists(EXE) Then
  MsgBox "Antigravity.exe not found." & vbCrLf & vbCrLf & _
    "Run repair-antigravity.bat first, or edit EXE in this script.", _
    vbCritical, "Antigravity launcher"
  WScript.Quit 1
End If

shell.Run """" & EXE & """", 1, False
