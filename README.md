# scrcpy Camera Recorder

Windows console camera preview and MP4 recorder for scrcpy-server 5.2.
Targets Windows PowerShell 5.1 (.NET Framework 4.8) and PowerShell 7.
Windows hardware validation is pending.

## Setup

1. Place camera.ps1, src/ and camera.env.example in the scrcpy directory.
   Keep adb.exe, both ADB DLLs, scrcpy-server, ffplay.exe, ffmpeg.exe and ffprobe.exe alongside the script.
2. Copy camera.env.example to camera.env. Fill in every value except the optional device serial.
   Use UTF-8. Keep the file private and outside version control.
3. Enable USB debugging and authorize this computer. Use a single USB phone or set DEVICE_SERIAL.
4. Run the check in a fresh console process. It parses the scripts, compiles C# in memory and checks settings and files without opening the camera.

~~~powershell
powershell.exe -NoProfile -File .\camera.ps1 -Check
pwsh.exe -NoProfile -File .\camera.ps1 -Check
~~~

Run either installed shell without -Check to start preview. Keep focus in the terminal.
Press G to start or stop, Q to finalize and quit. Closing FFplay ends the session.
The microphone is active throughout preview. Only recording writes media to disk.

## Settings

- CAMERA_ID and CAMERA_SIZE select the camera and native capture size. CAMERA_FPS is the capture rate.
- ROTATION is clockwise in degrees (0, 90, 180 or 270). Set PREVIEW_WIDTH and PREVIEW_HEIGHT in pixels.
- VIDEO_BITRATE and AUDIO_BITRATE are integer bits/s. AUDIO_SOURCE uses scrcpy server names.
- DURATION is seconds per clip from the first keyframe, zero for unlimited.
- OUTPUT_DIR is absolute or relative to the script. DISK_WARNING_GB is an integer GiB warning threshold. Files are never pruned.
- Command-line parameters override local settings. See Get-Help .\camera.ps1 -Syntax.

The relay expects Annex-B H.264 without B-frames and raw AAC with codec configuration.
Device PTS are carried through in-memory FLV. FFmpeg copies both tracks.
FFprobe checks track metadata, not perceptual lip sync. Use Q before unplugging.
Forced termination can leave an incomplete MP4. A disconnected phone may retain temporary server files.

## Editing

| File | Responsibility |
| --- | --- |
| camera.ps1 | Startup, keys, monitoring, shutdown |
| src/Config.ps1 | Local settings, overrides and disk warnings |
| src/Process.ps1 | Windows argument quoting and process I/O |
| src/Device.ps1 | ADB, server options and cleanup |
| src/Media.ps1 | Preview, recording and FFprobe |
| src/Relay.cs | scrcpy protocol and clip timing |
| src/Flv.cs | H.264 and AAC muxing |
| src/Pipe.cs | Bounded asynchronous output |

Start a fresh PowerShell process after changing C# files. No separate build step is needed.
