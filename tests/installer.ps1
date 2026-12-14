# Exercise task construction and config rollback without registering a Windows task.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$folder = Join-Path ([IO.Path]::GetTempPath()) ("steam install " + [guid]::NewGuid())
$installer = Join-Path $folder 'install-task.ps1'
$idFile = Join-Path $folder 'mode-settings.json'
$tvId = 'DISPLAY\TV\01'
$registered = [Collections.ArrayList]::new()
$readAnswers = [Collections.Generic.Queue[string]]::new()

function Get-MonitorRows {
    [pscustomobject]@{ Disconnected = 'No'; 'Monitor ID' = $tvId; 'Monitor Name' = 'TV' }
}
function Get-ActiveMonitorRecords {
    [pscustomobject]@{MonitorId='pc1'}
    [pscustomobject]@{MonitorId='pc2'}
    if ($activeTv) { [pscustomobject]@{MonitorId=$tvId} }
}
function Get-PlaybackDevices {
    [pscustomobject]@{ Name = 'TV Sound'; 'Device Name' = 'HDMI Audio'; 'Item ID' = 'tv-sound' }
    [pscustomobject]@{ Name = 'PC Sound'; 'Device Name' = 'Logitech'; 'Item ID' = 'pc-sound' }
}
function Read-Host {
    param([string]$Prompt)
    if ($readAnswers.Count -eq 0) { throw "Unexpected prompt: $Prompt" }
    return $readAnswers.Dequeue()
}
function New-ScheduledTaskAction { param($Execute, $Argument); $PSBoundParameters }
function New-ScheduledTaskTrigger { param([switch]$AtLogOn, $User); $PSBoundParameters }
function New-ScheduledTaskPrincipal { param($UserId, $LogonType, $RunLevel); $PSBoundParameters }
function New-ScheduledTaskSettingsSet {
    param([int]$Priority, [switch]$StartWhenAvailable, [switch]$AllowStartIfOnBatteries, [switch]$DontStopIfGoingOnBatteries)
    $PSBoundParameters
}
function Register-ScheduledTask {
    param($TaskName, $Action, $Trigger, $Principal, $Settings, [switch]$Force)
    if ($failRegistration) { throw 'Simulated scheduler failure' }
    [void]$registered.Add($PSBoundParameters)
}

try {
    [void][IO.Directory]::CreateDirectory($folder)
    Copy-Item -LiteralPath (Join-Path $root 'install-task.ps1') -Destination $installer
    & $installer -TvAudioId tv-sound -PcAudioId pc-sound -TvDisplayId $tvId 2>$null
    if ($LASTEXITCODE -ne 1 -or (Test-Path $idFile)) { throw 'Incomplete installation was accepted' }

    if ([Environment]::OSVersion.Platform -eq 'Win32NT') {
        foreach ($name in 'tv-mode.ps1','pc-mode.ps1','mode-common.ps1','hotkey-listener.ps1','SoundVolumeView.exe','MultiMonitorTool.exe','display-mode.ps1') {
            [IO.File]::WriteAllText((Join-Path $folder $name), '')
        }
        & $installer -TvDisplayId 'DISPLAY\OTHER' 2>$null
        if ($LASTEXITCODE -ne 1 -or (Test-Path $idFile)) { throw 'Unknown monitor was accepted' }

        $activeTv = $true
        & $installer -TvAudioId tv-sound -PcAudioId pc-sound -TvDisplayId $tvId 2>$null
        if ($LASTEXITCODE -ne 1 -or (Test-Path $idFile)) { throw 'Active TV was saved as a PC monitor' }
        $activeTv = $false
        $failRegistration = $false
        & $installer -TvAudioId tv-sound -PcAudioId pc-sound -TvDisplayId $tvId
        $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $task = $registered[0]
        if ($registered.Count -ne 1 -or $task.Principal.RunLevel -ne 'Limited' -or
            $task.Principal.LogonType -ne 'Interactive' -or $task.Principal.UserId -ne $user -or
            -not $task.Trigger.AtLogOn -or $task.Trigger.User -ne $user -or $task.Settings.Priority -ne 5 -or
            $task.Action.Argument -notlike '*-File "*"' -or (Get-Content $idFile -Raw | ConvertFrom-Json).MonitorId -ne $tvId -or
            (Get-Content $idFile -Raw | ConvertFrom-Json).TvAudioId -ne 'tv-sound' -or
            (Get-Content $idFile -Raw | ConvertFrom-Json).PcAudioId -ne 'pc-sound') {
            throw 'Invalid principal, logon trigger, action or persisted display'
        }

        & $installer -TvAudioName Samsung -PcAudioId pc-sound -TvDisplayId $tvId
        $settings = Get-Content $idFile -Raw | ConvertFrom-Json
        if (($settings.PcMonitorIds -join ',') -ne 'pc1,pc2' -or $settings.TvAudioName -ne 'Samsung' -or $settings.TvAudioId) {
            throw 'TvAudioName command-line parameter was not persisted'
        }

        [void]$readAnswers.Enqueue('3')
        [void]$readAnswers.Enqueue('Samsung HDMI')
        & $installer -PcAudioId pc-sound -TvDisplayId $tvId
        $settings = Get-Content $idFile -Raw | ConvertFrom-Json
        if ($readAnswers.Count -or $settings.TvAudioName -ne 'Samsung HDMI' -or $settings.TvAudioId) {
            throw 'Custom TV audio name was not persisted as the sole TV selector'
        }

        & $installer -TvAudioName Samsung -TvAudioId tv-sound -PcAudioId pc-sound -TvDisplayId $tvId 2>$null
        if ($LASTEXITCODE -ne 1 -or (Get-Content $idFile -Raw | ConvertFrom-Json).TvAudioName -ne 'Samsung HDMI') {
            throw 'Conflicting TV audio selectors were accepted or changed the saved configuration'
        }

        [IO.File]::WriteAllText($idFile, 'previous')
        $failRegistration = $true
        & $installer -TvAudioId tv-sound -PcAudioId pc-sound -TvDisplayId $tvId 2>$null
        if ($LASTEXITCODE -ne 1 -or [IO.File]::ReadAllText($idFile) -ne 'previous') {
            throw 'Registration failure did not restore the previous configuration'
        }
        Write-Host 'PASS: limited interactive task, ID and custom-name audio selection, and rollback'
    }
    Write-Host 'PASS: incomplete installation rejected'
} finally {
    if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
}
exit 0
