# Windows CRT quoting, including backslashes before quotes or the closing quote.
function ConvertTo-NativeArgument([string]$Value) {
    $escaped = $Value -replace '(\\*)"', '$1$1\"'
    '"' + ($escaped -replace '(\\+)$', '$1$1') + '"'
}

function Start-Tool([string]$Name, [string[]]$Arguments) {
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $root "$Name.exe"
    $info.WorkingDirectory = $root
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $info.StandardErrorEncoding = [Text.Encoding]::UTF8
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.Arguments = ($Arguments | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' '
    $p = [Diagnostics.Process]::Start($info)
    # Drain both pipes immediately, including while waiting for server startup.
    [pscustomobject]@{
        Process = $p
        Out = $p.StandardOutput.ReadToEndAsync()
        Err = $p.StandardError.ReadToEndAsync()
        Name = $Name
    }
}

function Close-Tool($Tool, [int]$Grace = 500) {
    if (!$Tool) { return }
    $p = $Tool.Process
    try {
        if (!$p.WaitForExit($Grace)) {
            $p.Kill()
            [void]$p.WaitForExit(2000)
        }
    } catch { Write-Warning $_.Exception.Message }
    finally { $p.Dispose() }
}

function Invoke-Tool([string]$Name, [string[]]$Arguments, [int]$Timeout = 15000) {
    $tool = Start-Tool $Name $Arguments
    try {
        $tool.Process.StandardInput.Close()
        if (!$tool.Process.WaitForExit($Timeout)) { throw "$Name timed out" }
        if (!$tool.Err.Wait(2000) -or !$tool.Out.Wait(2000)) { throw "$Name pipe timeout" }
        if ($tool.Process.ExitCode -ne 0) {
            throw "$Name failed. $($tool.Err.Result) $($tool.Out.Result)"
        }
        $tool.Out.Result.Trim()
    } finally { Close-Tool $tool }
}
