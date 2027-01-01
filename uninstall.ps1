# CodeWalk uninstaller (Windows)
# Usage: irm https://raw.githubusercontent.com/<owner>/<repo>/main/uninstall.ps1 | iex

$InstallDir = Join-Path $env:LOCALAPPDATA "CodeWalk"
# Programs that came with CodeWalk run from here, so that they never hold the
# folder above.
$ToolsDir = Join-Path $env:LOCALAPPDATA "CodeWalk.tools"
$RunOnceKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce"
$StartMenuShortcutPath = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\CodeWalk.lnk"

function Info([string]$Message) {
  Write-Host ":: $Message" -ForegroundColor Cyan
}

function Warn([string]$Message) {
  Write-Host ":: $Message" -ForegroundColor Yellow
}

function Test-CodeWalkRunning {
  $prefix = "$InstallDir\"
  return @(Get-Process -Name "codewalk" -ErrorAction SilentlyContinue | Where-Object {
      $path = $null
      try { $path = $_.Path } catch { $path = $null }
      (-not $path) -or $path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
    }).Count -gt 0
}

function Register-RebootDelete([string]$Path) {
  try {
    if (-not ([System.Management.Automation.PSTypeName]'FileOps').Type) {
      $code = '
        using System;
        using System.Runtime.InteropServices;
        public class FileOps {
          [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
          public static extern bool MoveFileEx(string lpExistingFileName, string lpNewFileName, int dwFlags);
        }
      '
      Add-Type -TypeDefinition $code -ErrorAction Stop
    }
    $MOVEFILE_DELAY_UNTIL_REBOOT = 0x00000004
    $result = [FileOps]::MoveFileEx($Path, $null, $MOVEFILE_DELAY_UNTIL_REBOOT)
    if ($result) {
      Info "Scheduled locked directory for deletion on next reboot: $Path"
    } else {
      Warn "MoveFileEx failed for $Path (error $([System.Runtime.InteropServices.Marshal]::GetLastWin32Error()))"
    }
  } catch {
    Warn "Could not schedule reboot deletion for $Path. Delete it manually after restart."
  }
}

# Moved aside first, which happens whole or not at all: a file in use never
# leaves half an installation.
function Remove-InstallDir {
  $oldDir = "$InstallDir.old"
  if (Test-Path $oldDir) { Remove-Item -Recurse -Force -Path $oldDir -ErrorAction Stop }
  try {
    [IO.Directory]::Move($InstallDir, $oldDir)
  }
  catch {
    throw "A program is using $InstallDir. Close CodeWalk and any terminal open there, then try again; nothing was removed."
  }
  try {
    Remove-Item -Recurse -Force -Path $oldDir -ErrorAction Stop
  }
  catch {
    Register-RebootDelete -Path $oldDir
  }
  Info "Removed install directory: $InstallDir"
}

# An agent that CodeWalk started may outlive it, and holds only its own shell.
function Remove-ToolsDir {
  try {
    Remove-Item -Recurse -Force -Path $ToolsDir -ErrorAction Stop
    Info "Removed tools directory: $ToolsDir"
    return
  }
  catch {
    Warn "A program that CodeWalk started is still using $ToolsDir."
  }
  # Windows deletes a folder at the restart only once it is empty.
  $left = @(Get-ChildItem -Recurse -Force -Path $ToolsDir -ErrorAction SilentlyContinue |
      Sort-Object { $_.FullName.Length } -Descending | ForEach-Object { $_.FullName })
  foreach ($path in $left + $ToolsDir) { Register-RebootDelete -Path $path }
  # Only an administrator can leave that for the restart.
  Warn "If $ToolsDir is still there after a restart, or once the agent ended, run this command again to remove it."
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
    $key.SetValue("Path", $Value, $key.GetValueKind("Path"))
  }
  finally { $key.Close() }
  # Writes nothing, but tells the open programs that the environment changed.
  [Environment]::SetEnvironmentVariable("CODEWALK_PATH_REFRESH", $null, "User")
}

function Remove-FromUserPath([string]$PathEntry) {
  $current = Get-UserPath
  $target = $PathEntry.Trim().TrimEnd("\")
  $parts = @($current.Split(";") | Where-Object { $_.Trim() })
  $kept = @($parts | Where-Object { $_.Trim().TrimEnd("\") -ne $target })
  if ($kept.Count -ne $parts.Count) { Set-UserPath -Value ($kept -join ";") }
}

function Invoke-CodeWalkUninstallMain {
  Set-StrictMode -Version Latest
  $ErrorActionPreference = "Stop"

  # The same lock as the installer and the updater.
  $lockFile = "$InstallDir.update.lock"
  try {
    $lock = [IO.File]::Open($lockFile, "OpenOrCreate", "ReadWrite", "None")
  }
  catch {
    throw "A CodeWalk installation or update is running. Try again when it ends; nothing was removed."
  }
  try {
    if (Test-CodeWalkRunning) {
      throw "CodeWalk is open. Close every CodeWalk window and run this command again; nothing was removed."
    }

    $removedAny = $false
    if (Test-Path $InstallDir) {
      Remove-InstallDir
      $removedAny = $true
    }
    if (Test-Path $ToolsDir) {
      Remove-ToolsDir
      $removedAny = $true
    }
    # What an update may have left beside it, and at the next sign-in.
    Remove-ItemProperty -Path $RunOnceKey -Name "CodeWalkUpdate" -ErrorAction SilentlyContinue
    foreach ($leftover in @("$InstallDir.old", "$InstallDir.update")) {
      if (Test-Path $leftover) {
        Remove-Item -Recurse -Force -Path $leftover -ErrorAction SilentlyContinue
      }
    }

    if (Test-Path $StartMenuShortcutPath) {
      Remove-Item -Force -Path $StartMenuShortcutPath
      Info "Removed Start Menu shortcut: $StartMenuShortcutPath"
      $removedAny = $true
    }

    Remove-FromUserPath -PathEntry $InstallDir
    Info "Removed CodeWalk install path from user PATH (if present)."

    if (-not $removedAny) {
      Warn "No CodeWalk installation artifacts found."
    }

    Write-Host ""
    Write-Host "CodeWalk uninstall finished." -ForegroundColor Green
  }
  finally {
    $lock.Dispose()
    Remove-Item -Force -Path $lockFile -ErrorAction SilentlyContinue
  }
}

if ($env:CODEWALK_INSTALLER_SOURCE_ONLY -ne "1") {
  Invoke-CodeWalkUninstallMain
}
