function Open-Preview {
    $state.Player = Start-Tool ffplay @(
        '-hide_banner','-loglevel','error','-an','-autoexit','-framedrop',
        '-window_title','Camera Preview','-flags','low_delay',
        # Honor the decoded matrix (YCgCo or BT.709) before FFplay auto-scaling.
        '-vf','colorspace=iprimaries=bt709:itrc=bt709:all=bt709:fast=1',
        '-x',$cfg.PreviewWidth,'-y',$cfg.PreviewHeight,
        '-probesize','32768','-analyzeduration','0',
        '-f','h264','-framerate',$cfg.Fps,'-i','pipe:0'
    )
    $state.Relay.Start($state.Player.Process.StandardInput.BaseStream)
}

function Test-Clip([string]$Path) {
    $json = Invoke-Tool ffprobe @(
        '-v','error','-show_entries','stream=index,codec_type,codec_name,nb_frames,width,height,color_space,color_range,color_transfer,color_primaries,start_time,duration:format=duration',
        '-of','json',$Path
    )
    $probe = $json | ConvertFrom-Json
    $video = @($probe.streams | Where-Object { $_.codec_name -eq 'h264' })
    $audio = @($probe.streams | Where-Object { $_.codec_name -eq 'aac' })
    foreach ($track in $probe.streams) {
        Write-Host "[MP4] $($track | ConvertTo-Json -Compress)"
    }
    if ($audio.Count -eq 0) { Write-Warning 'No AAC track in MP4. Check microphone playback.' }
    if ($video.Count -eq 0) { Write-Warning 'No H.264 track in MP4.'; return }
    $v = $video[0]
    Write-Host "H.264 $($v.width)x$($v.height), $($probe.format.duration)s"
    foreach ($field in 'color_space','color_range','color_transfer','color_primaries') {
        $value = 'unknown'
        if ($v.PSObject.Properties[$field]) { $value = $v.$field }
        Write-Host "[MP4] $field = $value"
        if ($field -eq 'color_space' -and $value -eq 'ycgco') {
            Write-Warning 'YCgCo recording: some players may display incorrect colors.'
        }
    }
    if ($audio.Count -eq 0) { return }
    $a = $audio[0]
    foreach ($field in 'start_time','duration') {
        if ($v.PSObject.Properties[$field] -and $a.PSObject.Properties[$field]) {
            $delta = [double]$a.$field - [double]$v.$field
            Write-Host ('Audio minus video {0}: {1:N1} ms' -f $field,($delta * 1000))
            if ([Math]::Abs($delta) -gt 0.25) { Write-Warning 'Check audio synchronization' }
        }
    }
}

function Start-Clip {
    Test-Space
    $name = 'CAM_{0}_{1}.mp4' -f (Get-Date -Format 'yyyyMMdd_HHmmss_fff'),([guid]::NewGuid().ToString('N').Substring(0,6))
    $state.Path = Join-Path $cfg.OutputDir $name
    $state.Writer = Start-Tool ffmpeg @(
        '-hide_banner','-loglevel','error','-nostats','-n',
        '-f','flv','-probesize','1048576','-analyzeduration','1000000','-i','pipe:0',
        '-map','0:v:0','-map','0:a:0','-c:v','copy','-c:a','copy','-f','mp4',$state.Path
    )
    try {
        $state.Relay.Begin($state.Writer.Process.StandardInput.BaseStream)
        $state.Request = [Diagnostics.Stopwatch]::StartNew()
        $state.Last = -1
        Write-Host "Waiting for keyframe: $name"
    } catch {
        Close-Tool $state.Writer
        $state.Writer = $null
        throw
    }
}

function Stop-Clip {
    if (!$state.Writer) { return }
    $writer = $state.Writer
    try {
        $started = $state.Relay.Seconds -ge 0
        $problem = $state.Relay.End()
        if ($problem) { Write-Warning $problem }
        Write-Host ''
        if (!$writer.Process.WaitForExit(15000)) { throw 'FFmpeg finalize timeout. Inspect the file.' }
        if ($writer.Process.ExitCode -ne 0) {
            if ($writer.Err.Wait(1500)) { Write-Warning "FFmpeg: $($writer.Err.Result)" }
            if (!$started) { Write-Host 'No completed keyframe yet.' }
            return
        }
        if ($state.Relay.PSObject.Properties['ClipStats']) { Write-Host $state.Relay.ClipStats }
        Write-Host "Saved $($state.Path)"
        Test-Clip $state.Path
    } catch { Write-Warning $_.Exception.Message }
    finally {
        Close-Tool $writer
        $state.Writer = $null
    }
}

function Update-Clip {
    if (!$state.Writer) { return }
    $seconds = $state.Relay.Seconds
    if ($state.Writer.Process.HasExited -or $state.Relay.RecordingError) {
        Write-Warning 'Recording interrupted'
        Stop-Clip
    } elseif ($seconds -lt 0) {
        if ($state.Request.Elapsed.TotalSeconds -gt 15) {
            Write-Warning 'Keyframe timeout'
            Stop-Clip
        }
    } elseif ($cfg.Duration -gt 0 -and $seconds -ge $cfg.Duration) {
        Stop-Clip
    } elseif ([Math]::Floor($seconds) -ne $state.Last) {
        $state.Last = [Math]::Floor($seconds)
        Write-Host ([string][char]13 + "REC $($state.Last)s   ") -NoNewline -ForegroundColor Red
    }
}
