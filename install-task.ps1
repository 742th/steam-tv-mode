# Запусти при установке или обновлении из обычного PowerShell под пользователем Steam.
# Скрипт запоминает выбранный телевизор и настраивает запуск TV Mode при входе в Windows.
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$TvDisplayId,
    [string]$TvAudioName,
    [string]$TvAudioId,
    [string]$PcAudioId
)

$ErrorActionPreference = 'Stop'

try {
    if ($TvAudioName -and $TvAudioId) {
        throw 'Укажи только один параметр из -TvAudioName и -TvAudioId.'
    }

    foreach ($file in 'tv-mode.ps1', 'pc-mode.ps1', 'hotkey-listener.ps1', 'mode-common.ps1', 'SoundVolumeView.exe', 'display-mode.ps1', 'MultiMonitorTool.exe') {
        if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $file) -PathType Leaf)) {
            throw "Положи $file в папку $PSScriptRoot и повтори установку."
        }
    }

    . (Join-Path $PSScriptRoot 'mode-common.ps1')
    $displays = @(Get-MonitorRows -ToolPath (Join-Path $PSScriptRoot 'MultiMonitorTool.exe') |
        Where-Object { $_.Disconnected -ne 'Yes' -and $_.'Monitor ID' } | Sort-Object 'Monitor ID')
    if ($displays.Count -eq 0) {
        throw 'MultiMonitorTool не видит подключённых дисплеев. Проверь подключение телевизора.'
    }

    if ($PSBoundParameters.ContainsKey('TvDisplayId')) {
        $display = $displays | Where-Object { $_.'Monitor ID' -eq $TvDisplayId.Trim() } | Select-Object -First 1
        if (-not $display) {
            throw "Среди подключённых дисплеев нет устройства с Monitor ID '$TvDisplayId'."
        }
    } else {
        Write-Host 'Выбери телевизор, на котором должен открываться Steam:'
        for ($i = 0; $i -lt $displays.Count; $i++) {
            $name = $displays[$i].'Monitor Name'
            Write-Host ('{0}. {1}  [{2}]' -f ($i + 1), $name, $displays[$i].'Monitor ID')
        }
        $index = 0
        $answer = Read-Host 'Номер телевизора'
        if (-not [int]::TryParse($answer, [ref]$index) -or $index -lt 1 -or $index -gt $displays.Count) {
            throw 'Некорректный номер. Запусти установку снова.'
        }
        $display = $displays[$index - 1]
    }

    $pcScreens = @(Get-ActiveMonitorRecords -ToolPath (Join-Path $PSScriptRoot 'MultiMonitorTool.exe'))
    if (-not $pcScreens.Count -or $pcScreens.MonitorId -contains $display.'Monitor ID') {
        throw 'Оставь активными только рабочие мониторы и повтори установку.'
    }
    $devices = @(Get-PlaybackDevices)
    if (-not $devices.Count) { throw 'SoundVolumeView не нашёл устройства воспроизведения.' }
    function Select-TvAudio([string]$Id, [string]$Name) {
        if ($Name) {
            if ([string]::IsNullOrWhiteSpace($Name)) { throw 'Имя аудиоустройства ТВ не может быть пустым.' }
            return [pscustomobject]@{ Id = $null; Name = $Name.Trim() }
        }
        if ($Id) {
            if ($devices.'Item ID' -notcontains $Id) { throw "Нет аудиоустройства '$Id'." }
            return [pscustomobject]@{ Id = $Id; Name = $null }
        }
        for ($i = 0; $i -lt $devices.Count; $i++) {
            Write-Host ('{0}. {1} ({2}) [{3}]' -f ($i + 1), $devices[$i].Name, $devices[$i].'Device Name', $devices[$i].'Item ID')
        }
        $otherIndex = $devices.Count + 1
        Write-Host ('{0}. Другое — ввести часть имени, например Samsung' -f $otherIndex)
        $index = 0
        if (-not [int]::TryParse((Read-Host 'Номер устройства для вывода звука в режиме ТВ'), [ref]$index) -or $index -lt 1 -or $index -gt $otherIndex) {
            throw 'Некорректный номер аудиоустройства.'
        }
        if ($index -eq $otherIndex) {
            $name = (Read-Host 'Введи часть имени аудиоустройства ТВ')
            if ([string]::IsNullOrWhiteSpace($name)) { throw 'Имя аудиоустройства ТВ не может быть пустым.' }
            return [pscustomobject]@{ Id = $null; Name = $name.Trim() }
        }
        return [pscustomobject]@{ Id = $devices[$index - 1].'Item ID'; Name = $null }
    }
    function Select-AudioId([string]$Prompt, [string]$Id) {
        if ($Id) {
            if ($devices.'Item ID' -notcontains $Id) { throw "Нет аудиоустройства '$Id'." }
            return $Id
        }
        for ($i = 0; $i -lt $devices.Count; $i++) {
            Write-Host ('{0}. {1} ({2}) [{3}]' -f ($i + 1), $devices[$i].Name, $devices[$i].'Device Name', $devices[$i].'Item ID')
        }
        $index = 0
        if (-not [int]::TryParse((Read-Host $Prompt), [ref]$index) -or $index -lt 1 -or $index -gt $devices.Count) {
            throw 'Некорректный номер аудиоустройства.'
        }
        return $devices[$index - 1].'Item ID'
    }
    $tvAudio = Select-TvAudio $TvAudioId $TvAudioName
    $settings = [ordered]@{ MonitorId = $display.'Monitor ID'; PcMonitorIds = @($pcScreens.MonitorId) }
    if ($tvAudio.Id) { $settings['TvAudioId'] = $tvAudio.Id }
    else { $settings['TvAudioName'] = $tvAudio.Name }
    $settings['PcAudioId'] = Select-AudioId 'Номер устройства для вывода звука в режиме ПК' $PcAudioId
    $settingsJson = $settings | ConvertTo-Json
    $scriptPath = Join-Path $PSScriptRoot 'tv-mode.ps1'
    $powershell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $action = New-ScheduledTaskAction -Execute $powershell `
        -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$scriptPath`""
    $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    # Переключение экрана при входе должно конкурировать с другими приложениями на обычном приоритете.
    $settings = New-ScheduledTaskSettingsSet -Priority 5 -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

    $configPath = Join-Path $PSScriptRoot 'mode-settings.json'
    $tempPath = "$configPath.$([guid]::NewGuid()).tmp"
    $backupPath = "$tempPath.bak"
    try {
        [IO.File]::WriteAllText($tempPath, $settingsJson)
        if ([IO.File]::Exists($configPath)) {
            [IO.File]::Replace($tempPath, $configPath, $backupPath)
        } else {
            [IO.File]::Move($tempPath, $configPath)
        }
        try {
            Register-ScheduledTask -TaskName 'TV Gaming Mode' -Action $action -Trigger $trigger `
                -Principal $principal -Settings $settings -Force | Out-Null
        } catch {
            if ([IO.File]::Exists($backupPath)) {
                [IO.File]::Copy($backupPath, $configPath, $true)
                [IO.File]::Delete($backupPath)
            } else {
                [IO.File]::Delete($configPath)
            }
            throw
        }
        [IO.File]::Delete($backupPath)
    } finally {
        [IO.File]::Delete($tempPath)
    }

    Write-Host "Готово. Задача 'TV Gaming Mode' зарегистрирована для $user."
    Write-Host "Телевизор: $($display.'Monitor ID')"
} catch {
    Write-Error -Message $_.Exception.Message -ErrorAction Continue
    exit 1
}
