$ErrorActionPreference = 'Stop'
$StateDirectory = Join-Path $env:LOCALAPPDATA 'steam-tv-mode'
[IO.Directory]::CreateDirectory($StateDirectory) | Out-Null
$RequestFile = Join-Path $StateDirectory 'request'
$PowerPlanFile = Join-Path $StateDirectory 'original-power-scheme'
$ListenerFile = Join-Path $StateDirectory 'listener'
$LogFile = Join-Path $StateDirectory 'mode.log'

# Автозапуск, ярлык и горячая клавиша могут сработать одновременно.
# Эта блокировка даёт одному скрипту закончить переключение, прежде чем начнёт другой.
function Invoke-ModeLock([scriptblock]$Action) {
    $mutex = [Threading.Mutex]::new($false, 'Local\SteamTvModeTransition')
    try {
        try { $null = $mutex.WaitOne() } catch [Threading.AbandonedMutexException] {}
        try { & $Action } finally { $mutex.ReleaseMutex() }
    } finally { $mutex.Dispose() }
}

function Write-ModeLog([string]$Message, [string]$Timestamp = (Get-Date -Format o)) {
    Write-Host $Message
    Invoke-ModeLock {
        Add-Content -LiteralPath $LogFile -Encoding UTF8 -Value "$Timestamp [$PID] $Message"
    }
}

function New-ModeRequest([string]$Mode, [string]$ExpectedListener) {
    Invoke-ModeLock {
        if ($ExpectedListener -and -not (Test-Listener $ExpectedListener)) { return }
        $token = "$Mode-$([guid]::NewGuid())"
        [IO.File]::WriteAllText($RequestFile, $token)
        if ($Mode -eq 'TV' -and -not (Test-ReadyListener)) {
            [IO.File]::WriteAllText($ListenerFile, $token)
        }
        $token
    }
}

function Test-ModeRequest([string]$Token) {
    Invoke-ModeLock { [IO.File]::ReadAllText($RequestFile) -eq $Token }
}

function Test-Listener([string]$Token) {
    Invoke-ModeLock {
        [IO.File]::Exists($ListenerFile) -and [IO.File]::ReadAllText($ListenerFile) -eq $Token
    }
}

function Test-ReadyListener {
    if (-not [IO.File]::Exists($ListenerFile)) { return $false }
    $token = [IO.File]::ReadAllText($ListenerFile)
    try {
        $ready = [Threading.EventWaitHandle]::OpenExisting("Local\SteamTvModeReady-$token")
    } catch [Threading.WaitHandleCannotBeOpenedException] { return $false }
    try { return $ready.WaitOne(0) } finally { $ready.Dispose() }
}

function Start-ModeListener([string]$Token) {
    $eventName = "Local\SteamTvModeReady-$Token"
    $ready = [Threading.EventWaitHandle]::new($false, 'ManualReset', $eventName)
    try {
        $listener = Join-Path $PSScriptRoot 'hotkey-listener.ps1'
        $process = Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$listener`" $Token"
        try {
            $timer = [Diagnostics.Stopwatch]::StartNew()
            while (-not $ready.WaitOne(100)) {
                if ($process.HasExited -or $timer.Elapsed.TotalSeconds -ge 15) {
                    if (-not (Test-ModeRequest $Token)) { return }
                    throw 'Не удалось зарегистрировать Ctrl+Alt+P. Проверь журнал и другие программы с этим сочетанием.'
                }
            }
        } finally { $process.Dispose() }
    } finally { $ready.Dispose() }
}

. (Join-Path $PSScriptRoot 'display-mode.ps1')
$MultiMonitorTool = Join-Path $PSScriptRoot 'MultiMonitorTool.exe'
$SettingsPath = Join-Path $PSScriptRoot 'mode-settings.json'
function Get-ModeSettings {
    if ([IO.File]::Exists($SettingsPath)) {
        Get-Content -LiteralPath $SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
    }
}

function Get-PlaybackDevices {
    $csv = Join-Path ([IO.Path]::GetTempPath()) ("steam-audio-" + [guid]::NewGuid() + ".csv")
    try {
        $null = Invoke-ModeNative (Join-Path $PSScriptRoot 'SoundVolumeView.exe') @('/scomma', $csv, '/Columns', 'Type,Direction,Device State,Name,Device Name,Item ID,Default,Default Multimedia,Default Communications')
        Import-Csv -LiteralPath $csv | Where-Object { $_.Type -eq 'Device' -and $_.Direction -eq 'Render' -and $_.'Item ID' }
    } finally {
        [IO.File]::Delete($csv)
    }
}

function Get-ConfiguredMonitorId {
    $settings = Get-ModeSettings
    if ($settings) { return $settings.MonitorId }
    $path = Join-Path $PSScriptRoot 'tv-display.id'
    if ([IO.File]::Exists($path)) { [IO.File]::ReadAllText($path).Trim() }
}

function Set-ModeAudio([string]$Name, [ValidateSet('Auto','Id','Name')][string]$MatchBy = 'Auto', [string]$RequestToken) {
    $tool = Join-Path $PSScriptRoot 'SoundVolumeView.exe'
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) { throw "Не найден $tool" }
    if ([string]::IsNullOrWhiteSpace($Name)) { throw 'Не задано аудиоустройство для режима.' }

    $selector = $Name.Trim()
    $deadline = (Get-Date).AddSeconds(15)
    # Блокируем только одну попытку. Между попытками PC Mode может отменить ожидание HDMI.
    $attempt = {
        if ($RequestToken -and -not (Test-ModeRequest $RequestToken)) { return }
        $devices = @()
        $readFailure = $null
        try {
            $devices = @(Get-PlaybackDevices)
        } catch {
            $readFailure = $_.Exception.Message
        }

        $matchingDevices = @()
        if ($MatchBy -ne 'Name') {
            $matchingDevices = @($devices | Where-Object { $_.'Item ID' -eq $selector })
        }
        if ($MatchBy -ne 'Id' -and -not $matchingDevices.Count) {
            $matchingDevices = @($devices | Where-Object {
                $nameMatches = -not [string]::IsNullOrWhiteSpace($_.Name) -and
                    $_.Name.IndexOf($selector, [StringComparison]::OrdinalIgnoreCase) -ge 0
                $deviceNameMatches = -not [string]::IsNullOrWhiteSpace($_.'Device Name') -and
                    $_.'Device Name'.IndexOf($selector, [StringComparison]::OrdinalIgnoreCase) -ge 0
                $_.'Device State' -eq 'Active' -and ($nameMatches -or $deviceNameMatches)
            })
        }

        if ($matchingDevices.Count -gt 1) {
            $candidates = ($matchingDevices | ForEach-Object { "'{0}' ({1})" -f $_.Name, $_.'Item ID' }) -join ', '
            throw "Имя аудиоустройства '$selector' совпало с несколькими устройствами: $candidates."
        }

        if ($matchingDevices.Count -eq 1) {
            $device = [string]$matchingDevices[0].'Item ID'
            try {
                $null = Invoke-ModeNative $tool @('/SetDefault', $device, 'all')
                $lastFailure = $null
                $after = @(Get-PlaybackDevices)
                foreach ($role in 'Default', 'Default Multimedia', 'Default Communications') {
                    $actual = @($after | Where-Object { $_.$role -eq 'Render' } | ForEach-Object { $_.'Item ID' }) -join ', '
                    if ($actual -ne $device) {
                        $lastFailure = "$role использует '$actual', ожидалось '$device'."
                        break
                    }
                }
                if (-not $lastFailure) {
                    $deviceName = if ($matchingDevices[0].Name) { $matchingDevices[0].Name } else { $matchingDevices[0].'Device Name' }
                    Write-ModeLog "Аудиоустройство: $deviceName ($device)"
                    return
                }
            } catch {
                $lastFailure = $_.Exception.Message
            }
        } else {
            if ($readFailure) { $lastFailure = "Не удалось прочитать список SoundVolumeView: $readFailure" }
            else { $lastFailure = "Аудиоустройство '$selector' пока не найдено в SoundVolumeView." }
        }

        return $lastFailure
    }

    do {
        $lastFailure = Invoke-ModeLock $attempt
        if (-not $lastFailure) { return }
        if ((Get-Date) -ge $deadline) {
            throw "Не удалось назначить аудиоустройство '$selector' за 15 секунд. $lastFailure"
        }
        # HDMI-аудио может появиться только после включения дисплея телевизора.
        Start-Sleep -Milliseconds 500
    } while ($true)
}

function Enable-TvPowerPlan {
    # Запоминаем исходный план только при первом входе. Повторный запуск TV Mode должен его сохранить.
    if (-not [IO.File]::Exists($PowerPlanFile)) {
        $current = Invoke-ModeNative powercfg.exe @('/getactivescheme')
        if ($current -notmatch '[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}') {
            throw "Не удалось определить текущую схему питания: $current"
        }
        [IO.File]::WriteAllText("$PowerPlanFile.tmp", $Matches[0])
        [IO.File]::Move("$PowerPlanFile.tmp", $PowerPlanFile)
    }
    $null = Invoke-ModeNative powercfg.exe @('/setactive', 'SCHEME_MIN')
    Write-ModeLog 'Включена производительная схема питания.'
}

function Restore-PcPowerPlan {
    if ([IO.File]::Exists($PowerPlanFile)) {
        $original = [guid]::Parse([IO.File]::ReadAllText($PowerPlanFile))
        $null = Invoke-ModeNative powercfg.exe @('/setactive', $original.ToString())
        [IO.File]::Delete($PowerPlanFile)
        Write-ModeLog "Восстановлена схема питания $original."
    }
}
