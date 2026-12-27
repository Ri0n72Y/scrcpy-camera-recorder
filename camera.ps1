#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$CameraId, [string]$Size, [int]$Fps, [int]$Rotation,
    [int]$VideoBitrate, [int]$AudioBitrate, [string]$AudioSource,
    [int]$Duration, [string]$OutputDir, [string]$Serial,
    [int]$PreviewWidth, [int]$PreviewHeight, [int]$DiskWarningGB,
    [switch]$Check
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$cli = @{} + $PSBoundParameters
$parts = @('Process','Config','Device','Media')
$modules = @($parts | ForEach-Object { Join-Path $root "src/$_.ps1" })
foreach ($file in (@($PSCommandPath) + $modules)) {
    $tokens = $null
    $issues = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$issues)
    if ($issues.Count) { throw "$file $($issues -join [Environment]::NewLine)" }
}
foreach ($file in $modules) { . $file }
if ($Check) { Write-Host 'PASS PowerShell AST' }

# C# 5 syntax for Windows PowerShell's CodeDOM compiler.
$source = (@('Pipe','Flv','Relay') | ForEach-Object {
    Get-Content -LiteralPath (Join-Path $root "src/$_.cs") -Raw -Encoding UTF8
}) -join [Environment]::NewLine
if (!('CameraRecorder.Relay' -as [type])) {
    Add-Type -TypeDefinition $source -Language CSharp
} elseif ($Check) {
    throw 'Use a fresh PowerShell process to check C# sources.'
}
if ($Check) { Write-Host 'PASS C# compilation' }
$cfg = Read-Settings $cli
foreach ($item in 'adb.exe','AdbWinApi.dll','AdbWinUsbApi.dll','scrcpy-server','ffmpeg.exe','ffplay.exe','ffprobe.exe') {
    if (!(Test-Path -LiteralPath (Join-Path $root $item) -PathType Leaf)) { throw "Missing $item" }
}
if ($Check) {
    Write-Host 'PASS configuration and runtime file presence'
    return
}
if ([Console]::IsInputRedirected) { throw 'Use an interactive terminal' }
$state = @{
    Server=$null; Player=$null; Writer=$null; Remote=$null
    Relay=$null; Port=$null; Failed=$false
}
try {
    [void][IO.Directory]::CreateDirectory($cfg.OutputDir)
    Test-Space
    Open-Device
    Open-Preview
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $disk = [Diagnostics.Stopwatch]::StartNew()
    $ready = $false
    $lastKey = -1000
    Write-Host 'Starting camera... Q to quit.'
    while ($true) {
        if ($state.Player.Process.HasExited) {
            if ($state.Player.Process.ExitCode -ne 0) { throw "FFplay: $($state.Player.Err.Result)" }
            break
        }
        if ($state.Server.Process.HasExited) { throw 'Device server exited' }
        $failure = $state.Relay.Failure
        if ($failure) { throw $failure }
        if (!$ready) {
            if ($state.Relay.Ready) {
                $ready = $true
                Write-Host "$($state.Relay.Width)x$($state.Relay.Height) - G: record/stop  Q: quit"
            } elseif ($timer.Elapsed.TotalSeconds -gt 20) {
                throw 'Camera or microphone startup timed out'
            }
        }
        if ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true).Key
            if ($key -eq 'Q') { break }
            if ($ready -and $key -eq 'G' -and ($timer.ElapsedMilliseconds - $lastKey) -gt 400) {
                if ($state.Writer) { Stop-Clip }
                else {
                    try { Start-Clip } catch { Write-Warning $_.Exception.Message }
                }
                $lastKey = $timer.ElapsedMilliseconds
            }
        }
        Update-Clip
        if ($disk.Elapsed.TotalSeconds -gt 15) { Test-Space; $disk.Restart() }
        Start-Sleep -Milliseconds 30
    }
} catch {
    $state.Failed = $true
    throw
} finally {
    try { Stop-Clip }
    finally {
        try { if ($state.Relay) { $state.Relay.Dispose() } }
        finally {
            Close-Tool $state.Player
            Close-Device
        }
    }
}
