# CodeWalk installer (Windows)
# Usage: irm https://raw.githubusercontent.com/<owner>/<repo>/main/install.ps1 | iex
#
# Release selection environment variables:
#   CODEWALK_CHANNEL          stable | v1 | beta (default: saved choice, then stable)
#   CODEWALK_VERSION          exact release tag to install instead of the newest one
#   CODEWALK_MIGRATION        none | accept-v2: consent to move CodeWalk 1 to 2
#   CODEWALK_UPDATE_CONTRACT  1 for app handoff (requires channel, version, migration)
#
# `iex` runs this in the session of whoever typed it: nothing here may call
# `exit`, which closes their terminal, or change the session's preferences.

$Repo = if ($env:CODEWALK_REPO) { $env:CODEWALK_REPO } else { "verseles/codewalk" }
$InstallDir = Join-Path $env:LOCALAPPDATA "CodeWalk"
$BackupDir = "$InstallDir.old"
$BinaryPath = Join-Path $InstallDir "codewalk.exe"
$VersionFile = Join-Path $InstallDir ".installed-version"
$ChannelFile = Join-Path $InstallDir ".installed-channel"
$StartMenuShortcutPath = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\CodeWalk.lnk"
$StageRoot = Join-Path $env:LOCALAPPDATA "CodeWalk.update"
$LockFile = "$StageRoot.lock"
$RunOnceKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce"
$StagePayloadDir = Join-Path $StageRoot "payload"
$PendingVersionFile = Join-Path $StageRoot ".pending-version"
$PendingChannelFile = Join-Path $StageRoot ".pending-channel"
$InstallMode = if ($env:CODEWALK_INSTALL_MODE) { $env:CODEWALK_INSTALL_MODE.ToLowerInvariant() } else { "install" }
$ReleasePageSize = 100
$ReleasePageLimit = 10

function Info([string]$Message) {
  Write-Host ":: $Message" -ForegroundColor Cyan
}

function Fail([string]$Message) {
  throw $Message
}

function Warn([string]$Message) {
  Write-Host ":: $Message" -ForegroundColor Yellow
}

function Get-WindowsArchitecture {
  $runtimeInfoType = [Type]::GetType("System.Runtime.InteropServices.RuntimeInformation", $false)
  if ($runtimeInfoType) {
    $osArchitectureProperty = $runtimeInfoType.GetProperty("OSArchitecture", [System.Reflection.BindingFlags]::Public -bor [System.Reflection.BindingFlags]::Static)
    if ($osArchitectureProperty) {
      try {
        $osArchitecture = $osArchitectureProperty.GetValue($null, $null)
        if ($osArchitecture) {
          return $osArchitecture.ToString().ToUpperInvariant()
        }
      }
      catch {
        # Ignore and use compatibility fallbacks below.
      }
    }
  }

  $processArchitecture = ""
  $wow64Architecture = ""
  if ($env:PROCESSOR_ARCHITECTURE) {
    $processArchitecture = $env:PROCESSOR_ARCHITECTURE.ToUpperInvariant()
  }
  if ($env:PROCESSOR_ARCHITEW6432) {
    $wow64Architecture = $env:PROCESSOR_ARCHITEW6432.ToUpperInvariant()
  }

  if ($processArchitecture -eq "ARM64" -or $wow64Architecture -eq "ARM64") {
    return "ARM64"
  }

  if ([Environment]::Is64BitOperatingSystem) {
    return "X64"
  }

  return "X86"
}

function Get-WindowsAssetCandidates {
  $arch = Get-WindowsArchitecture
  switch ($arch) {
    "X64" { return @("codewalk-windows-x64.zip") }
    "ARM64" {
      # Same-release x64 emulation only; never falls back to another release.
      return @("codewalk-windows-arm64.zip", "codewalk-windows-x64.zip")
    }
    default { Fail "Unsupported architecture: $arch" }
  }
}

function Get-PropertyValue($Object, [string]$Name) {
  if ($null -eq $Object) { return $null }
  $prop = $Object.PSObject.Properties[$Name]
  if ($null -eq $prop) { return $null }
  return $prop.Value
}

function Get-ChannelTagMajor([string]$Tag, [string]$Channel) {
  $num = "(?:0|[1-9][0-9]*)"
  if ($Channel -eq "beta") {
    if ($Tag -match "^v2\.0\.0-beta\.$num$") { return "2" }
    if ($Tag -match "^v?2\.$num\.$num$") { return "2" }
    return $null
  }
  if ($Tag -notmatch "^v?($num)\.$num\.$num$") {
    return $null
  }
  $major = $Matches[1]
  if ($Channel -eq "v1" -and $major -ne "1") {
    return $null
  }
  return $major
}

function Compare-VersionKey([string[]]$A, [string[]]$B) {
  for ($i = 0; $i -lt 5; $i++) {
    $x = "n" + $A[$i]
    $y = "n" + $B[$i]
    if ($x.Length -ne $y.Length) {
      return ($x.Length -gt $y.Length)
    }
    if ($x -ne $y) {
      return ([string]::CompareOrdinal($x, $y) -gt 0)
    }
  }
  return $false
}

function Get-VersionKeyForChannel($Release, [string]$Channel) {
  $tag = Get-PropertyValue $Release "tag_name"
  $draft = Get-PropertyValue $Release "draft"
  $prerelease = Get-PropertyValue $Release "prerelease"
  if ($tag -isnot [string] -or $draft -isnot [bool] -or $prerelease -isnot [bool]) {
    Fail "Malformed release metadata from GitHub."
  }
  if ($draft) { return $null }
  $num = "(?:0|[1-9][0-9]*)"
  if ($Channel -eq "beta") {
    if ($prerelease -and $tag -match "^v2\.0\.0-beta\.($num)$") {
      return @("2", "0", "0", "0", $Matches[1])
    }
    if ((-not $prerelease) -and $tag -match "^v?(2)\.($num)\.($num)$") {
      return @($Matches[1], $Matches[2], $Matches[3], "1", "0")
    }
    return $null
  }
  if ($prerelease) { return $null }
  if ($tag -notmatch "^v?($num)\.($num)\.($num)$") {
    return $null
  }
  if ($Channel -eq "v1" -and $Matches[1] -ne "1") {
    return $null
  }
  return @($Matches[1], $Matches[2], $Matches[3], "1", "0")
}

function Select-ReleaseForChannel([object[]]$Releases, [string]$Channel) {
  $bestRelease = $null
  $bestKey = $null
  foreach ($rel in $Releases) {
    $key = Get-VersionKeyForChannel -Release $rel -Channel $Channel
    if ($null -eq $key) { continue }
    if ($null -eq $bestKey -or (Compare-VersionKey -A $key -B $bestKey)) {
      $bestKey = $key
      $bestRelease = $rel
    }
  }
  return $bestRelease
}

function Read-InstallRequest {
  $contract = if ($env:CODEWALK_UPDATE_CONTRACT) { $env:CODEWALK_UPDATE_CONTRACT.Trim() } else { "" }
  $requestedChannel = if ($env:CODEWALK_CHANNEL) { $env:CODEWALK_CHANNEL.Trim().ToLowerInvariant() } else { "" }
  $requestedVersion = if ($env:CODEWALK_VERSION) { $env:CODEWALK_VERSION.Trim() } else { "" }
  $migration = if ($env:CODEWALK_MIGRATION) { $env:CODEWALK_MIGRATION.Trim().ToLowerInvariant() } else { "" }

  if ($contract -ne "") {
    if ($contract -ne "1") {
      Fail "Unsupported CODEWALK_UPDATE_CONTRACT: $contract"
    }
    if (-not $requestedChannel -or -not $requestedVersion -or -not $migration) {
      Fail "CODEWALK_UPDATE_CONTRACT=1 requires CODEWALK_CHANNEL, CODEWALK_VERSION and CODEWALK_MIGRATION"
    }
  }

  if ($requestedChannel -and @("stable", "v1", "beta") -notcontains $requestedChannel) {
    Fail "Unsupported CODEWALK_CHANNEL: $requestedChannel (use stable, v1 or beta)"
  }

  if (-not $migration) {
    $migration = "none"
  }
  elseif (@("none", "accept-v2") -notcontains $migration) {
    Fail "Unsupported CODEWALK_MIGRATION: $migration (use none or accept-v2)"
  }

  if ($requestedVersion -and $requestedVersion -notmatch "^[A-Za-z0-9._+-]+$") {
    Fail "Invalid CODEWALK_VERSION: $requestedVersion"
  }

  return [PSCustomObject]@{
    Contract         = $contract
    RequestedChannel = $requestedChannel
    RequestedVersion = $requestedVersion
    Migration        = $migration
  }
}

function Get-SavedChannel {
  if (-not (Test-Path $ChannelFile)) {
    return ""
  }
  try {
    $lines = @(Get-Content -Path $ChannelFile -ErrorAction Stop)
    if ($lines.Count -eq 0) { return "" }
    return $lines[0].Trim().ToLowerInvariant()
  }
  catch {
    return ""
  }
}

function Read-InstallState($Request) {
  $installedVersion = Get-InstalledVersion
  $existingInstall = [bool]($installedVersion -or (Test-Path $InstallDir) -or (Test-Path $BinaryPath))
  $installedMajor = $null
  if ($existingInstall) {
    if ($installedVersion -match "^v?([0-9]+)\.") {
      $installedMajor = $Matches[1]
    }
    elseif ((Get-BinaryMajor) -ge 2) {
      # An earlier installer could stop between the files and their marker.
      $installedMajor = [string](Get-BinaryMajor)
    }
    else {
      Warn "The installed CodeWalk version is unknown; treating it as CodeWalk 1"
      $installedMajor = "1"
    }
  }

  $savedChannel = Get-SavedChannel
  if ($savedChannel -and @("stable", "v1", "beta") -notcontains $savedChannel) {
    if (-not $Request.RequestedChannel) {
      Fail "Unreadable saved channel in $ChannelFile; set CODEWALK_CHANNEL to stable, v1 or beta"
    }
    $savedChannel = ""
  }

  $effectiveChannel = if ($Request.RequestedChannel) {
    $Request.RequestedChannel
  }
  elseif ($savedChannel) {
    $savedChannel
  }
  else {
    "stable"
  }

  return [PSCustomObject]@{
    InstalledVersion = $installedVersion
    ExistingInstall  = $existingInstall
    InstalledMajor   = $installedMajor
    Channel          = $effectiveChannel
  }
}

function Invoke-GitHubReleaseApi([string]$Path) {
  $uri = "https://api.github.com/repos/$Repo/$Path"
  try {
    return Invoke-RestMethod -Uri $uri -Headers @{ "User-Agent" = "codewalk-install"; "Accept" = "application/vnd.github+json" }
  }
  catch {
    Fail "Could not fetch release metadata from GitHub ($Path); check the network or the API rate limit."
  }
}

function Resolve-TargetRelease($Request, $State) {
  $channel = $State.Channel
  if ($Request.RequestedVersion) {
    $requested = $Request.RequestedVersion
    $release = Invoke-GitHubReleaseApi -Path "releases/tags/$requested"
    $tag = Get-PropertyValue $release "tag_name"
    $draft = Get-PropertyValue $release "draft"
    $prerelease = Get-PropertyValue $release "prerelease"
    if ($tag -isnot [string] -or $draft -isnot [bool] -or $prerelease -isnot [bool]) {
      Fail "Malformed release metadata for $requested"
    }
    if ($tag -ne $requested) {
      Fail "Release $requested was not found as an exact tag"
    }
    $expectedPrerelease = ($channel -eq "beta" -and $requested -match "^v2\.0\.0-beta\.")
    $targetMajor = Get-ChannelTagMajor -Tag $requested -Channel $channel
    if ($draft -or ($prerelease -ne $expectedPrerelease) -or $null -eq $targetMajor) {
      Fail "Release $requested is not a $channel release"
    }
    $resolvedChannel = if ($channel -eq "beta" -and (-not $expectedPrerelease)) { "stable" } else { $channel }
    return [PSCustomObject]@{
      Release     = $release
      Tag         = $tag
      TargetMajor = $targetMajor
      Channel     = $resolvedChannel
    }
  }

  if ($channel -eq "stable") {
    $release = Invoke-GitHubReleaseApi -Path "releases/latest"
    $selected = Select-ReleaseForChannel -Releases @($release) -Channel "stable"
    if ($null -eq $selected) {
      Fail "The latest release of $Repo is not a stable release"
    }
  }
  else {
    $allReleases = New-Object System.Collections.ArrayList
    $page = 1
    while ($true) {
      $batch = Invoke-GitHubReleaseApi -Path "releases?per_page=$ReleasePageSize&page=$page"
      if ($null -eq $batch) { break }
      $items = @($batch)
      if ($items.Count -eq 0) { break }
      foreach ($item in $items) {
        if ($null -ne $item) { [void]$allReleases.Add($item) }
      }
      if ($items.Count -lt $ReleasePageSize) { break }
      if ($page -ge $ReleasePageLimit) {
        Fail "More than $($ReleasePageSize * $ReleasePageLimit) releases; cannot prove the newest $channel release"
      }
      $page++
    }
    $selected = Select-ReleaseForChannel -Releases $allReleases.ToArray() -Channel $channel
    if ($null -eq $selected) {
      Fail "No $channel release of $Repo is available"
    }
  }

  $selectedTag = Get-PropertyValue $selected "tag_name"
  $targetMajor = Get-ChannelTagMajor -Tag $selectedTag -Channel $channel
  if ($null -eq $targetMajor) {
    Fail "Release $selectedTag is not a $channel release"
  }
  $resolvedChannel = if ($channel -eq "beta" -and $selectedTag -notmatch "^v2\.0\.0-beta\.") { "stable" } else { $channel }
  return [PSCustomObject]@{
    Release     = $selected
    Tag         = $selectedTag
    TargetMajor = $targetMajor
    Channel     = $resolvedChannel
  }
}

function Assert-MajorPolicy($State, $Target, [string]$Migration) {
  if ($null -eq $State.InstalledMajor) { return }
  if ($Target.TargetMajor -eq $State.InstalledMajor) { return }
  if ($State.InstalledMajor -eq "1" -and $Target.TargetMajor -eq "2") {
    if ($Migration -eq "accept-v2") { return }
    Fail ("CodeWalk $($Target.Tag) is CodeWalk 2, which works only with OpenCode 2 servers; " +
      "CodeWalk 1 servers stop working with it. Your installation was not changed. " +
      "To migrate, run again with `$env:CODEWALK_MIGRATION='accept-v2'. " +
      "To stay on CodeWalk 1, run again with `$env:CODEWALK_CHANNEL='v1'.")
  }
  Fail "CodeWalk $($Target.Tag) cannot replace the installed CodeWalk $($State.InstalledMajor) ($($State.InstalledVersion)); your installation was not changed."
}

# The user PATH as stored: reading it expanded would freeze every %VARIABLE%.
function Get-UserPath {
  $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Environment")
  if ($null -eq $key) { return "" }
  try {
    return [string]$key.GetValue("Path", "", [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
  }
  finally { $key.Close() }
}

function Set-UserPath([string]$Value) {
  $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("Environment")
  try {
    $kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
    if (@($key.GetValueNames()) -contains "Path") { $kind = $key.GetValueKind("Path") }
    $key.SetValue("Path", $Value, $kind)
  }
  finally { $key.Close() }
  # Writes nothing, but tells the open programs that the environment changed.
  [Environment]::SetEnvironmentVariable("CODEWALK_PATH_REFRESH", $null, "User")
}

function Add-ToUserPath([string]$PathEntry) {
  $current = Get-UserPath
  $wanted = $PathEntry.Trim().TrimEnd("\")
  $parts = @($current.Split(";") | Where-Object { $_.Trim() })
  if (@($parts | ForEach-Object { $_.Trim().TrimEnd("\") }) -contains $wanted) {
    return
  }
  Set-UserPath -Value ((@($parts) + $PathEntry) -join ";")
}

function New-StartMenuShortcut([string]$TargetExePath) {
  $shortcutDir = Split-Path -Parent $StartMenuShortcutPath
  New-Item -ItemType Directory -Force -Path $shortcutDir | Out-Null

  $shell = New-Object -ComObject WScript.Shell
  $shortcut = $shell.CreateShortcut($StartMenuShortcutPath)
  $shortcut.TargetPath = $TargetExePath
  # Not the installation: a program opened from there would hold its folder.
  $shortcut.WorkingDirectory = $HOME
  $shortcut.IconLocation = "$TargetExePath,0"
  $shortcut.Description = "CodeWalk"
  $shortcut.Save()
}

function Get-InstalledVersion {
  if (-not (Test-Path $VersionFile)) {
    return ""
  }

  try {
    return (Get-Content -Path $VersionFile -Raw).Trim()
  }
  catch {
    return ""
  }
}

function Get-BinaryMajor {
  if (-not (Test-Path $BinaryPath)) { return 0 }
  try { return [int](Get-Item $BinaryPath).VersionInfo.FileMajorPart } catch { return 0 }
}

function Get-PendingVersion {
  if (-not (Test-Path $PendingVersionFile)) {
    return ""
  }

  try {
    return (Get-Content -Path $PendingVersionFile -Raw).Trim()
  }
  catch {
    return ""
  }
}

# The CodeWalk processes that run from the install directory. One whose path
# cannot be read, as an elevated one, counts: it may be there.
function Get-RunningCodeWalk {
  $prefix = "$InstallDir\"
  return @(Get-Process -Name "codewalk" -ErrorAction SilentlyContinue | Where-Object {
      $path = $null
      try { $path = $_.Path } catch { $path = $null }
      (-not $path) -or $path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
    })
}

function Assert-NotRunning {
  if (@(Get-RunningCodeWalk).Count -gt 0) {
    Fail "CodeWalk is open. Close every CodeWalk window and run this command again; nothing was changed."
  }
}

# Waits for the CodeWalk that asked for the update, then for any other one.
# None is ever stopped: it may hold work that was not sent.
function Wait-ForCodeWalkExit([int]$ProcessId, [int]$Seconds = 60) {
  $deadline = (Get-Date).AddSeconds($Seconds)
  if ($ProcessId -gt 0) {
    Info "Waiting for CodeWalk process $ProcessId to exit before applying update"
    Wait-Process -Id $ProcessId -Timeout $Seconds -ErrorAction SilentlyContinue
  }
  while (@(Get-RunningCodeWalk).Count -gt 0) {
    if ((Get-Date) -ge $deadline) {
      Fail "CodeWalk is still open; nothing was changed."
    }
    Start-Sleep -Milliseconds 500
  }
}

# One installer or updater at a time.
function Enter-InstallLock {
  try {
    return [IO.File]::Open($LockFile, "OpenOrCreate", "ReadWrite", "None")
  }
  catch {
    Fail "Another CodeWalk installation or update is running."
  }
}

# A swap that was cut short left the previous version beside its place.
function Restore-InterruptedInstall {
  # With the mark still there and its payload moved into place, that version
  # never showed itself. A mark beside its payload is an update not applied yet.
  $unconfirmed = (Test-Path $PendingVersionFile) -and
    (-not (Test-Path $StagePayloadDir)) -and @(Get-RunningCodeWalk).Count -eq 0
  if ((Test-Path (Join-Path $BackupDir "codewalk.exe")) -and
    ((-not (Test-Path $InstallDir)) -or $unconfirmed)) {
    Info "Restoring the CodeWalk an interrupted update moved aside"
    if (Test-Path $InstallDir) {
      $rejected = Join-Path $StageRoot "rejected"
      if (Test-Path $rejected) { Remove-Item -Recurse -Force -Path $rejected }
      Move-Directory -From $InstallDir -To $rejected
    }
    Move-Directory -From $BackupDir -To $InstallDir
  }
  Remove-ItemProperty -Path $RunOnceKey -Name "CodeWalkUpdate" -ErrorAction SilentlyContinue
}

# A rename: it happens whole or not at all. Antivirus and the search index
# may hold a new file for a moment.
function Move-Directory([string]$From, [string]$To, [int]$Seconds = 15) {
  $deadline = (Get-Date).AddSeconds($Seconds)
  while ($true) {
    try {
      [IO.Directory]::Move($From, $To)
      return
    }
    catch {
      if ((Get-Date) -ge $deadline) { throw }
      Start-Sleep -Milliseconds 250
    }
  }
}

function Save-Url([string]$Uri, [string]$Path) {
  if ($Uri -notmatch "^https://") { Fail "Refusing to download over an unprotected address: $Uri" }
  Invoke-WebRequest -Uri $Uri -OutFile $Path -UseBasicParsing
}

function Get-ReleaseAsset($Release, [string]$Name) {
  $assets = Get-PropertyValue $Release "assets"
  if ($null -eq $assets) { return $null }
  $found = @(@($assets) | Where-Object { (Get-PropertyValue $_ "name") -ceq $Name })
  if ($found.Count -ne 1) { return $null }
  return $found[0]
}

# The SHA-256 the release publishes for [Asset]. CodeWalk 2 releases carry a
# manifest and a checksum list, which must agree; CodeWalk 1 ones have neither,
# and GitHub's own digest of the file stands in.
function Get-ExpectedSha256($Target, [string]$Asset, [string]$TempDir) {
  $sha = "[0-9a-f]{64}"
  if ($Target.TargetMajor -eq "1") {
    $digest = [string](Get-PropertyValue (Get-ReleaseAsset $Target.Release $Asset) "digest")
    if ($digest -cnotmatch "^sha256:($sha)$") {
      Fail "$($Target.Tag) publishes no checksum for $Asset; it was not installed."
    }
    return $Matches[1]
  }
  $texts = @{}
  foreach ($name in @("release-manifest.json", "SHA256SUMS")) {
    $file = Get-ReleaseAsset $Target.Release $name
    if ($null -eq $file) { Fail "$($Target.Tag) has no $name; it was not installed." }
    $path = Join-Path $TempDir $name
    Save-Url -Uri (Get-PropertyValue $file "browser_download_url") -Path $path
    $texts[$name] = [IO.File]::ReadAllText($path)
  }
  $listed = @($texts["SHA256SUMS"] -split "`n" | ForEach-Object {
      if ($_.Trim() -cmatch "^($sha) [ *](.+)$" -and $Matches[2] -ceq $Asset) { $Matches[1] }
    })
  $manifest = $texts["release-manifest.json"] | ConvertFrom-Json
  $entry = Get-PropertyValue (Get-PropertyValue $manifest "assets") $Asset
  if ($listed.Count -ne 1 -or
    (Get-PropertyValue $manifest "schema") -ne 1 -or
    (Get-PropertyValue $manifest "tag") -cne $Target.Tag -or
    $null -eq $entry -or
    (Get-PropertyValue $entry "sha256") -cne $listed[0]) {
    Fail "The checksums of $($Target.Tag) do not agree; it was not installed."
  }
  return $listed[0]
}

function Complete-InstallIntegration {
  # CodeWalk works without either: a failure here is told, not fatal.
  try {
    Add-ToUserPath -PathEntry $InstallDir
  }
  catch {
    Warn "Could not add $InstallDir to your PATH: $($_.Exception.Message)"
  }

  try {
    New-StartMenuShortcut -TargetExePath $BinaryPath
    Info "Start Menu shortcut created at $StartMenuShortcutPath"
  }
  catch {
    Warn "Could not create Start Menu shortcut: $($_.Exception.Message)"
  }
}

function Save-StagedPackage([string]$ZipPath, [string]$Version, [string]$Channel = "stable") {
  if (Test-Path $StageRoot) {
    Remove-Item -Recurse -Force -Path $StageRoot -ErrorAction Stop
  }
  New-Item -ItemType Directory -Force -Path $StagePayloadDir | Out-Null

  Info "Extracting package to staging directory"
  Expand-Archive -Path $ZipPath -DestinationPath $StagePayloadDir -Force

  $stagedBinary = Join-Path $StagePayloadDir "codewalk.exe"
  $nestedBinary = Join-Path $StagePayloadDir "bin\codewalk.exe"
  if (-not (Test-Path $stagedBinary)) {
    if (-not (Test-Path $nestedBinary)) { Fail "codewalk.exe not found in archive." }
    Copy-Item -Force $nestedBinary $stagedBinary
  }
  Get-ChildItem -Path $StagePayloadDir -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

  # The markers travel with the files they describe.
  Set-Content -Path (Join-Path $StagePayloadDir ".installed-version") -Value $Version -NoNewline
  Set-Content -Path (Join-Path $StagePayloadDir ".installed-channel") -Value $Channel -NoNewline
  Set-Content -Path $PendingChannelFile -Value $Channel -NoNewline
  # Last: it says that the rest is whole.
  Set-Content -Path $PendingVersionFile -Value $Version -NoNewline
}

function Apply-StagedInstall {
  $pendingVersion = Get-PendingVersion
  if (-not $pendingVersion) {
    Fail "No staged CodeWalk update found."
  }
  if (-not (Test-Path $StagePayloadDir)) {
    Fail "Staged CodeWalk payload not found."
  }
  if ((Get-Content -Path (Join-Path $StagePayloadDir ".installed-version") -Raw -ErrorAction SilentlyContinue) -ne $pendingVersion) {
    Fail "The staged CodeWalk update is not whole; run the installer again."
  }

  $replaces = Test-Path $InstallDir
  if ($replaces) {
    if (Test-Path $BackupDir) { Remove-Item -Recurse -Force -Path $BackupDir -ErrorAction Stop }
    try {
      Move-Directory -From $InstallDir -To $BackupDir
    }
    catch {
      Fail "A program is using $InstallDir. Close CodeWalk and any terminal open there, then try again; nothing was changed."
    }
  }
  try {
    Move-Directory -From $StagePayloadDir -To $InstallDir
  }
  catch {
    $reason = $_.Exception.Message
    if ($replaces) { Move-Directory -From $BackupDir -To $InstallDir }
    Fail "Could not put CodeWalk $pendingVersion in place, and the previous version was kept: $reason"
  }

  # First: with it, the backup would be taken for an unfinished update.
  Remove-Item -Force -Path $PendingVersionFile -ErrorAction SilentlyContinue
  Complete-InstallIntegration
  foreach ($leftover in @($BackupDir, $StageRoot)) {
    if (Test-Path $leftover) {
      Remove-Item -Recurse -Force -Path $leftover -ErrorAction SilentlyContinue
    }
  }
  Info "CodeWalk update applied at $InstallDir ($pendingVersion)"
}

function Open-AfterApply {
  if ($env:CODEWALK_RELAUNCH -eq "1" -and (Test-Path $BinaryPath) -and @(Get-RunningCodeWalk).Count -eq 0) {
    Start-Process -FilePath $BinaryPath -WorkingDirectory $HOME
  }
}

# CodeWalk 1 asks for this after a `stage`, as it closes.
function Invoke-ApplyMode {
  $parentPid = 0
  if ($env:CODEWALK_PARENT_PID) {
    try { $parentPid = [int]$env:CODEWALK_PARENT_PID } catch { $parentPid = 0 }
  }
  try {
    Wait-ForCodeWalkExit -ProcessId $parentPid
    Apply-StagedInstall
  }
  finally {
    Open-AfterApply
  }
}

function Invoke-CodeWalkInstallMain {
  Set-StrictMode -Version Latest
  $ErrorActionPreference = "Stop"
  # Windows PowerShell draws its bar so often that downloads crawl.
  $ProgressPreference = "SilentlyContinue"
  $protocols = [Net.ServicePointManager]::SecurityProtocol
  try {
    $lock = Enter-InstallLock
  }
  catch {
    # CodeWalk 1 closed for this: it is opened again, as it was.
    if ($InstallMode -eq "apply") { Open-AfterApply }
    throw
  }
  try {
    if ($PSVersionTable.PSVersion.Major -lt 6) {
      [Net.ServicePointManager]::SecurityProtocol = $protocols -bor [Net.SecurityProtocolType]::Tls12
    }
    Restore-InterruptedInstall
    if ($InstallMode -eq "apply") {
      Invoke-ApplyMode
    }
    else {
      Invoke-InstallMode
    }
  }
  finally {
    [Net.ServicePointManager]::SecurityProtocol = $protocols
    $lock.Dispose()
    Remove-Item -Force -Path $LockFile -ErrorAction SilentlyContinue
  }
}

function Invoke-InstallMode {
  if ($InstallMode -ne "stage") { Assert-NotRunning }

  $assetCandidates = Get-WindowsAssetCandidates
  $request = Read-InstallRequest
  $state = Read-InstallState -Request $request

  Info "Resolving $($state.Channel) release from $Repo"
  $target = Resolve-TargetRelease -Request $request -State $state
  Assert-MajorPolicy -State $state -Target $target -Migration $request.Migration

  if ($state.InstalledVersion) {
    if ($state.InstalledVersion -eq $target.Tag) {
      Info "Reinstalling CodeWalk $($target.Tag) ($($target.Channel))"
    }
    else {
      Info "Updating CodeWalk from $($state.InstalledVersion) to $($target.Tag) ($($target.Channel))"
    }
  }
  elseif ($state.ExistingInstall) {
    Info "Existing installation detected. Installing $($target.Channel) release $($target.Tag)"
  }
  else {
    Info "Installing CodeWalk $($target.Tag) ($($target.Channel))"
  }

  $rawAssets = Get-PropertyValue $target.Release "assets"
  $releaseAssets = if ($null -eq $rawAssets) { @() } else { @($rawAssets) }
  $match = $null
  $asset = $null
  foreach ($candidate in $assetCandidates) {
    $found = $releaseAssets | Where-Object { (Get-PropertyValue $_ "name") -eq $candidate } | Select-Object -First 1
    if ($found) {
      $match = $found
      $asset = $candidate
      break
    }
  }

  if (-not $match) {
    $available = ($releaseAssets | ForEach-Object { Get-PropertyValue $_ "name" }) -join ", "
    $requested = $assetCandidates -join ", "
    Fail "None of the expected assets were found in $($target.Tag) ($requested). Available: $available"
  }

  $tmpRoot = Join-Path $env:TEMP ("codewalk-install-" + [Guid]::NewGuid().ToString("N"))
  $zipPath = Join-Path $tmpRoot $asset

  try {
    New-Item -ItemType Directory -Force -Path $tmpRoot | Out-Null

    Info "Downloading $asset from $Repo ($($target.Tag))"
    $expected = Get-ExpectedSha256 -Target $target -Asset $asset -TempDir $tmpRoot
    Save-Url -Uri (Get-PropertyValue $match "browser_download_url") -Path $zipPath
    if ((Get-FileHash -Path $zipPath -Algorithm SHA256).Hash -ne $expected) {
      Fail "$asset does not match the checksum of $($target.Tag); nothing was changed."
    }

    # It may have been opened during the download.
    if ($InstallMode -ne "stage") { Assert-NotRunning }
    Save-StagedPackage -ZipPath $zipPath -Version $target.Tag -Channel $target.Channel

    if ($InstallMode -eq "stage") {
      Write-Host ""
      Write-Host "CodeWalk update staged at $StageRoot ($($target.Tag))" -ForegroundColor Green
      Write-Host "Restart CodeWalk to apply the update."
      return
    }

    Assert-NotRunning
    Apply-StagedInstall

    Write-Host ""
    Write-Host "CodeWalk installed to $InstallDir ($($target.Tag), $($target.Channel))" -ForegroundColor Green
    Write-Host "Open a new terminal and run: codewalk"
    Write-Host "Or launch CodeWalk from the Start Menu."
  }
  finally {
    if (Test-Path $tmpRoot) {
      Remove-Item -Recurse -Force -Path $tmpRoot -ErrorAction SilentlyContinue
    }
  }
}

if ($env:CODEWALK_INSTALLER_SOURCE_ONLY -ne "1") {
  Invoke-CodeWalkInstallMain
}
