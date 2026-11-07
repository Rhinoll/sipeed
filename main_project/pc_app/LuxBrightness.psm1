# LuxBrightness.psm1 - logic for the Tang Nano 9K light meter auto-brightness app.
# Windows PowerShell 5.1, no external modules. The functions are pure where possible
# so they can be unit-tested without hardware (see tests\Run-Tests.ps1).

Set-StrictMode -Version 2.0

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------
function Get-DefaultSettings {
    [pscustomobject]@{
        Port              = 'auto'   # 'auto' or e.g. 'COM5'
        Backend           = 'auto'   # 'auto', 'wmi' (laptop panel), 'ddc' (external monitor), 'none'
        MinBrightness     = 10
        MaxBrightness     = 100
        # [lux, brightness %]; interpolated on a log10(lux + 1) scale
        Curve             = @(@(0, 10), @(10, 20), @(50, 35), @(200, 50), @(500, 65), @(1000, 80), @(3000, 95), @(10000, 100))
        Smoothing         = 0.3      # EMA factor per reading (board sends ~4 readings/s)
        Hysteresis        = 3        # ignore target changes smaller than this (percent points)
        MaxStepPerUpdate  = 5        # smooth fades: at most this many points per update
        MinIntervalMs     = 250      # minimum time between brightness writes (ddc: at least 1000)
        NoDataTimeoutSec  = 5        # reconnect if no line arrives for this long
        # The light meter lives in SRAM (Flash keeps another design), so after every power-up
        # the board must be re-programmed. If the board is connected but sends no LUX lines,
        # load this bitstream into SRAM automatically (needs GOWIN programmer_cli.exe).
        AutoLoadFirmware  = $true
        Bitstream         = '..\src\impl_meter\pnr\light_meter.fs'   # relative to pc_app
        Programmer        = 'auto'   # programmer_cli.exe path, its folder, a GOWIN root, or 'auto'
    }
}

function Import-Settings {
    param([string]$Path)
    $s = Get-DefaultSettings
    if ($Path -and (Test-Path -LiteralPath $Path)) {
        $json = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $json.PSObject.Properties) {
            if ($p.Name -like '_*') { continue }   # "_comment" / "_help..." keys
            if ($s.PSObject.Properties.Name -contains $p.Name) { $s.($p.Name) = $p.Value }
            else { Write-Warning "settings.json: unknown key '$($p.Name)' ignored" }
        }
    }
    Assert-Settings $s
    $s
}

function Assert-Settings {
    param($s)
    if ($s.MinBrightness -lt 0 -or $s.MaxBrightness -gt 100 -or $s.MinBrightness -gt $s.MaxBrightness) {
        throw 'settings: need 0 <= MinBrightness <= MaxBrightness <= 100'
    }
    if ($s.Smoothing -le 0 -or $s.Smoothing -gt 1) { throw 'settings: Smoothing must be in (0, 1]' }
    $prev = -1
    foreach ($pt in $s.Curve) {
        if (@($pt).Count -ne 2) { throw 'settings: each Curve point must be [lux, percent]' }
        if ([double]$pt[0] -le $prev) { throw 'settings: Curve lux values must increase' }
        $prev = [double]$pt[0]
    }
}

# ---------------------------------------------------------------------------
# Protocol: "LUX=00350 STATUS=OK" / "LUX=----- STATUS=NOSENSOR"
# ---------------------------------------------------------------------------
function ConvertFrom-LuxLine {
    param([string]$Line)
    if ($null -eq $Line) { return $null }
    $m = [regex]::Match($Line, '^\s*LUX=(\d{1,5}|-+)\s+STATUS=([A-Z]+)')
    if (-not $m.Success) { return $null }
    $ok = ($m.Groups[2].Value -eq 'OK') -and ($m.Groups[1].Value -match '^\d+$')
    $lux = $null
    if ($ok) { $lux = [int]$m.Groups[1].Value }
    [pscustomobject]@{ Ok = $ok; Lux = $lux; Status = $m.Groups[2].Value }
}

# ---------------------------------------------------------------------------
# Lux -> brightness curve (log scale interpolation)
# ---------------------------------------------------------------------------
function Get-TargetBrightness {
    param([double]$Lux, $Settings)
    $curve = @($Settings.Curve)
    $l = [math]::Log10([math]::Max(0, $Lux) + 1)
    $pct = [double]$curve[-1][1]
    if ($l -le [math]::Log10([double]$curve[0][0] + 1)) {
        $pct = [double]$curve[0][1]
    } else {
        for ($i = 1; $i -lt $curve.Count; $i++) {
            $l1 = [math]::Log10([double]$curve[$i][0] + 1)
            if ($l -le $l1) {
                $l0 = [math]::Log10([double]$curve[$i - 1][0] + 1)
                $p0 = [double]$curve[$i - 1][1]; $p1 = [double]$curve[$i][1]
                $pct = $p0 + ($p1 - $p0) * ($l - $l0) / ($l1 - $l0)
                break
            }
        }
    }
    $pct = [math]::Min([double]$Settings.MaxBrightness, [math]::Max([double]$Settings.MinBrightness, $pct))
    [int][math]::Round($pct)
}

# ---------------------------------------------------------------------------
# Controller: smoothing + hysteresis + step limit + rate limit
# ---------------------------------------------------------------------------
function New-BrightnessController {
    param($Settings, [Nullable[int]]$Current = $null)
    [pscustomobject]@{
        Settings  = $Settings
        Ema       = $null              # smoothed log10(lux + 1)
        Current   = $Current           # last applied / read brightness
        LastSet   = [datetime]::MinValue
        Target    = $null
        SmoothLux = $null
        Fading    = $false             # a change is in progress (hysteresis already passed)
        Recent    = New-Object System.Collections.Generic.List[double]   # last 3 log-lux values
    }
}

# Feed one lux reading. Returns the brightness to apply now, or $null for "no change".
#  * median of the last 3 readings: a single spike (phone flash, reflection) is ignored
#  * EMA smoothing on a log scale (a short shadow does not jerk the screen)
#  * a change starts only when the target differs by >= Hysteresis points,
#    then fades in steps of <= MaxStepPerUpdate until the target is reached
#  * writes are at least MinIntervalMs apart
function Step-BrightnessController {
    param($Controller, [double]$Lux, [datetime]$Now = (Get-Date))
    $s = $Controller.Settings
    $Controller.Recent.Add([math]::Log10([math]::Max(0, $Lux) + 1))
    if ($Controller.Recent.Count -gt 3) { $Controller.Recent.RemoveAt(0) }
    $sorted = @($Controller.Recent | Sort-Object)
    $l = $sorted[[int][math]::Floor(($sorted.Count - 1) / 2)]
    if ($null -eq $Controller.Ema) { $Controller.Ema = $l }
    else { $Controller.Ema = $Controller.Ema + $s.Smoothing * ($l - $Controller.Ema) }
    $Controller.SmoothLux = [math]::Pow(10, $Controller.Ema) - 1
    $target = Get-TargetBrightness -Lux $Controller.SmoothLux -Settings $s
    $Controller.Target = $target

    if ($null -eq $Controller.Current) {
        # First reading and the current brightness is unknown: jump straight to target
        $Controller.Current = $target
        $Controller.LastSet = $Now
        return $target
    }
    $diff = $target - $Controller.Current
    if (-not $Controller.Fading) {
        if ([math]::Abs($diff) -lt $s.Hysteresis) { return $null }
        $Controller.Fading = $true
    }
    if ($diff -eq 0) { $Controller.Fading = $false; return $null }
    if (($Now - $Controller.LastSet).TotalMilliseconds -lt $s.MinIntervalMs) { return $null }
    $step = [math]::Max(-$s.MaxStepPerUpdate, [math]::Min($s.MaxStepPerUpdate, $diff))
    $new = [int]($Controller.Current + $step)
    $Controller.Current = $new
    $Controller.LastSet = $Now
    if ($new -eq $target) { $Controller.Fading = $false }
    $new
}

# ---------------------------------------------------------------------------
# Brightness backends
# ---------------------------------------------------------------------------
$script:DdcLoaded = $false
function Initialize-Ddc {
    if ($script:DdcLoaded) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class LuxDdc {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct PHYSICAL_MONITOR { public IntPtr hPhysicalMonitor;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string szPhysicalMonitorDescription; }
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int left, top, right, bottom; }
    delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdc, ref RECT rect, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc proc, IntPtr data);
    [DllImport("dxva2.dll")] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr h, out uint n);
    [DllImport("dxva2.dll")] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr h, uint n, [Out] PHYSICAL_MONITOR[] arr);
    [DllImport("dxva2.dll")] static extern bool DestroyPhysicalMonitors(uint n, PHYSICAL_MONITOR[] arr);
    [DllImport("dxva2.dll")] static extern bool GetMonitorBrightness(IntPtr h, out uint min, out uint cur, out uint max);
    [DllImport("dxva2.dll")] static extern bool SetMonitorBrightness(IntPtr h, uint value);

    static List<PHYSICAL_MONITOR[]> Open() {
        var hs = new List<IntPtr>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr h, IntPtr d, ref RECT r, IntPtr p) => { hs.Add(h); return true; }, IntPtr.Zero);
        var all = new List<PHYSICAL_MONITOR[]>();
        foreach (var h in hs) {
            uint n;
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(h, out n) || n == 0) continue;
            var arr = new PHYSICAL_MONITOR[n];
            if (GetPhysicalMonitorsFromHMONITOR(h, n, arr)) all.Add(arr);
        }
        return all;
    }
    static void Close(List<PHYSICAL_MONITOR[]> all) { foreach (var a in all) DestroyPhysicalMonitors((uint)a.Length, a); }

    // Returns brightness in percent of each DDC/CI capable monitor (empty if none)
    public static int[] Get() {
        var res = new List<int>(); var all = Open();
        try {
            foreach (var a in all) foreach (var m in a) {
                uint mn, cur, mx;
                if (GetMonitorBrightness(m.hPhysicalMonitor, out mn, out cur, out mx) && mx > mn)
                    res.Add((int)Math.Round(100.0 * (cur - mn) / (mx - mn)));
            }
        } finally { Close(all); }
        return res.ToArray();
    }
    // Sets all DDC/CI capable monitors; returns how many accepted the value
    public static int Set(int percent) {
        int ok = 0; var all = Open();
        try {
            foreach (var a in all) foreach (var m in a) {
                uint mn, cur, mx;
                if (!GetMonitorBrightness(m.hPhysicalMonitor, out mn, out cur, out mx) || mx <= mn) continue;
                uint v = (uint)Math.Round(mn + (mx - mn) * Math.Max(0, Math.Min(100, percent)) / 100.0);
                if (SetMonitorBrightness(m.hPhysicalMonitor, v)) ok++;
            }
        } finally { Close(all); }
        return ok;
    }
}
'@
    $script:DdcLoaded = $true
}

function Test-WmiBrightness {
    try {
        $b = Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction Stop
        return (@($b).Count -gt 0)
    } catch { return $false }
}

function Test-DdcBrightness {
    try { Initialize-Ddc; return ([LuxDdc]::Get().Length -gt 0) } catch { return $false }
}

# Returns @{ Name; Get = { -> int or $null }; Set = { param($pct) } }
function Get-BrightnessBackend {
    param([string]$Mode = 'auto')
    $mode = $Mode.ToLowerInvariant()
    if ($mode -eq 'auto') {
        if (Test-WmiBrightness) { $mode = 'wmi' }
        elseif (Test-DdcBrightness) { $mode = 'ddc' }
        else { throw 'No adjustable display found: WMI (laptop panel) and DDC/CI (external monitor) are both unavailable. Enable DDC/CI in the monitor menu, or run with -DryRun.' }
    }
    switch ($mode) {
        'wmi' {
            [pscustomobject]@{
                Name = 'WMI (laptop display)'
                Get  = { [int](@(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness)[0].CurrentBrightness) }
                Set  = { param($pct)
                         Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightnessMethods |
                             Invoke-CimMethod -MethodName WmiSetBrightness -Arguments @{ Timeout = [uint32]1; Brightness = [byte]$pct } | Out-Null }
                MinIntervalMs = 0
            }
        }
        'ddc' {
            Initialize-Ddc
            [pscustomobject]@{
                Name = 'DDC/CI (external monitor)'
                Get  = { $v = [LuxDdc]::Get(); if ($v.Length) { [int]$v[0] } else { $null } }
                Set  = { param($pct) [void][LuxDdc]::Set([int]$pct) }
                MinIntervalMs = 1000   # DDC/CI is slow; monitors also dislike frequent writes
            }
        }
        'none' {
            $log = New-Object System.Collections.ArrayList
            $o = [pscustomobject]@{
                Name = 'none (dry run)'
                Log  = $log
                Get  = $null
                Set  = $null
                MinIntervalMs = 0
            }
            $o.Get = { $null }.GetNewClosure()
            $o.Set = { param($pct) [void]$log.Add([int]$pct) }.GetNewClosure()
            $o
        }
        default { throw "Unknown backend '$Mode' (use auto, wmi, ddc or none)" }
    }
}

# ---------------------------------------------------------------------------
# Serial port discovery
# ---------------------------------------------------------------------------
# Tang Nano 9K's BL702 enumerates as FTDI VID_0403 PID_6010; interface B is the UART.
function Get-BoardPortCandidates {
    param($PnpDevices = $null)
    if ($null -eq $PnpDevices) {
        $PnpDevices = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -match '\(COM\d+\)' })
    }
    $ranked = foreach ($d in $PnpDevices) {
        $m = [regex]::Match([string]$d.Name, '\((COM\d+)\)')
        if (-not $m.Success) { continue }
        $id = [string]$d.PNPDeviceID
        $score = 0
        if ($id -match 'VID_0403[&+]PID_6010') { $score += 10 }
        if ($id -match 'FACTORYAIOT') { $score += 5 }
        [pscustomobject]@{ Port = $m.Groups[1].Value; Score = $score; Name = $d.Name }
    }
    @($ranked | Sort-Object -Property @{Expression = 'Score'; Descending = $true }, Port | ForEach-Object Port)
}

# Only ports that look like a Tang Nano 9K (BL702 bridge, VID_0403 PID_6010)
function Get-BoardPorts {
    param($PnpDevices = $null)
    if ($null -eq $PnpDevices) {
        $PnpDevices = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -match '\(COM\d+\)' })
    }
    @(foreach ($d in $PnpDevices) {
        $m = [regex]::Match([string]$d.Name, '\((COM\d+)\)')
        if ($m.Success -and ([string]$d.PNPDeviceID -match 'VID_0403[&+]PID_6010')) { $m.Groups[1].Value }
    })
}

# The board's USB-UART bridge (BL702) keeps a backlog (~5 KB, 190 lines = ~50 s) of lines
# sent while no program had the port open, and dumps it a few ms AFTER the port is opened.
# Reading it would apply minute-old light values, so drop everything until the stream is live
# (live data = one 27-byte line per 250 ms).
function Clear-SerialBacklog {
    param([System.IO.Ports.SerialPort]$SerialPort, [int]$MaxWaitMs = 3000)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        Start-Sleep -Milliseconds 150
        $n = $SerialPort.BytesToRead
        $SerialPort.DiscardInBuffer()
    } while ($n -gt 60 -and $sw.ElapsedMilliseconds -lt $MaxWaitMs)
}

# Opens a port and checks whether light-meter lines arrive within $TimeoutMs
function Test-LuxPort {
    param([string]$Port, [int]$TimeoutMs = 2500)
    $sp = $null
    try {
        $sp = New-Object System.IO.Ports.SerialPort $Port, 115200, 'None', 8, 'One'
        $sp.ReadTimeout = 300
        $sp.NewLine = "`n"
        $sp.Open()
        Clear-SerialBacklog $sp
        $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
        while ((Get-Date) -lt $deadline) {
            try { if (ConvertFrom-LuxLine $sp.ReadLine()) { return $true } } catch [System.TimeoutException] { }
        }
        return $false
    } catch {
        return $false
    } finally {
        if ($sp) { $sp.Dispose() }
    }
}

function Find-LightMeterPort {
    param([string]$Preferred = 'auto')
    if ($Preferred -and $Preferred -ne 'auto') { return $Preferred }
    # @() is essential: a one-element result would be unrolled into a plain string and
    # "+=" below would then concatenate strings ("COM5COM7") instead of adding ports
    $candidates = @(Get-BoardPortCandidates)
    $all = @([System.IO.Ports.SerialPort]::GetPortNames() | Sort-Object -Unique)
    foreach ($p in $all) { if ($candidates -notcontains $p) { $candidates += $p } }
    foreach ($p in $candidates) {
        if (Test-LuxPort -Port $p) { return $p }
    }
    return $null
}

Export-ModuleMember -Function *
