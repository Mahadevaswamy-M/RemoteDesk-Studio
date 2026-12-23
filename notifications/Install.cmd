@echo off
setlocal
cd /d "%~dp0"
where dotnet >nul 2>nul || (echo Install the .NET 8 SDK for Windows x64 first. & pause & exit /b 1)
set "dest=%LOCALAPPDATA%\RemoteDeskNotificationBridge"
dotnet publish NoticeBridge.csproj -c Release -o "%dest%" || (pause & exit /b 1)
copy /Y AppxManifest.xml "%dest%\" >nul
copy /Y logo.png "%dest%\" >nul
copy /Y small.png "%dest%\" >nul
powershell -NoProfile -Command "$ErrorActionPreference='Stop'; Add-AppxPackage -Register (Join-Path $env:dest 'AppxManifest.xml'); $p=Get-AppxPackage RemoteDesk.NoticeBridge; Start-Process explorer.exe ('shell:AppsFolder\'+$p.PackageFamilyName+'!Bridge')"
pause
