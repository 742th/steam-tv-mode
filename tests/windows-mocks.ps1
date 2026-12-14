
function Get-MonitorRows {
    param($ToolPath)
    $fixture.Reads++
    if ($fixture.SinglePc) {
        [pscustomobject]@{ 'Monitor ID' = 'pc1'; 'Monitor Name' = 'PC'; Disconnected = 'No' }
    }
    $id = if ($fixture.CancelOnWait) { 'other' } else { $fixture.Id }
    [pscustomobject]@{ 'Monitor ID' = $id; 'Monitor Name' = 'Samsung'; Disconnected = 'No' }
}
function Get-PlaybackDevices {
    $fixture.AudioReads++
    $devices = @($fixture.AudioDevices)
    if ($fixture.AudioAppearsAfter -gt 0 -and $fixture.AudioReads -le $fixture.AudioAppearsAfter) {
        $devices = @($devices | Where-Object { $_.Name -ne $fixture.DelayedAudioName })
    }
    foreach ($row in $devices) {
        foreach ($role in 'Default', 'Default Multimedia', 'Default Communications') {
            $value = if ($row.'Item ID' -eq $fixture.Audio) { 'Render' } else { '' }
            $row | Add-Member -NotePropertyName $role -NotePropertyValue $value -Force
        }
    }
    return $devices
}
function Get-ActiveMonitorRecords {
    param($ToolPath)
    if ($null -ne $fixture.PendingTvAt -and $fixture.Seconds -ge $fixture.PendingTvAt) {
        $fixture.Active += $fixture.Id
        $fixture.PendingTvAt = $null
    }
    if ($fixture.WakePcAt -and $fixture.Seconds -ge $fixture.WakePcAt) {
        $fixture.Active += 'pc2'
        $fixture.WakePcAt = $null
    }
    foreach ($id in $fixture.Active) {
        $record = [pscustomobject]@{ Width = 1920; Height = 1080; Frequency = 60; Orientation = 0; MonitorId = $id; MonitorName = $id; IsPrimary = $id -eq $fixture.Active[0]; X = if ($id -eq 'pc2') { 1920 } else { 0 }; Y = 0; Right = if ($id -eq 'pc2') { 3840 } else { 1920 } }
        if ($fixture.WrongField -and $id -eq 'pc2') { $record.($fixture.WrongField)++ }
        $record
    }
}
function Invoke-MultiMonitorTool {
    param($ToolPath, $Arguments)
    $fixture.Calls.Add($Arguments[0])
    switch ($Arguments[0]) {
        '/SaveConfig' { [IO.File]::WriteAllLines($Arguments[1], [string[]]$fixture.Active) }
        '/LoadConfig' { $fixture.Active = @([IO.File]::ReadAllLines($Arguments[1])) }
        '/enable' {
            $fixture.EnableRequestedAt = $fixture.Seconds
            if ($fixture.DriverDelay) {
                $fixture.PendingTvAt = $fixture.Seconds + $fixture.DriverDelay
            } elseif (-not $fixture.EnableNeedsPosition) {
                $fixture.Active = @($fixture.Active | Where-Object { $_ -ne $Arguments[1] }) + $Arguments[1]
            }
        }
        '/EnableAtPosition' {
            $fixture.PositionRequestedAt = $fixture.Seconds
            if ($fixture.PositionReadyAfter -gt ($fixture.Seconds - $fixture.EnableRequestedAt)) { throw 'HDMI not ready' }
            if ($null -ne $fixture.PendingTvAt) { throw 'Activation already pending' }
            if ($Arguments[2] -ne '3840' -or $Arguments[3] -ne '0') { throw 'TV overlaps the PC displays' }
            $fixture.Active += $Arguments[1]
        }
        '/disable' {
            if ($fixture.Active[0] -in $Arguments[1..($Arguments.Count - 1)]) { throw 'Attempt to disable the primary display' }
            if (-not $fixture.WrongTopology) { $fixture.Active = @($fixture.Active | Where-Object { $_ -notin $Arguments[1..($Arguments.Count - 1)] }) } }
        '/SetPrimary' { $fixture.Active = @($Arguments[1]) + @($fixture.Active | Where-Object { $_ -ne $Arguments[1] }) }
        default { throw "Unexpected display command: $Arguments" }
    }
}
function Get-Date {
    param([string]$Format)
    $now = [datetime]::Now.AddSeconds($fixture.Seconds)
    if ($Format) { $now.ToString($Format) } else { $now }
}
function Start-Sleep {
    param([int]$Seconds, [int]$Milliseconds)
    $fixture.Seconds += $Seconds + $Milliseconds / 1000
    if ($fixture.CancelAudio -and $fixture.Active[0] -eq $fixture.Id) {
        $fixture.CancelAudio = $false
        & (Join-Path $fixture.Temp 'pc-mode.ps1') -ExpectedListener $fixture.LiveListener
    }
    if ($fixture.CancelOnWait -and $fixture.Reads -eq 1) {
        $token = [IO.File]::ReadAllText((Join-Path $fixture.Temp 'steam-tv-mode/listener'))
        & (Join-Path $fixture.Temp 'pc-mode.ps1') -ExpectedListener $token
    }
}
function Start-Process {
    param($FilePath, $ArgumentList, $WindowStyle)
    $fixture.Calls.Add($FilePath)
}
function Get-Process { param($Name); return $null }
function Invoke-ModeNative {
    param($Executable, [string[]]$Arguments)
    switch -Regex ($Executable) {
        'DisplaySwitch' { $fixture.Calls.Add($Arguments[0]); $fixture.Active = @($fixture.Id) }
        'powercfg' {
            switch ($Arguments[0]) {
                '/getactivescheme' { "Power Scheme GUID: $($fixture.Scheme) (fixture)" }
                '/setactive' {
                    if ($fixture.FailHigh -and $Arguments[1] -eq 'SCHEME_MIN') { throw 'power plan unavailable' }
                    $fixture.Scheme = if ($Arguments[1] -eq 'SCHEME_MIN') { $fixture.High } else { $Arguments[1] }
                }
                default { throw "Unexpected power command: $Arguments" }
            }
        }
        'SoundVolumeView' {
            switch ($Arguments[0]) {
                '/SetDefault' {
                    if ($fixture.PendingAudioAttempts -gt 0) {
                        $fixture.PendingAudioAttempts--
                        return
                    }
                    $fixture.Audio = $Arguments[1]
                }
                default { throw "Unexpected audio command: $Arguments" }
            }
        }
        default { throw "Unexpected native tool: $Executable" }
    }
}

function Test-ReadyListener {
    $fixture.LiveListener -and (Test-Listener $fixture.LiveListener)
}

function Start-ModeListener([string]$Token) {
    if ($fixture.HotkeyBusy) { throw 'hotkey unavailable' }
    $fixture.LiveListener = $Token
}
