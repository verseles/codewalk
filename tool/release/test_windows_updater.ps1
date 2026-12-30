# Swaps fake CodeWalks with the real updater, in a folder of its own.
param([Parameter(Mandatory = $true)][string]$Updater)
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$box = Join-Path ([IO.Path]::GetTempPath()) ("codewalk updater " + [Guid]::NewGuid().ToString("N"))
$install = Join-Path $box "CodeWalk"
$backup = Join-Path $box "CodeWalk.old"
$update = Join-Path $box "CodeWalk.update"
$payload = Join-Path $update "payload"
$helper = Join-Path $update "codewalk_updater.exe"
$log = Join-Path $box "started.txt"
$stop = Join-Path $box "stop"
$runOnce = "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce"
$held = $null

function Assert-Equal($Actual, $Expected, [string]$Label) {
  if ($Actual -ne $Expected) { throw "Assertion failed ($Label): expected '$Expected', got '$Actual'" }
}
function Wait-Until([scriptblock]$Done, [string]$Label, [int]$Seconds = 60) {
  $deadline = (Get-Date).AddSeconds($Seconds)
  while (-not (& $Done)) {
    if ((Get-Date) -ge $deadline) { throw "Timed out: $Label" }
    Start-Sleep -Milliseconds 100
  }
}
function Stop-Fakes {
  Set-Content $stop ""
  Wait-Until { -not (Get-Process codewalk -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)".StartsWith($box) }) } "fakes to end"
  Remove-Item $stop
}
function New-Bundle([string]$Folder, [string]$Tag, [string]$Behavior = "frame") {
  New-Item -ItemType Directory -Force -Path (Join-Path $Folder "data") | Out-Null
  Copy-Item $fake (Join-Path $Folder "codewalk.exe")
  Set-Content (Join-Path $Folder ".installed-version") $Tag -NoNewline
  Set-Content (Join-Path $Folder "data\behavior.txt") $Behavior -NoNewline
}
# An installed v1 that is open and a v2 ready to take its place.
function Reset-Box([string]$Behavior = "frame") {
  Stop-Fakes
  foreach ($path in @($install, $backup, $update, $log)) {
    if (Test-Path $path) { Remove-Item -Recurse -Force $path }
  }
  New-Bundle $install "v2.1.0"
  New-Bundle $payload "v2.2.0" $Behavior
  Set-Content (Join-Path $update ".pending-version") "v2.2.0" -NoNewline
  Copy-Item $Updater $helper
  $script:app = Start-Process (Join-Path $install "codewalk.exe") -WorkingDirectory $install -PassThru
}
function Start-Updater { return Start-Process $helper -ArgumentList "--apply", $app.Id, "v2.2.0" -PassThru }
function Get-Answer {
  $file = Join-Path $update "answer"
  Wait-Until { Test-Path $file } "an answer"
  return (Get-Content $file -Raw)
}
function Get-Version { return (Get-Content (Join-Path $install ".installed-version") -Raw) }
function Get-Started { if (Test-Path $log) { return (Get-Content $log)[-1] } return "" }
function Assert-Clean([string]$Label) {
  Assert-Equal (Test-Path $backup) $false "$Label (backup)"
  Assert-Equal (Test-Path "$update.lock") $false "$Label (lock)"
  $value = Get-ItemProperty $runOnce -ErrorAction SilentlyContinue
  $left = $null -ne $value -and $null -ne $value.PSObject.Properties["CodeWalkUpdate"]
  Assert-Equal $left $false "$Label (RunOnce)"
}

New-Item -ItemType Directory -Force -Path $box | Out-Null
$source = Join-Path $box "fake.cs"
$fake = Join-Path $box "fake.exe"
Set-Content $source @'
using System; using System.Diagnostics; using System.IO; using System.Threading;
static class Fake {
  static int Main() {
    string here = AppDomain.CurrentDomain.BaseDirectory, box = Path.GetDirectoryName(here.TrimEnd('\\'));
    File.AppendAllText(Path.Combine(box, "started.txt"), File.ReadAllText(Path.Combine(here, ".installed-version")) + "\r\n");
    if (File.Exists(Path.Combine(box, "CodeWalk.update\\failed"))) File.WriteAllText(Path.Combine(box, "told-" + File.ReadAllText(Path.Combine(here, ".installed-version"))), "");
    if (File.ReadAllText(Path.Combine(here, "data\\behavior.txt")) == "crash") return 1;
    EventWaitHandle shown;
    if (EventWaitHandle.TryOpenExisting("Local\\CodeWalkFirstFrame-" + Process.GetCurrentProcess().Id, out shown)) shown.Set();
    while (!File.Exists(Path.Combine(box, "stop"))) Thread.Sleep(50);
    return 0;
  }
}
'@
& (Join-Path $env:SystemRoot "Microsoft.NET\Framework64\v4.0.30319\csc.exe") -nologo -target:winexe "-out:$fake" $source
if ($LASTEXITCODE -ne 0) { throw "The fake CodeWalk did not compile" }

try {
  # The update: nothing changes until the app closed.
  Reset-Box
  Set-Content (Join-Path $update "failed") "v2.2.0" -NoNewline
  $run = Start-Updater
  Assert-Equal (Get-Answer) "ready" "answer"
  Start-Sleep -Seconds 1
  Assert-Equal (Get-Version) "v2.1.0" "while the app is open"
  Assert-Equal $run.HasExited $false "waits for the app"
  $app.Kill()
  Wait-Until { $run.HasExited } "the update"
  Assert-Equal (Get-Version) "v2.2.0" "updated"
  Assert-Equal (Get-Started) "v2.2.0" "reopened"
  Assert-Equal (Test-Path (Join-Path $update "failed")) $false "no failure told"
  Assert-Equal (Test-Path (Join-Path $box "told-v2.2.0")) $false "the new version saw no old failure"
  Assert-Clean "updated"

  # Another window: refused before the app closes.
  Reset-Box
  $other = Start-Process (Join-Path $install "codewalk.exe") -PassThru
  $run = Start-Updater
  Assert-Equal (Get-Answer) "busy" "other window"
  Wait-Until { $run.HasExited } "the refusal"
  Assert-Equal $app.HasExited $false "the app stays open"
  Assert-Equal $other.HasExited $false "the other window stays open"
  Assert-Equal (Test-Path (Join-Path $update ".pending-version")) $true "still ready"

  # A CodeWalk from another folder is none of its business.
  Reset-Box
  New-Bundle (Join-Path $box "Elsewhere") "v2.0.0"
  $elsewhere = Start-Process (Join-Path $box "Elsewhere\codewalk.exe") -PassThru
  $run = Start-Updater
  Assert-Equal (Get-Answer) "ready" "a CodeWalk elsewhere"
  $app.Kill()
  Wait-Until { $run.HasExited } "the update beside another CodeWalk"
  Assert-Equal (Get-Version) "v2.2.0" "updated beside another CodeWalk"

  # A new version that does not start: the old one comes back, and says so.
  Reset-Box "crash"
  $run = Start-Updater
  Assert-Equal (Get-Answer) "ready" "before a bad version"
  $app.Kill()
  Wait-Until { $run.HasExited } "the way back"
  Assert-Equal (Get-Version) "v2.1.0" "the old version is back"
  Wait-Until { (Get-Started) -eq "v2.1.0" } "the old version to open"
  Assert-Equal (Get-Content (Join-Path $update "failed") -Raw) "v2.2.0" "failure told"
  Assert-Clean "after a bad version"

  # A file in use: nothing moves.
  Reset-Box
  $run = Start-Updater
  Assert-Equal (Get-Answer) "ready" "before a lock"
  $held = [IO.File]::Open((Join-Path $install "data\behavior.txt"), "Open", "Read", "Read")
  $app.Kill()
  Wait-Until { $run.HasExited } "giving up"
  $held.Dispose(); $held = $null
  Assert-Equal (Get-Version) "v2.1.0" "locked"
  Assert-Equal (Get-Content (Join-Path $update "failed") -Raw) "v2.2.0" "lock told"
  Assert-Clean "after a lock"

  # Another release took the place of the one that was approved.
  Reset-Box
  foreach ($marker in @((Join-Path $payload ".installed-version"), (Join-Path $update ".pending-version"))) {
    Set-Content $marker "v2.9.9" -NoNewline
  }
  $run = Start-Updater
  Assert-Equal (Get-Answer) "refused" "another payload"
  Wait-Until { $run.HasExited } "the refusal of the payload"

  # Power cut between the two renames, then the next sign-in.
  Reset-Box
  $app.Kill(); $app.WaitForExit()
  Rename-Item $install "CodeWalk.old"
  Start-Process $helper -ArgumentList "--recover" -Wait
  Assert-Equal (Get-Version) "v2.1.0" "recovered"
  Assert-Equal (Get-Content (Join-Path $update "failed") -Raw) "v2.2.0" "interruption told"
  # After both, before the new version showed itself: it may never start.
  Remove-Item (Join-Path $update "failed")
  Set-Content (Join-Path $update ".pending-version") "v2.2.0" -NoNewline
  Rename-Item $install "CodeWalk.old"
  Rename-Item $payload "x"; Move-Item (Join-Path $update "x") $install
  Start-Process $helper -ArgumentList "--recover" -Wait
  Assert-Equal (Get-Version) "v2.1.0" "went back to what works"
  Assert-Equal (Get-Content (Join-Path $update "failed") -Raw) "v2.2.0" "unconfirmed version told"
  # And once it did, only the leftovers go.
  New-Bundle $backup "v2.0.0"
  Start-Process $helper -ArgumentList "--recover" -Wait
  Assert-Equal (Get-Version) "v2.1.0" "kept the confirmed version"
  Assert-Clean "after recovering"
  # A leftover is not the version to go back to when an update only waits.
  Reset-Box
  $app.Kill(); $app.WaitForExit()
  New-Bundle $backup "v2.0.0"
  Start-Process $helper -ArgumentList "--recover" -Wait
  Assert-Equal (Get-Version) "v2.1.0" "a waiting update is no interruption"
}
finally {
  if ($held) { $held.Dispose() }
  Stop-Fakes
  Remove-Item -Recurse -Force $box -ErrorAction SilentlyContinue
}
Write-Host "codewalk_updater tests passed."
