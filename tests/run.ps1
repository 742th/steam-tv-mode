$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$temp = Join-Path ([IO.Path]::GetTempPath()) ("steam mode tests " + [guid]::NewGuid())
$oldAppData = $env:LOCALAPPDATA
$oldWinDir = $env:WINDIR
function Assert-True ($condition, $message) {
    if (-not $condition) { throw $message }
}
try {
    . (Join-Path $root 'display-mode.ps1')
    Initialize-DisplayReader
    if ([Environment]::OSVersion.Platform -eq 'Win32NT') {
        . (Join-Path $root 'display-mode.ps1')
        $timedOut = $false
        try {
            Invoke-ModeNative powershell.exe @('-NoProfile', '-Command', 'Start-Sleep -Seconds 30') -TimeoutMilliseconds 300
        } catch [TimeoutException] { $timedOut = $true }
        Assert-True $timedOut 'Hung native process did not time out'
        $screens = @(Get-CurrentScreens)
        Assert-True ($screens.Count -gt 0) 'The Windows PowerShell screen query returned no displays'
        Assert-True (@($screens | Where-Object Primary).Count -eq 1) 'The Windows PowerShell screen query did not identify a primary display'
        foreach ($screen in $screens) {
            Assert-True ($screen.DeviceName -and $screen.Width -gt 0 -and $screen.Height -gt 0 -and $screen.Frequency -ge 0) 'The Windows PowerShell screen query lost the name or bounds'
        }
    }
    & {
        . (Join-Path $root 'display-mode.ps1')
        function Get-CurrentScreens {
            foreach ($name in 'DISPLAY1', 'DISPLAY2') {
                [pscustomobject]@{DeviceName=$name; Primary=$name -eq 'DISPLAY1'; Width=1920; Height=1080; X=-1920; Frequency=144; Orientation=1}
            }
        }
        function Get-MonitorRows {
            param($ToolPath)
            foreach ($name in 'DISPLAY1', 'DISPLAY2') {
                [pscustomobject]@{Name = $name; 'Monitor ID' = "id-$name"}
            }
        }
        $records = @(Get-ActiveMonitorRecords -ToolPath 'fixture')
        Assert-True ($records[1].Frequency -eq 144 -and $records[1].Orientation -eq 1 -and $records[1].Right -eq 0) 'Display mode was lost'
        Assert-True (($records.MonitorId -join ',') -eq 'id-DISPLAY1,id-DISPLAY2') 'Two displays must match two distinct monitor IDs'
    }
    New-Item -ItemType Directory $temp | Out-Null
    $env:LOCALAPPDATA = $temp
    $env:WINDIR = $temp
    foreach ($file in Get-ChildItem $root -Filter '*.ps1') {
        $bytes = [IO.File]::ReadAllBytes($file.FullName)
        Assert-True ([BitConverter]::ToString($bytes, 0, 3) -eq 'EF-BB-BF') "$($file.Name) needs UTF-8 BOM for Windows PowerShell"
        $errorsFound = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$errorsFound)
        Assert-True (-not $errorsFound) "$($file.Name): $errorsFound"
        Copy-Item -LiteralPath $file.FullName -Destination $temp
    }
    # Override only OS interactions in a disposable copy. Leave synchronization and state on disk real.
    $common = Join-Path $temp 'mode-common.ps1'
    Add-Content -LiteralPath $common -Value (Get-Content (Join-Path $PSScriptRoot 'windows-mocks.ps1') -Raw) -Encoding UTF8
    $global:fixture = @{
        Id = 'DISPLAY\TV\01'; Reads = 0; CancelOnWait = $false
        Scheme = 'e22d939c-32dc-4383-8985-cf936ff97268'
        High = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; Calls = [Collections.Generic.List[string]]::new()
        Temp = $temp; Seconds = 0; Active = @('pc1', 'pc2')
        AudioReads = 0; AudioAppearsAfter = 0; DelayedAudioName = 'HDMI Audio'
        AudioDevices = @(
            [pscustomobject]@{ Name = 'HDMI Audio'; 'Device State' = 'Active'; 'Device Name' = 'Samsung TV'; 'Item ID' = 'id-samsung' }
            [pscustomobject]@{ Name = 'Configured TV'; 'Device State' = 'Active'; 'Device Name' = 'Display Audio'; 'Item ID' = 'id-tv-configured' }
            [pscustomobject]@{ Name = 'Logitech G735'; 'Device State' = 'Active'; 'Device Name' = 'Logitech'; 'Item ID' = 'id-pc-configured' }
            [pscustomobject]@{ Name = 'Realtek'; 'Device State' = 'Active'; 'Device Name' = 'Realtek'; 'Item ID' = 'id-Realtek' }
        )
    }
    New-Item -ItemType File (Join-Path $temp 'SoundVolumeView.exe') | Out-Null
    Set-Content (Join-Path $temp 'tv-display.id') $fixture.Id
    $tv = Join-Path $temp 'tv-mode.ps1'
    $pc = Join-Path $temp 'pc-mode.ps1'
    $original = $fixture.Scheme

    $fixture.HotkeyBusy = $true
    & $tv
    Assert-True ($LASTEXITCODE -eq 1 -and $fixture.Reads -eq 0) 'TV detection started without a registered return hotkey'
    $fixture.HotkeyBusy = $false
    $fixture.CancelOnWait = $true
    & $tv
    Assert-True ($fixture.Reads -ge 1) 'TV did not query for a monitor'
    Assert-True ($fixture.Audio -eq 'id-Realtek') 'PC request was not applied while TV was waiting'
    Assert-True (-not $fixture.Calls.Contains('/enable')) 'Unrelated monitor or canceled request activated TV'
    Assert-True (-not $fixture.Calls.Contains('steam://open/bigpicture')) 'Canceled TV request opened Steam'
    Assert-True ($fixture.Scheme -eq $original) 'Standalone PC request changed the power scheme'
    $fixture.CancelOnWait = $false
    $fixture.Calls.Clear()
    & $tv
    Assert-True ($fixture.Scheme -eq $fixture.High -and $fixture.Calls.Contains('/enable')) 'TV did not activate display and power'
    Assert-True (-not $fixture.Calls.Contains('/EnableAtPosition')) 'Responsive TV received a redundant activation request'
    Assert-True ($fixture.Calls.Contains('steam://open/bigpicture')) 'TV did not open Big Picture'
    $listenerFile = Join-Path $temp 'steam-tv-mode/listener'
    $firstListener = [IO.File]::ReadAllText($listenerFile)
    $fixture.Calls.Clear()
    $fixture.HotkeyBusy = $true
    & $tv
    Assert-True ($fixture.Calls.Contains('steam://open/bigpicture') -and -not $fixture.Calls.Contains('/enable')) 'Repeated TV relaunch disturbed the active display or listener'
    Assert-True ([IO.File]::ReadAllText($listenerFile) -eq $firstListener) 'Working listener was replaced'
    $fixture.HotkeyBusy = $false
    $fixture.Calls.Clear()
    & $pc -ExpectedListener 'obsolete-token'
    Assert-True ($fixture.Calls.Count -eq 0 -and $fixture.Scheme -eq $fixture.High) 'An obsolete listener canceled a newer TV session'
    & $pc -ExpectedListener $firstListener
    Assert-True ($fixture.Scheme -eq $original) 'Repeated TV activation overwrote the previous power scheme'
    Assert-True (($fixture.Active -join ',') -eq 'pc1,pc2' -and $fixture.Calls.Contains('/LoadConfig')) 'PC did not restore both displays'
    $config = Join-Path $temp 'mode-settings.json'
    @{ MonitorId = $fixture.Id; PcMonitorIds = @('pc1','pc2'); TvAudioName = 'Samsung'; PcAudioId = 'id-Realtek' } |
        ConvertTo-Json | Set-Content $config -Encoding UTF8
    $fixture.Active = @('pc1')
    $fixture.Calls.Clear()
    & $tv
    Assert-True (-not $fixture.Calls.Contains('/SaveConfig') -and -not $fixture.Calls.Contains('/enable')) 'Incomplete PC desktop was saved'
    $fixture.WakePcAt = $fixture.Seconds + 1
    & $tv
    $snapshot = Join-Path $temp 'steam-tv-mode/pc-displays/pc-displays.json'
    Assert-True (((Get-Content $snapshot -Raw | ConvertFrom-Json).ActiveMonitorIds -join ',') -eq 'pc1,pc2') 'Late monitor missing'
    foreach ($field in 'Width','Height','Frequency','Orientation') {
        $fixture.WrongField = $field
        & $pc
        Assert-True ($LASTEXITCODE -eq 1 -and (Test-Path $snapshot)) "Ignored wrong $field"
    }
    $fixture.WrongField = $null
    & $pc
    Assert-True (-not (Test-Path $snapshot)) 'Corrected display modes did not retire snapshot'
    & $tv
    $legacy = Get-Content $snapshot -Raw | ConvertFrom-Json
    $legacy.Layout = @($legacy.Layout | Select-Object MonitorId, X, Y, IsPrimary)
    $legacy | ConvertTo-Json -Depth 4 | Set-Content $snapshot -Encoding UTF8
    & $pc
    Assert-True (-not (Test-Path $snapshot) -and ($fixture.Active -join ',') -eq 'pc1,pc2') 'Old snapshot cannot be restored'
    $fixture.Calls.Clear()
    $fixture.CancelAudio = $true
    $fixture.AudioAppearsAfter = $fixture.AudioReads + 3
    & $tv
    Assert-True (-not $fixture.CancelAudio -and ($fixture.Active -join ',') -eq 'pc1,pc2') 'PC request missed during HDMI audio wait'
    Assert-True ($fixture.Audio -eq 'id-Realtek' -and -not $fixture.Calls.Contains('steam://open/bigpicture')) 'Canceled TV request resumed after audio wait'
    $fixture.AudioAppearsAfter = 0
    Remove-Item $config
    # An unintended output topology must switch straight back to PC before touching audio or Steam.
    $fixture.WrongTopology = $true
    $fixture.Reads = 0
    $fixture.Calls.Clear()
    & $tv
    Assert-True ($LASTEXITCODE -eq 1) 'Unexpected external topology was reported as success'
    Assert-True ($fixture.Calls.Contains('/LoadConfig') -and $fixture.Calls.Contains('/enable')) 'Wrong output was not rolled back'
    Assert-True (-not (Test-Path -LiteralPath $listenerFile)) 'Listener still active after fallback to PC'
    Assert-True (-not $fixture.Calls.Contains('steam://open/bigpicture')) 'Steam opened on the wrong monitor'
    $fixture.WrongTopology = $false

    # An interrupted staging directory is invisible. Published snapshots are retired together.
    $state = Join-Path $temp 'steam-tv-mode'
    $orphan = [IO.Directory]::CreateDirectory((Join-Path $state 'pending-interrupted'))
    [IO.File]::WriteAllText((Join-Path $orphan.FullName 'pc-displays.cfg'), 'partial')
    $fixture.PendingAudioAttempts = 2
    $fixture.FailHigh = $true
    $fixture.EnableNeedsPosition = $true
    $fixture.Calls.Clear()
    @{ MonitorId = $fixture.Id; TvAudioId = 'id-tv-configured'; PcAudioId = 'id-pc-configured' } |
        ConvertTo-Json | Set-Content (Join-Path $temp 'mode-settings.json') -Encoding UTF8
    & $tv
    Assert-True ($fixture.Calls.Contains('/EnableAtPosition')) 'TV did not retry activation with a position'
    Assert-True (($fixture.PositionRequestedAt - $fixture.EnableRequestedAt) -le 3) 'TV waited too long before retrying with a position'
    Assert-True ($fixture.Calls.IndexOf('/disable') -gt $fixture.Calls.IndexOf('/EnableAtPosition')) 'PC displays disabled before TV activation'
    $fixture.EnableNeedsPosition = $false
    Assert-True ($fixture.Audio -eq 'id-tv-configured') 'TV ignored configured audio'
    Assert-True ($fixture.Calls.Contains('steam://open/bigpicture')) 'Power failure blocked Steam'
    Assert-True (Test-Path (Join-Path $state 'pc-displays/pc-displays.cfg')) 'Snapshot was not published'
    & $pc
    Assert-True ($fixture.Audio -eq 'id-pc-configured') 'PC ignored configured audio'
    Assert-True (-not (Test-Path (Join-Path $state 'pc-displays'))) 'Snapshot was not retired'
    $fixture.FailHigh = $false
    $fixture.EnableNeedsPosition = $true
    $fixture.PositionReadyAfter = 10
    $fixture.Calls.Clear()
    & $tv
    Assert-True (@($fixture.Calls | Where-Object { $_ -eq '/EnableAtPosition' }).Count -eq 2 -and $fixture.Calls.Contains('steam://open/bigpicture')) 'TV did not retry after HDMI became ready'
    $fixture.PositionReadyAfter = 0
    $fixture.EnableNeedsPosition = $false
    & $pc
    # A slow driver may reject the second request while still applying the first.
    $fixture.DriverDelay = 24
    $fixture.Calls.Clear()
    & $tv
    Assert-True ($fixture.Calls.Contains('/EnableAtPosition') -and $fixture.Calls.Contains('steam://open/bigpicture')) 'A pending HDMI activation was abandoned after the early retry'
    $fixture.DriverDelay = 0
    & $pc
    Assert-True (($fixture.Active -join ',') -eq 'pc1,pc2') 'PC did not restore the layout after slow TV activation'
    $log = Get-Content (Join-Path $state 'mode.log') -Raw
    Assert-True ($log.Contains('power plan unavailable')) 'Lost power failure detail'
    Assert-True ($log.Contains('После отключения остальных экранов')) 'Lost topology failure detail'

    $fixture.AudioReads = 0
    $fixture.AudioDevices += [pscustomobject]@{ Name = 'Samsung'; 'Device State' = 'Unplugged'; 'Device Name' = 'Old HDMI'; 'Item ID' = 'old-port' }
    $fixture.AudioAppearsAfter = 2
    $fixture.Calls.Clear()
    @{ MonitorId = $fixture.Id; TvAudioName = 'Samsung'; PcAudioId = 'id-pc-configured' } |
        ConvertTo-Json | Set-Content (Join-Path $temp 'mode-settings.json') -Encoding UTF8
    & $tv
    Assert-True ($fixture.Audio -eq 'id-samsung') 'TV did not resolve the configured name after delayed HDMI enumeration'
    $log = Get-Content (Join-Path $state 'mode.log') -Raw
    Assert-True ($log.Contains('HDMI Audio (id-samsung)')) 'TV audio log did not include the resolved device name and Item ID'
    $fixture.AudioAppearsAfter = 0
    & $pc

    @{ MonitorId = $fixture.Id; TvAudioId = 'Samsung'; PcAudioId = 'id-pc-configured' } |
        ConvertTo-Json | Set-Content (Join-Path $temp 'mode-settings.json') -Encoding UTF8
    & $tv
    Assert-True ($LASTEXITCODE -eq 1 -and $fixture.Audio -eq 'id-pc-configured') 'Missing Item ID matched an endpoint name'
    & $pc
    @{ MonitorId = $fixture.Id; TvAudioName = 'Samsung'; PcAudioId = 'id-pc-configured' } |
        ConvertTo-Json | Set-Content (Join-Path $temp 'mode-settings.json') -Encoding UTF8
    $fixture.AudioDevices = @($fixture.AudioDevices | Where-Object { $_.'Item ID' -ne 'id-samsung' })
    $fixture.Calls.Clear()
    & $tv
    Assert-True ($LASTEXITCODE -eq 1) 'TV accepted a missing configured audio name'
    Assert-True (-not $fixture.Calls.Contains('steam://open/bigpicture')) 'Steam opened without the configured TV audio device'
    $log = Get-Content (Join-Path $state 'mode.log') -Raw
    Assert-True ($log.Contains("Не удалось назначить аудиоустройство 'Samsung' за 15 секунд")) 'Missing audio timeout did not identify the configured name'
    & $pc

    $fixture.AudioDevices = @(
        [pscustomobject]@{ Name = 'HDMI Audio'; 'Device State' = 'Active'; 'Device Name' = 'Samsung TV'; 'Item ID' = 'id-samsung' }
        [pscustomobject]@{ Name = 'Samsung SPDIF'; 'Device State' = 'Active'; 'Device Name' = 'Optical Output'; 'Item ID' = 'id-samsung-2' }
        [pscustomobject]@{ Name = 'Configured TV'; 'Device State' = 'Active'; 'Device Name' = 'Display Audio'; 'Item ID' = 'id-tv-configured' }
        [pscustomobject]@{ Name = 'Logitech G735'; 'Device State' = 'Active'; 'Device Name' = 'Logitech'; 'Item ID' = 'id-pc-configured' }
    )
    $fixture.Calls.Clear()
    & $tv
    Assert-True ($LASTEXITCODE -eq 1) 'TV selected an ambiguous configured audio name'
    $log = Get-Content (Join-Path $state 'mode.log') -Raw
    Assert-True ($log.Contains('id-samsung') -and $log.Contains('id-samsung-2')) 'Ambiguous audio diagnostic did not list candidate IDs'
    $fixture.AudioDevices = @(
        [pscustomobject]@{ Name = 'HDMI Audio'; 'Device State' = 'Active'; 'Device Name' = 'Samsung TV'; 'Item ID' = 'id-samsung' }
        [pscustomobject]@{ Name = 'Configured TV'; 'Device State' = 'Active'; 'Device Name' = 'Display Audio'; 'Item ID' = 'id-tv-configured' }
        [pscustomobject]@{ Name = 'Logitech G735'; 'Device State' = 'Active'; 'Device Name' = 'Logitech'; 'Item ID' = 'id-pc-configured' }
        [pscustomobject]@{ Name = 'Realtek'; 'Device State' = 'Active'; 'Device Name' = 'Realtek'; 'Item ID' = 'id-Realtek' }
    )
    & $pc

    Assert-True (-not $fixture.Calls.Contains('/external')) 'External projection used for two PC monitors'
    $fixture.SinglePc = $true
    $fixture.Active = @('pc1')
    $fixture.Calls.Clear()
    & $tv
    Assert-True ($fixture.Calls.Contains('/enable') -and -not $fixture.Calls.Contains('/external') -and $fixture.Active.Count -eq 1 -and $fixture.Active[0] -eq $fixture.Id) 'Native TV projection failed'
    & $pc
    Assert-True (($fixture.Active -join ',') -eq 'pc1') 'Single PC monitor was not restored'

    $fixture.PendingAudioAttempts = 100
    $fixture.Calls.Clear()
    & $tv
    Assert-True ($LASTEXITCODE -eq 1) 'TV accepted a permanently unavailable HDMI endpoint'
    Assert-True (-not $fixture.Calls.Contains('steam://open/bigpicture')) 'Steam opened after audio verification failed'
    $log = Get-Content (Join-Path $state 'mode.log') -Raw
    Assert-True ($log.Contains("Default использует 'id-pc-configured'")) 'Missing actual audio output in timeout diagnostic'
    $fixture.PendingAudioAttempts = 0
    & $pc

    # A missing audio tool must report failure while still restoring the power plan.
    & $tv
    Remove-Item -LiteralPath (Join-Path $temp 'SoundVolumeView.exe')
    & $pc
    Assert-True ($LASTEXITCODE -eq 1) 'Missing audio tool was reported as success'
    Assert-True ($fixture.Scheme -eq $original) 'PC abandoned power restoration after an audio failure'
    $log = Get-Content (Join-Path $temp 'steam-tv-mode/mode.log') -Raw
    Assert-True ($log.Contains('SoundVolumeView.exe')) 'Log did not identify the failed audio tool'

    Assert-True (Test-Path $listenerFile) 'Partial PC recovery disabled the return hotkey'
    New-Item -ItemType File (Join-Path $temp 'SoundVolumeView.exe') | Out-Null
    & $pc -ExpectedListener ([IO.File]::ReadAllText($listenerFile))
    Assert-True ($fixture.Audio -eq 'id-pc-configured' -and -not (Test-Path $listenerFile)) 'Hotkey retry did not complete PC recovery'

    Write-Host 'PASS: encoding, parsing, hotkey cancellation, display restoration, TV audio name/ID resolution, delayed and ambiguous endpoints, power restoration and partial failure'
} finally {
    $env:LOCALAPPDATA = $oldAppData
    $env:WINDIR = $oldWinDir
    Remove-Variable fixture -Scope Global -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
exit 0
