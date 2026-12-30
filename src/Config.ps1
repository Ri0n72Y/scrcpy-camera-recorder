function Read-Settings($Overrides) {
    $keys = @{
        CameraId='CAMERA_ID'; Size='CAMERA_SIZE'; Fps='CAMERA_FPS'
        Rotation='ROTATION'; VideoBitrate='VIDEO_BITRATE'; AudioBitrate='AUDIO_BITRATE'
        AudioSource='AUDIO_SOURCE'; Duration='DURATION'; OutputDir='OUTPUT_DIR'
        PreviewWidth='PREVIEW_WIDTH'; PreviewHeight='PREVIEW_HEIGHT'
        VideoColor='VIDEO_COLOR'; Serial='DEVICE_SERIAL'; DiskWarningGB='DISK_WARNING_GB'
    }
    $file = Join-Path $root 'camera.env'
    if (!(Test-Path -LiteralPath $file)) { throw 'Copy camera.env.example to camera.env and fill in the settings.' }
    $values = @{}
    foreach ($line in Get-Content -LiteralPath $file -Encoding UTF8) {
        if ($line -match '^\s*(#|$)') { continue }
        if ($line -notmatch '^\s*(\w+)\s*=(.*)$') { throw 'Malformed camera.env line' }
        $k = $Matches[1]
        if ($k -notin $keys.Values -or $values.ContainsKey($k)) { throw "Unknown or duplicate setting $k" }
        $values[$k] = $Matches[2].Trim().Trim('"').Trim("'")
    }
    $cfg = @{}
    foreach ($name in $keys.Keys) {
        $v = $values[$keys[$name]]
        if ($Overrides.ContainsKey($name)) { $v = $Overrides[$name] }
        if ($name -eq 'VideoColor') {
            if (!$v) { $v = 'auto' }
            if ($v -notin 'auto','bt709') { throw 'VIDEO_COLOR must be auto or bt709' }
        }
        if ($name -ne 'Serial' -and [string]::IsNullOrWhiteSpace([string]$v)) {
            throw "Missing setting $($keys[$name])"
        }
        $cfg[$name] = $v
    }
    foreach ($name in 'Fps','Rotation','VideoBitrate','AudioBitrate','Duration','PreviewWidth','PreviewHeight','DiskWarningGB') {
        if ([string]$cfg[$name] -notmatch '^\d+$') { throw "Invalid $name" }
        $cfg[$name] = [int]$cfg[$name]
        if ($cfg[$name] -eq 0 -and $name -notin 'Duration','Rotation','DiskWarningGB') { throw "Invalid $name" }
    }
    if ($cfg.Rotation -notin 0,90,180,270 -or $cfg.Fps -gt 240 -or
        $cfg.CameraId -cnotmatch '^[a-zA-Z0-9_.-]+$' -or
        $cfg.Size -cnotmatch '^[1-9]\d*x[1-9]\d*$' -or
        $cfg.AudioSource -cnotmatch '^[a-z0-9-]+$') { throw 'Invalid camera settings' }
    if (![IO.Path]::IsPathRooted($cfg.OutputDir)) {
        $cfg.OutputDir = Join-Path $root $cfg.OutputDir
    }
    $cfg.OutputDir = [IO.Path]::GetFullPath($cfg.OutputDir)
    $cfg
}

function Test-Space {
    try {
        $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($cfg.OutputDir))
        $free = $drive.AvailableFreeSpace / 1GB
        if ($free -lt $cfg.DiskWarningGB) {
            Write-Warning ('Free space: {0:N2} GiB' -f $free)
        }
    } catch { Write-Warning $_.Exception.Message }
}
