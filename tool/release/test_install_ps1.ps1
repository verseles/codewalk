Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path

# Everything the scripts touch lives here, never in the real profile. The user
# PATH and the shortcut, which no variable redirects, are replaced below.
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ("codewalk-ps1-" + [Guid]::NewGuid().ToString("N"))
$realEnvironment = @{ LOCALAPPDATA = $env:LOCALAPPDATA; APPDATA = $env:APPDATA }
$env:LOCALAPPDATA = Join-Path $sandbox "Local"
$env:APPDATA = Join-Path $sandbox "Roaming"
New-Item -ItemType Directory -Force -Path $env:LOCALAPPDATA, $env:APPDATA | Out-Null
$env:CODEWALK_INSTALLER_SOURCE_ONLY = "1"
. (Join-Path $repoRoot "install.ps1")
$RunOnceKey = "HKCU:\Software\CodeWalk-no-such-key"

function Assert-Equal($Actual, $Expected, [string]$Label) {
  if ($Actual -ne $Expected) {
    throw "Assertion failed ($Label): expected '$Expected', got '$Actual'"
  }
}

function Assert-Throws([scriptblock]$Block, [string]$Pattern, [string]$Label) {
  try {
    & $Block | Out-Null
  } catch {
    if ($_.Exception.Message -match $Pattern) {
      return
    }
    throw "Assertion failed ($Label): exception '$($_.Exception.Message)' did not match '$Pattern'"
  }
  throw "Assertion failed ($Label): expected exception matching '$Pattern'"
}

function New-FakeRelease([string]$Tag, [bool]$Draft = $false, [bool]$Prerelease = $false) {
  return [PSCustomObject]@{
    tag_name   = $Tag
    draft      = $Draft
    prerelease = $Prerelease
    assets     = @(
      [PSCustomObject]@{
        name                 = "codewalk-windows-x64.zip"
        browser_download_url = "https://github.com/verseles/codewalk/releases/download/$Tag/codewalk-windows-x64.zip"
      }
    )
  }
}

# 1. Channel tag major validation
Assert-Equal (Get-ChannelTagMajor "v2.0.0" "stable") "2" "stable v2.0.0"
Assert-Equal (Get-ChannelTagMajor "v1.265.1" "v1") "1" "v1 v1.265.1"
Assert-Equal (Get-ChannelTagMajor "v2.0.0" "v1") $null "v1 refuses v2"
Assert-Equal (Get-ChannelTagMajor "v2.0.0-beta.31" "beta") "2" "beta accepts beta"
Assert-Equal (Get-ChannelTagMajor "v2.0.0" "beta") "2" "beta accepts final v2"

# 2. Selection and graduation
$releases = @(
  (New-FakeRelease "v1.265.1"),
  (New-FakeRelease "v2.0.0-beta.9" $false $true),
  (New-FakeRelease "v2.0.0-beta.31" $false $true),
  (New-FakeRelease "v2.0.0-beta.32" $true $true),
  (New-FakeRelease "v1.266.0-native.1" $false $true),
  (New-FakeRelease "v2.0.0")
)

$v1Pick = Select-ReleaseForChannel -Releases $releases -Channel "v1"
Assert-Equal $v1Pick.tag_name "v1.265.1" "v1 picks highest v1"

$betaGraduate = Select-ReleaseForChannel -Releases $releases -Channel "beta"
Assert-Equal $betaGraduate.tag_name "v2.0.0" "beta graduates to v2.0.0"

$betasOnly = @(
  (New-FakeRelease "v1.265.1"),
  (New-FakeRelease "v2.0.0-beta.9" $false $true),
  (New-FakeRelease "v2.0.0-beta.31" $false $true)
)
$betaPick = Select-ReleaseForChannel -Releases $betasOnly -Channel "beta"
Assert-Equal $betaPick.tag_name "v2.0.0-beta.31" "beta picks highest beta when no final v2"

# 3. Major policy consent gate
$v1State = [PSCustomObject]@{ InstalledMajor = "1"; InstalledVersion = "v1.265.1" }
$v2Target = [PSCustomObject]@{ Tag = "v2.0.0"; TargetMajor = "2" }
Assert-Throws { Assert-MajorPolicy -State $v1State -Target $v2Target -Migration "none" } "CODEWALK_MIGRATION='accept-v2'" "refuse v1->v2 without consent"
Assert-MajorPolicy -State $v1State -Target $v2Target -Migration "accept-v2"

$v2State = [PSCustomObject]@{ InstalledMajor = "2"; InstalledVersion = "v2.0.0" }
$v1Target = [PSCustomObject]@{ Tag = "v1.265.1"; TargetMajor = "1" }
Assert-Throws { Assert-MajorPolicy -State $v2State -Target $v1Target -Migration "accept-v2" } "cannot replace" "refuse v2->v1 downgrade"

# 4. Empty page ($null in PowerShell 5.1) after a full page terminates pagination cleanly
$ReleasePageSize = 2
function Invoke-GitHubReleaseApi([string]$Path) {
  if ($Path -eq "releases?per_page=2&page=1") {
    return @(
      (New-FakeRelease "v2.0.0-beta.31" $false $true),
      (New-FakeRelease "v2.0.0")
    )
  }
  if ($Path -eq "releases?per_page=2&page=2") {
    return $null
  }
  throw "Unexpected API path: $Path"
}
$req = [PSCustomObject]@{ Contract = ""; RequestedChannel = "beta"; RequestedVersion = ""; Migration = "none" }
$st = [PSCustomObject]@{ InstalledVersion = "v2.0.0-beta.31"; ExistingInstall = $true; InstalledMajor = "2"; Channel = "beta" }
$resolved = Resolve-TargetRelease -Request $req -State $st
Assert-Equal $resolved.Tag "v2.0.0" "null empty page still resolves v2.0.0"
Assert-Equal $resolved.Channel "stable" "null empty page graduates beta channel to stable"

# 5. The user PATH: any number of entries, stored as it was
$script:userPath = ""
$script:pathWrites = 0
function Get-UserPath { return $script:userPath }
function Set-UserPath([string]$Value) { $script:userPath = $Value; $script:pathWrites++ }
function New-StartMenuShortcut([string]$TargetExePath) { $script:shortcut = $TargetExePath }
foreach ($case in @(
    @("", "C:\cw"),
    @("C:\one", "C:\one;C:\cw"),
    @("%USERPROFILE%\bin;C:\two;", "%USERPROFILE%\bin;C:\two;C:\cw"),
    @("C:\CW\", "C:\CW\")
  )) {
  $script:userPath = $case[0]
  Add-ToUserPath -PathEntry "C:\cw"
  Assert-Equal $script:userPath $case[1] "PATH from '$($case[0])'"
}
$script:userPath = ""

# 6. A whole installation, from packages that never leave this machine
$ReleasePageSize = 100
$packages = Join-Path $sandbox "packages"
$script:urls = @{}
$script:releases = @{}

function Add-Package([string]$Tag, [string]$Tamper = "") {
  $source = Join-Path $packages "$Tag-src"
  New-Item -ItemType Directory -Force -Path (Join-Path $source "data") | Out-Null
  Copy-Item (Join-Path $env:SystemRoot "System32\PING.EXE") (Join-Path $source "codewalk.exe")
  Set-Content -Path (Join-Path $source "data\build.txt") -Value $Tag -NoNewline
  $zip = Join-Path $packages "$Tag.zip"
  Compress-Archive -Path "$source\*" -DestinationPath $zip -Force
  $sha = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
  $manifestTag = if ($Tamper -eq "tag") { "v9.9.9" } else { $Tag }
  $manifest = Join-Path $packages "$Tag.json"
  $sums = Join-Path $packages "$Tag.sums"
  $listed = if ($Tamper -eq "sums") { "0" * 64 } else { $sha }
  Set-Content -Path $manifest -Value "{`"schema`":1,`"tag`":`"$manifestTag`",`"assets`":{`"codewalk-windows-x64.zip`":{`"sha256`":`"$sha`"}}}"
  Set-Content -Path $sums -Value "$listed  codewalk-windows-x64.zip"
  if ($Tamper -eq "zip") { Add-Content -Path $zip -Value "x" }
  $release = New-FakeRelease $Tag
  $base = "https://github.com/verseles/codewalk/releases/download/$Tag"
  $script:urls["$base/codewalk-windows-x64.zip"] = $zip
  if ($Tag -like "v1.*") {
    if ($Tamper -ne "digest") {
      $release.assets[0] | Add-Member -NotePropertyName digest -NotePropertyValue "sha256:$sha"
    }
  }
  else {
    $script:urls["$base/release-manifest.json"] = $manifest
    $script:urls["$base/SHA256SUMS"] = $sums
    $release.assets += [PSCustomObject]@{ name = "release-manifest.json"; browser_download_url = "$base/release-manifest.json" }
    $release.assets += [PSCustomObject]@{ name = "SHA256SUMS"; browser_download_url = "$base/SHA256SUMS" }
  }
  $script:releases[$Tag] = $release
}

function Invoke-GitHubReleaseApi([string]$Path) {
  $tag = $Path -replace "^releases/tags/", ""
  if (-not $script:releases.ContainsKey($tag)) { throw "Unexpected API path: $Path" }
  return $script:releases[$tag]
}
function Save-Url([string]$Uri, [string]$Path) {
  if (-not $script:urls.ContainsKey($Uri)) { throw "Unexpected download: $Uri" }
  Copy-Item $script:urls[$Uri] $Path
}
function Get-WindowsArchitecture { return "X64" }

function Install([string]$Tag, [string]$Mode = "install", [string]$Channel = "stable") {
  $script:InstallMode = $Mode
  $env:CODEWALK_VERSION = $Tag
  $env:CODEWALK_CHANNEL = $Channel
  Invoke-CodeWalkInstallMain 6>$null
}
function Assert-Installed([string]$Tag, [string]$Label) {
  Assert-Equal (Get-InstalledVersion) $Tag "$Label (marker)"
  Assert-Equal (Get-Content (Join-Path $InstallDir "data\build.txt") -Raw) $Tag "$Label (files)"
  Assert-Equal (Test-Path $BackupDir) $false "$Label (no backup left)"
  Assert-Equal (Test-Path $LockFile) $false "$Label (no lock left)"
}

New-Item -ItemType Directory -Force -Path $packages | Out-Null
Add-Package "v2.1.0"
Add-Package "v2.2.0"
Add-Package "v2.3.0" "zip"
Add-Package "v2.4.0" "sums"
Add-Package "v2.5.0" "tag"
Add-Package "v1.5.0"
Add-Package "v1.6.0" "digest"

$running = $null
$held = $null
try {
  $script:userPath = "C:\only"
  Install "v2.1.0"
  Assert-Installed "v2.1.0" "first installation with one PATH entry"
  Assert-Equal $script:userPath "C:\only;$InstallDir" "PATH after the installation"
  Assert-Equal $script:shortcut $BinaryPath "Start Menu shortcut"

  Install "v2.2.0"
  Assert-Installed "v2.2.0" "update"

  # Nothing that cannot be checked is installed.
  Assert-Throws { Install "v2.3.0" } "does not match the checksum" "changed package"
  Assert-Throws { Install "v2.4.0" } "do not agree" "checksum list and manifest differ"
  Assert-Throws { Install "v2.5.0" } "do not agree" "manifest of another release"
  Assert-Installed "v2.2.0" "after refused packages"

  # Neither PATH nor shortcut failures undo an installation.
  function Set-UserPath([string]$Value) { throw "registry" }
  $script:userPath = ""
  Install "v2.1.0"
  Assert-Installed "v2.1.0" "PATH that cannot be written"
  function Set-UserPath([string]$Value) { $script:userPath = $Value }

  # A file in use: the previous version stays whole.
  $held = [IO.File]::Open((Join-Path $InstallDir "data\build.txt"), "Open", "Read", "Read")
  $realMove = ${function:Move-Directory}
  function Move-Directory([string]$From, [string]$To, [int]$Seconds = 1) { & $realMove -From $From -To $To -Seconds 1 }
  Assert-Throws { Install "v2.2.0" } "is using" "locked installation"
  $held.Dispose(); $held = $null
  Assert-Installed "v2.1.0" "after a locked installation"

  # The new files cannot take their place: the old ones come back.
  function Move-Directory([string]$From, [string]$To, [int]$Seconds = 1) {
    if ($From -eq $StagePayloadDir) { throw "disk" }
    & $realMove -From $From -To $To -Seconds 1
  }
  Assert-Throws { Install "v2.2.0" } "previous version was kept" "failed swap"
  Assert-Installed "v2.1.0" "after a failed swap"
  Set-Item function:Move-Directory $realMove

  # Power lost between the two renames, then the script again.
  [IO.Directory]::Move($InstallDir, $BackupDir)
  Assert-Throws { Install "v2.3.0" } "does not match" "refused after an interruption"
  Assert-Installed "v2.1.0" "restored after an interruption"
  # And after both, before the new version showed itself.
  [IO.Directory]::Move($InstallDir, $BackupDir)
  if (Test-Path $StagePayloadDir) { Remove-Item -Recurse -Force $StagePayloadDir }
  New-Item -ItemType Directory -Force -Path $InstallDir, $StageRoot | Out-Null
  Set-Content $PendingVersionFile "v2.2.0" -NoNewline
  Assert-Throws { Install "v2.3.0" } "does not match" "refused after an unconfirmed update"
  Assert-Installed "v2.1.0" "restored after an unconfirmed update"
  # A leftover beside an update that only waits is not the version to go back to.
  New-Item -ItemType Directory -Force -Path $BackupDir, $StagePayloadDir | Out-Null
  Set-Content (Join-Path $BackupDir "codewalk.exe") "old"
  Set-Content $PendingVersionFile "v2.2.0" -NoNewline
  Assert-Throws { Install "v2.3.0" } "does not match" "refused beside a waiting update"
  Assert-Equal (Get-InstalledVersion) "v2.1.0" "a waiting update is no interruption"
  Remove-Item -Recurse -Force $BackupDir

  # An older installer could stop before its marker: still CodeWalk 2.
  Remove-Item $VersionFile
  function Get-BinaryMajor { return 2 }
  Install "v2.2.0"
  Assert-Installed "v2.2.0" "installation without a marker"

  # CodeWalk open: refused, and never stopped.
  $running = Start-Process -FilePath $BinaryPath -ArgumentList "-n", "120", "127.0.0.1" -WindowStyle Hidden -PassThru
  Assert-Throws { Install "v2.1.0" } "CodeWalk is open" "running CodeWalk"
  # CodeWalk 1 stages while it runs, and applies once it closed.
  Install "v2.1.0" "stage"
  Assert-Equal (Get-InstalledVersion) "v2.2.0" "staging leaves the installation alone"
  Assert-Throws { Wait-ForCodeWalkExit -ProcessId 0 -Seconds 1 } "still open" "apply never stops CodeWalk"
  Assert-Equal $running.HasExited $false "CodeWalk still runs"
  $running.Kill(); $running.WaitForExit(); $running = $null
  Install "" "apply" ""
  Assert-Installed "v2.1.0" "staged update"
  Assert-Throws { Install "" "apply" "" } "No staged" "nothing left to apply"

  # CodeWalk 1 packages: GitHub's digest or nothing.
  Remove-Item -Recurse -Force $InstallDir
  Install "v1.5.0" "install" "v1"
  Assert-Installed "v1.5.0" "CodeWalk 1"
  Assert-Throws { Install "v1.6.0" "install" "v1" } "publishes no checksum" "CodeWalk 1 without a digest"

  # One at a time.
  $held = Enter-InstallLock
  Assert-Throws { Install "v1.5.0" "install" "v1" } "Another CodeWalk" "two at once"
  $held.Dispose(); $held = $null

  # `irm | iex`: a failure leaves the terminal open and its preferences alone.
  $shell = (Get-Process -Id $PID).Path
  foreach ($name in @("install.ps1", "uninstall.ps1")) {
    $file = Join-Path $repoRoot $name
    $probe = @"
`$env:CODEWALK_INSTALLER_SOURCE_ONLY = ''
`$env:CODEWALK_INSTALL_MODE = 'apply'
`$env:CODEWALK_PARENT_PID = ''
`$held = [IO.File]::Open((Join-Path '$InstallDir' 'hold.txt'), 'OpenOrCreate', 'ReadWrite', 'None')
`$text = [IO.File]::ReadAllText('$file')
try { Invoke-Expression `$text } catch { 'failed: ' + `$_.Exception.Message }
`$undefined = `$notDefinedAnywhere
"survived `$ErrorActionPreference"
"@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($probe))
    $said = (& $shell -NoProfile -EncodedCommand $encoded 2>$null) -join "`n"
    if ($said -notmatch "(?s)failed: .+survived Continue") { throw "Assertion failed ($name in a session): $said" }
  }
  Assert-Installed "v1.5.0" "after the session checks"

  # Uninstalling, with the same stand-ins for the profile.
  $getPath = ${function:Get-UserPath}; $setPath = ${function:Set-UserPath}
  . (Join-Path $repoRoot "uninstall.ps1")
  Set-Item function:Get-UserPath $getPath; Set-Item function:Set-UserPath $setPath
  $RunOnceKey = "HKCU:\Software\CodeWalk-no-such-key"
  $held = Enter-InstallLock
  Assert-Throws { Invoke-CodeWalkUninstallMain } "update is running" "uninstalling during an update"
  $held.Dispose(); $held = $null
  Remove-Item $LockFile
  Assert-Installed "v1.5.0" "after a refused uninstallation"
  # An agent still runs from the tools: all the rest goes, and they wait.
  $shellCopy = Join-Path $env:LOCALAPPDATA "CodeWalk.tools\36b26692\busybox64u.exe"
  New-Item -ItemType Directory -Force -Path (Split-Path $shellCopy) | Out-Null
  Copy-Item (Join-Path $env:SystemRoot "System32\PING.EXE") $shellCopy
  $running = Start-Process -FilePath $shellCopy -ArgumentList "-n", "120", "127.0.0.1" -WindowStyle Hidden -PassThru
  $script:atRestart = @()
  function Register-RebootDelete([string]$Path) { $script:atRestart += $Path }
  $script:userPath = "%USERPROFILE%\bin;$InstallDir;C:\two"
  Invoke-CodeWalkUninstallMain 6>$null
  Assert-Equal $running.HasExited $false "the agent still runs"
  Assert-Equal (($script:atRestart | Split-Path -Leaf) -join "|") "busybox64u.exe|36b26692|CodeWalk.tools" "left for the restart"
  $running.Kill(); $running.WaitForExit(); $running = $null
  Assert-Equal (Test-Path $InstallDir) $false "uninstalled"
  Assert-Equal $script:userPath "%USERPROFILE%\bin;C:\two" "PATH after uninstalling"
  # Once it ended, the script again removes them.
  for ($try = 0; (Test-Path $ToolsDir) -and $try -lt 20; $try++) {
    Invoke-CodeWalkUninstallMain 6>$null
    Start-Sleep -Milliseconds 250
  }
  Assert-Equal (Test-Path $ToolsDir) $false "tools removed"
}
finally {
  if ($held) { $held.Dispose() }
  if ($running) { $running.Kill() }
  $env:LOCALAPPDATA = $realEnvironment.LOCALAPPDATA
  $env:APPDATA = $realEnvironment.APPDATA
  Remove-Item -Recurse -Force $sandbox -ErrorAction SilentlyContinue
}

Write-Host "install.ps1 tests passed on PowerShell $($PSVersionTable.PSVersion)."
