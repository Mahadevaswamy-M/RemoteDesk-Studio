$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
Set-Location $root
$mobile = Join-Path $root 'mobile'
$server = Join-Path $root 'server'
$agent = Join-Path $root 'agent'
$python = Join-Path $agent '.venv\Scripts\python.exe'
$stamp = Join-Path $agent '.venv\studio-ready'
$adb = Join-Path $env:LOCALAPPDATA 'Android\sdk\platform-tools\adb.exe'
$old = Join-Path $env:USERPROFILE 'Projects\RemoteDesk\mobile'
$sdk = Join-Path $env:USERPROFILE 'Downloads\flutter_windows_3.50.0-stable\flutter\bin'
if (Test-Path "$sdk\flutter.bat") { $env:Path = "$sdk;$env:Path" }

function Run-Checked($program, [string[]]$arguments) {
    & $program @arguments
    if ($LASTEXITCODE -ne 0) { throw "$program failed (exit $LASTEXITCODE). See its output above." }
}
function Install-Phone {
    Set-Location $mobile
    if (!(Test-Path 'build\app\outputs\flutter-apk\app-debug.apk')) { throw 'Build the phone app first using option 2.' }
    if (!(Test-Path $adb)) { throw "ADB missing at $adb" }
    Run-Checked $adb @('-d','install','-r','build\app\outputs\flutter-apk\app-debug.apk')
}
function Build-Phone {
    Set-Location $mobile
    if (!(Test-Path '.studio-project')) {
        $source = $old
        if (!(Test-Path "$source\android\gradlew.bat")) {
            $source = (Read-Host 'Path of your working Flutter mobile folder (Enter for a new Android scaffold)').Trim('"')
        }
        if (!$source) {
            $source = Join-Path ([IO.Path]::GetTempPath()) ('remotedesk-' + [guid]::NewGuid())
            Run-Checked 'flutter.bat' @('create','--platforms=android','--project-name=remotedesk_mobile',$source)
        }
        if (!(Test-Path "$source\android\gradlew.bat") -or !(Test-Path "$source\pubspec.yaml")) { throw 'Select the Flutter project containing pubspec.yaml and android.' }
        if ((Resolve-Path $source).Path -eq $mobile) { throw 'Select the previous working project as the import source.' }
        & robocopy "$source\android" "$mobile\android" /E /XJ /XD .gradle .cxx build .kotlin /NFL /NDL /NJH /NJS /NP
        if ($LASTEXITCODE -ge 8) { throw 'Could not copy the working Android scaffold.' }
        Copy-Item "$source\pubspec.yaml" "$mobile\pubspec.yaml"
        foreach ($item in @('pubspec.lock','.metadata','assets','fonts')) {
            if (Test-Path "$source\$item") { Copy-Item "$source\$item" $mobile -Recurse -Force }
        }
        Set-Content '.studio-project' 'Project copied'
    }
    Copy-Item "$PSScriptRoot\AndroidManifest.debug.xml" 'android\app\src\debug\AndroidManifest.xml' -Force
    $res = Join-Path $mobile 'android\app\src\main\res'
    foreach ($density in Get-ChildItem "$PSScriptRoot\icons" -Directory) {
        $dest = Join-Path $res $density.Name
        New-Item $dest -ItemType Directory -Force | Out-Null
        Copy-Item "$($density.FullName)\remotedesk_icon.png" $dest -Force
    }
    $manifest = Join-Path $mobile 'android\app\src\main\AndroidManifest.xml'
    $doc = New-Object System.Xml.XmlDocument
    $doc.PreserveWhitespace = $true
    $doc.Load($manifest)
    $app = $doc.SelectSingleNode('/manifest/application')
    $ns = 'http://schemas.android.com/apk/res/android'
    [void]$app.SetAttribute('icon',$ns,'@mipmap/remotedesk_icon')
    [void]$app.SetAttribute('roundIcon',$ns,'@mipmap/remotedesk_icon')
    [void]$app.SetAttribute('label',$ns,'RemoteDesk')
    $doc.Save($manifest)
    Run-Checked 'flutter.bat' @('pub','get')
    Run-Checked 'flutter.bat' @('build','apk','--debug')
    Install-Phone
}
function Health {
    try { Invoke-RestMethod 'http://127.0.0.1:5000/health' -TimeoutSec 2 }
    catch { return $null }
}
function Start-Host {
    $health = Health
    if ($health -and $health.edition -ne 'studio') { throw 'Close the previous RemoteDesk server on port 5000, then choose 1 again.' }
    if (!$health) {
        Set-Location $server
        if (!(Test-Path 'node_modules\.studio-ready')) {
            Run-Checked 'npm.cmd' @('ci','--no-audit','--no-fund')
            Set-Content 'node_modules\.studio-ready' 'Ready'
        }
        if (!(Test-Path '.device-id')) {
            $previous = Join-Path $env:USERPROFILE 'Projects\RemoteDesk_Unified\server\.device-id'
            if (Test-Path $previous) { Copy-Item $previous '.device-id' }
            else {
                $previous = (Read-Host 'Previous RemoteDesk_Unified folder for session history (Enter for a new laptop record)').Trim('"')
                if ($previous) { Copy-Item (Join-Path $previous 'server\.device-id') '.device-id' }
            }
        }
        Start-Process 'node.exe' -WorkingDirectory $server -ArgumentList 'server.js'
        for ($i=0; $i -lt 20 -and !$health; $i++) { Start-Sleep -Milliseconds 400; $health = Health }
        if ($health.edition -ne 'studio') { throw 'The Studio server could not start. Check its terminal and port 5000.' }
    }
    if (!(Test-Path $python)) { Run-Checked 'py' @('-m','venv',(Join-Path $agent '.venv')) }
    if (!(Test-Path $stamp)) {
        Run-Checked $python @('-m','pip','install','-r',(Join-Path $agent 'requirements.txt'))
        Set-Content $stamp 'Ready'
    }
    if (!$health.agentOnline) { Start-Process $python -WorkingDirectory $agent -ArgumentList 'agent.py' }
    Start-Process 'http://localhost:5000'
    Write-Host 'Approve VIEW or CONTROL in the agent window. Keep the server and agent windows open.'
    if ($health.database -ne 'connected') { Write-Host 'MongoDB is connecting or unavailable. The MongoDB Windows service must be running for pairing.' }
}

while ($true) {
    Set-Location $root
    Write-Host "`nRemoteDesk Studio`n  1  Start host and open website`n  2  Build and install phone app`n  3  Install already-built APK`n  Q  Quit launcher"
    $choice = Read-Host 'Choose'
    try {
        switch ($choice) {
            '1' { Start-Host }
            '2' { Build-Phone }
            '3' { Install-Phone }
            'q' { exit 0 }
        }
    } catch { Write-Host $_.Exception.Message -ForegroundColor Yellow }
}
