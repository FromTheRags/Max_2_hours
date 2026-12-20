# Starts the packaged game with only the package and Windows on the DLL search path,
# then checks that its own window opened. A process that merely stays alive is not
# enough: sdl12-compat keeps running behind an "Error" message box when SDL2.dll is missing.
#   usage: tools/smoke_test_windows.ps1 PACKAGE_DIR [EXPECTED_TITLE]
param(
    [Parameter(Mandatory)] [string]$PackageDir,
    [string]$ExpectedTitle = 'Protect & Perf'
)
$ErrorActionPreference = 'Stop'

Add-Type @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class SmokeWindows {
    delegate bool EnumProc(IntPtr hwnd, IntPtr lparam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lparam);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    // One line per visible top-level window of the process: its title, then any static text (message boxes).
    public static string[] Describe(uint processId) {
        var lines = new System.Collections.Generic.List<string>();
        EnumWindows((hwnd, l) => {
            uint pid; GetWindowThreadProcessId(hwnd, out pid);
            if (pid != processId || !IsWindowVisible(hwnd)) return true;
            var title = new StringBuilder(512); GetWindowText(hwnd, title, 512);
            var line = new StringBuilder(title.ToString());
            IntPtr child = IntPtr.Zero;
            while ((child = FindWindowEx(hwnd, child, "Static", null)) != IntPtr.Zero) {
                var text = new StringBuilder(1024); GetWindowText(child, text, 1024);
                if (text.Length > 0) line.Append(" | ").Append(text);
            }
            lines.Add(line.ToString());
            return true;
        }, IntPtr.Zero);
        return lines.ToArray();
    }
}
'@

$exe = Join-Path (Resolve-Path $PackageDir) 'max_2_hours.exe'
$env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
$process = Start-Process $exe -WorkingDirectory $env:TEMP -PassThru
try {
    $windows = @()
    for ($i = 0; $i -lt 20; $i++) {
        Start-Sleep -Milliseconds 500
        if ($process.HasExited) { throw "max_2_hours.exe exited early with code $($process.ExitCode)" }
        $windows = [SmokeWindows]::Describe([uint32]$process.Id)
        if ($windows | Where-Object { $_ -notlike "$ExpectedTitle*" }) { break }
        if ($windows | Where-Object { $_ -like "$ExpectedTitle*" }) { break }
    }
    "Visible windows: $($windows -join ' || ')"
    $unexpected = $windows | Where-Object { $_ -notlike "$ExpectedTitle*" }
    if ($unexpected) { throw "Unexpected window: $($unexpected -join ' || ')" }
    if (-not ($windows | Where-Object { $_ -like "$ExpectedTitle*" })) { throw "The '$ExpectedTitle' window did not open" }
    "OK: '$ExpectedTitle' window opened"
} finally {
    if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
}
