function Invoke-Device([string[]]$Command, [int]$Timeout = 15000) {
    Invoke-Tool adb (@('-s', $cfg.Serial) + $Command) $Timeout
}

function Open-Device {
    $null = Invoke-Tool adb @('start-server')
    # adb -d selects a single USB transport and excludes emulators and TCP.
    if (!$cfg.Serial) { $cfg.Serial = Invoke-Tool adb @('-d','get-serialno') }
    if ((Invoke-Device @('get-state')) -ne 'device') {
        throw 'Check USB debugging and accept the authorization prompt.'
    }
    $id = '{0:x8}' -f (Get-Random -Minimum 1 -Maximum 2147483647)
    $state.Id = $id
    $state.Remote = "/data/local/tmp/camera-$id"
    $jar = "$($state.Remote).jar"
    $null = Invoke-Device @('push',(Join-Path $root 'scrcpy-server'),$jar) 30000
    $port = Invoke-Device @('forward','tcp:0',"localabstract:scrcpy_$id")
    if ($port -notmatch '^\d+$') { throw 'ADB did not allocate a TCP port' }
    $state.Port = [int]$port

    $codec = 'i-frame-interval=1'
    if ($cfg.VideoColor -eq 'bt709') {
        # Android MediaFormat: BT.709, limited range, SDR transfer.
        $codec += ',color-standard=1,color-range=2,color-transfer=3'
        Write-Host '[Camera] Requesting BT.709 SDR from Android encoder'
    }
    $options = @(
        "scid=$id", 'tunnel_forward=true', 'control=false', 'cleanup=false',
        'send_device_meta=false', 'send_stream_meta=true', 'send_dummy_byte=true',
        'send_frame_meta=true', 'video=true', 'video_source=camera', 'video_codec=h264',
        "camera_id=$($cfg.CameraId)", "camera_size=$($cfg.Size)", "camera_fps=$($cfg.Fps)",
        "capture_orientation=$($cfg.Rotation)", "video_bit_rate=$($cfg.VideoBitrate)",
        "video_codec_options=$codec", 'audio=true', 'audio_codec=aac',
        "audio_source=$($cfg.AudioSource)", "audio_bit_rate=$($cfg.AudioBitrate)"
    )
    $command = 'echo $$ > ' + $state.Remote + '.pid; export CLASSPATH=' + $jar +
        '; exec app_process / com.genymobile.scrcpy.Server 5.2 ' + ($options -join ' ')
    $state.Server = Start-Tool adb @('-s',$cfg.Serial,'shell',$command)
    $state.Relay = [CameraRecorder.Relay]::new()
    $state.Relay.Connect($state.Port)
}

function Close-Device {
    if ($state.Remote) {
        # Verify both PID and unique session ID before signaling a process.
        $cmd = 'p=$(cat {0}.pid 2>/dev/null); if [ -n "$p" ] && grep -aq "scid={1}" /proc/$p/cmdline 2>/dev/null; then kill "$p"; fi; rm -f {0}.jar {0}.pid' -f $state.Remote,$state.Id
        try { $null = Invoke-Device @('shell',$cmd) 3000 }
        catch { Write-Warning 'Device unavailable during server cleanup' }
    }
    if ($state.Port) {
        try { $null = Invoke-Device @('forward','--remove',"tcp:$($state.Port)") 3000 }
        catch { Write-Warning 'Could not remove forwarding' }
    }
    if ($state.Server) {
        Close-Tool $state.Server
    }
}
