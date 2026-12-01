# Системная очередь сохраняет нажатие, даже когда PC Mode должен дождаться смены экранов.
param([Parameter(Mandatory)][string]$ListenerToken)

. (Join-Path $PSScriptRoot 'mode-common.ps1')
try {
    if (-not (Test-Listener $ListenerToken)) { return }
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class SteamTvModeHotkeyNative
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Message {
        public IntPtr Window;
        public uint Id;
        public UIntPtr WParam;
        public IntPtr LParam;
        public uint Time;
        public int X, Y;
        public uint Private;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
    [DllImport("user32.dll")]
    private static extern bool UnregisterHotKey(IntPtr window, int id);
    [DllImport("user32.dll", EntryPoint = "PeekMessageW")]
    private static extern bool PeekMessage(out Message msg, IntPtr window, uint first, uint last, uint remove);

    public static bool Register() {
        const uint altControlNoRepeat = 0x4003;
        return RegisterHotKey(IntPtr.Zero, 1, altControlNoRepeat, 0x50);
    }
    public static void Release() { UnregisterHotKey(IntPtr.Zero, 1); }
    public static bool WasPressed() {
        const uint wmHotkey = 0x0312;
        Message msg;
        return PeekMessage(out msg, IntPtr.Zero, wmHotkey, wmHotkey, 1) && msg.WParam.ToUInt64() == 1;
    }
}
"@

    # При повторном TV Mode предыдущий слушатель освобождает сочетание после смены токена.
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (-not [SteamTvModeHotkeyNative]::Register()) {
        if (-not (Test-Listener $ListenerToken)) { return }
        if ($timer.Elapsed.TotalSeconds -ge 5) { throw 'Сочетание Ctrl+Alt+P недоступно.' }
        Start-Sleep -Milliseconds 100
    }
    try {
        $ready = [Threading.EventWaitHandle]::OpenExisting("Local\SteamTvModeReady-$ListenerToken")
        $null = $ready.Set()
        $pcMode = Join-Path $PSScriptRoot 'pc-mode.ps1'
        while (Test-Listener $ListenerToken) {
            if ([SteamTvModeHotkeyNative]::WasPressed()) {
                & $pcMode -ExpectedListener $ListenerToken
            } else {
                Start-Sleep -Milliseconds 100
            }
        }
    } finally {
        if ($ready) { $ready.Dispose() }
        [SteamTvModeHotkeyNative]::Release()
    }
} catch {
    Write-ModeLog "Горячая клавиша: $_"
    exit 1
}
