# При входе в Windows этот скрипт переключает картинку и звук на ТВ и открывает Steam Big Picture.

$scriptStartedAt = Get-Date -Format o

# Настройки телевизора
# В SoundVolumeView можно выбрать Item ID или ввести часть имени аудиовыхода ТВ.
$TvAudioName = "Samsung"
$audioMatchBy = 'Auto'

# Сколько секунд ждать телевизор, если он ещё просыпается.
$TvDetectTimeoutSeconds = 120

. (Join-Path $PSScriptRoot 'mode-common.ps1')
try {
    # Пока ищем телевизор, пользователь может отменить переход, запустив PC Mode.
    Write-ModeLog 'TV Mode: скрипт запущен.' -Timestamp $scriptStartedAt
    $settings = Get-ModeSettings
    if ($settings) {
        if ($settings.TvAudioName) { $TvAudioName = $settings.TvAudioName; $audioMatchBy = 'Name' }
        elseif ($settings.TvAudioId) { $TvAudioName = $settings.TvAudioId; $audioMatchBy = 'Id' }
    }
    $request = New-ModeRequest TV
    if (Test-Listener $request) { Start-ModeListener $request }
    Write-ModeLog 'TV Mode: начинаем поиск телевизора.'
    $tv = Find-TvMonitor -ToolPath $MultiMonitorTool -TvDisplayName $TvDisplayName -MonitorId (Get-ConfiguredMonitorId) -TimeoutSeconds $TvDetectTimeoutSeconds -RequestToken $request
    if (-not $tv) { return }
    Write-ModeLog "TV Mode: найден телевизор '$($tv.MonitorName)'."

    Invoke-ModeLock {
        if (-not (Test-ModeRequest $request)) { return }
        if (-not (Set-TvDisplayConfiguration -ToolPath $MultiMonitorTool -TvMonitor $tv -StateDirectory $StateDirectory -ExpectedPcIds $settings.PcMonitorIds)) {
            throw 'Не удалось включить только выбранный телевизор.'
        }
        Write-ModeLog 'TV Mode: Windows подтвердила переключение дисплеев.'
    }
    if (-not (Test-ModeRequest $request)) { return }
    Set-ModeAudio $TvAudioName -MatchBy $audioMatchBy -RequestToken $request
    Invoke-ModeLock {
        if (-not (Test-ModeRequest $request)) { return }
        try { Enable-TvPowerPlan } catch { Write-ModeLog "TV Mode: не удалось включить план питания: $_" }
        Start-Process 'steam://open/bigpicture'
        Write-ModeLog 'TV Mode: запрошен Steam Big Picture. Готово.'
    }
} catch {
    Invoke-ModeLock {
        if ($request -and (Test-ModeRequest $request) -and
            -not ((Test-Path (Join-Path $StateDirectory 'pc-displays')) -or (Test-Path (Join-Path $StateDirectory 'pc-displays.cfg')))) {
            [IO.File]::Delete($ListenerFile)
        }
    }
    Write-ModeLog "TV Mode: ошибка: $_"
    exit 1
}
