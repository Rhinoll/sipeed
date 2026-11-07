<#
.SYNOPSIS
    Автояркость экрана по датчику освещённости на плате Sipeed Tang Nano 9K.

.DESCRIPTION
    Читает строки "LUX=00350 STATUS=OK" с COM-порта платы (115200 бод) и плавно
    меняет яркость экрана:
      * ноутбук               - через WMI (встроенная панель);
      * внешний монитор (ПК)  - через DDC/CI (должен быть включён в меню монитора).
    Порт платы находится автоматически. Если плату отключить, скрипт ждёт её
    и переподключается сам.
    Если плата подключена, но показаний нет (после включения она запускает то, что
    во Flash), прошивка измерителя сама загружается в SRAM через GOWIN Programmer.

    Обычный запуск: двойной щелчок по Start-AutoBrightness.bat.
    Настройки (кривая люкс -> %, сглаживание и т.д.): settings.json рядом со скриптом.

.EXAMPLE
    .\AutoBrightness.ps1                    # обычная работа
    .\AutoBrightness.ps1 -DryRun            # только показывать, яркость не менять
    .\AutoBrightness.ps1 -Port COM5         # указать порт вручную
    .\AutoBrightness.ps1 -SetBrightness 90  # один раз выставить яркость и выйти
    .\AutoBrightness.ps1 -ReplayFile ..\sim_out\uart_log.txt -DryRun   # прогон по записи
#>
[CmdletBinding()]
param(
    [string]$Port,
    [ValidateRange(-1, 100)][int]$SetBrightness = -1,
    [ValidateSet('', 'auto', 'wmi', 'ddc', 'none')][string]$Backend = '',
    [switch]$DryRun,
    [string]$SettingsPath,
    [string]$LogFile,
    [switch]$Quiet,
    [string]$ReplayFile,
    [int]$ReplayDelayMs = 0,
    [int]$ReplayStepMs = 250,
    [switch]$PassThru
)
$ErrorActionPreference = 'Stop'
# Note: in Windows PowerShell 5.1 $PSScriptRoot is empty inside param() defaults when
# started with -File, so all paths are resolved here.
$here = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $SettingsPath) { $SettingsPath = Join-Path $here 'settings.json' }
Import-Module (Join-Path $here 'LuxBrightness.psm1') -Force
Import-Module (Join-Path $here 'GowinTools.psm1') -Force

# ---- Settings: settings.json, then command-line overrides ----
$settings = Import-Settings -Path $SettingsPath
if ($Port) { $settings.Port = $Port }
if ($Backend) { $settings.Backend = $Backend }
if ($DryRun) { $settings.Backend = 'none' }

# ---- Console / log output ----
# Write-Log: event on its own line (+ log file); Write-Status: one live line, overwritten in place
function Write-Log([string]$msg) {
    $line = '{0:HH:mm:ss} {1}' -f (Get-Date), $msg
    if (-not $Quiet) { Write-Host "`r$line".PadRight(100) }
    if ($LogFile) { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 }
}
function Write-Status([string]$msg) {
    if (-not $Quiet) { Write-Host ("`r" + $msg.PadRight(99)) -NoNewline }
}

# ---- Brightness backend ----
try {
    $backendObj = Get-BrightnessBackend -Mode $settings.Backend
} catch {
    Write-Host "ОШИБКА: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Подсказка: на ноутбуке работает WMI; для внешнего монитора включите DDC/CI в его меню.'
    exit 2
}
if ($backendObj.MinIntervalMs -gt $settings.MinIntervalMs) { $settings.MinIntervalMs = $backendObj.MinIntervalMs }

# ---- One-shot mode: set brightness and exit (e.g. restore after testing) ----
if ($SetBrightness -ge 0) {
    & $backendObj.Set $SetBrightness
    $now = $null; try { $now = & $backendObj.Get } catch { }
    Write-Host ("Яркость установлена: {0}% ({1}); сейчас: {2}" -f $SetBrightness, $backendObj.Name, $(if ($null -ne $now) { "$now%" } else { 'н/д' }))
    exit 0
}

$initial = $null
try { $initial = & $backendObj.Get } catch { $initial = $null }
$controller = New-BrightnessController -Settings $settings -Current $initial
$applied = New-Object System.Collections.ArrayList
$stats = @{ Lines = 0; Readings = 0; Errors = 0 }

Write-Log ("Яркость: {0}; текущая: {1}" -f $backendObj.Name, $(if ($null -ne $initial) { "$initial%" } else { 'неизвестна' }))

# ---- Processing of one line from the board ----
$script:lastStatus = 'OK'
$statusText = @{
    OK       = 'Датчик OK'
    NOSENSOR = 'Датчик не отвечает (NOSENSOR): нет питания датчика / GND / неисправен'
    BUSFAULT = 'Неисправность проводов (BUSFAULT): обрыв или замыкание SDA/SCL'
}
function Write-FileLog([string]$msg) {
    if ($LogFile) { Add-Content -LiteralPath $LogFile -Value ('{0:HH:mm:ss.fff} {1}' -f (Get-Date), $msg) -Encoding UTF8 }
}

function Invoke-Line([string]$line, [datetime]$now) {
    $stats.Lines++
    $r = ConvertFrom-LuxLine $line
    if ($null -eq $r) { return }
    if ($r.Status -ne $script:lastStatus) {
        # Sensor state transitions are always shown on a separate line and logged
        $t = $statusText[$r.Status]; if (-not $t) { $t = "Датчик: $($r.Status)" }
        Write-Log $t
        $script:lastStatus = $r.Status
    }
    if (-not $r.Ok) {
        $stats.Errors++
        Write-Status ("{0} - яркость не меняется" -f $r.Status)
        return
    }
    $stats.Readings++
    $v = Step-BrightnessController -Controller $controller -Lux $r.Lux -Now $now
    if ($null -ne $v) {
        & $backendObj.Set $v
        [void]$applied.Add($v)
        Write-FileLog ("{0} lx (сглаж. {1:0}) -> яркость {2}% (цель {3}%)" -f $r.Lux, $controller.SmoothLux, $v, $controller.Target)
    }
    Write-Status ("{0,6} lx  (сглаж. {1,6:0})  цель {2,3}%  экран {3,3}%" -f $r.Lux, $controller.SmoothLux, $controller.Target, $controller.Current)
}

function Get-Summary {
    [pscustomobject]@{
        Backend  = $backendObj.Name
        Lines    = $stats.Lines
        Readings = $stats.Readings
        Errors   = $stats.Errors
        Applied  = @($applied)
        Final    = $controller.Current
        Target   = $controller.Target
    }
}

# ---- Replay mode (tests / demo without the board) ----
if ($ReplayFile) {
    $t = Get-Date
    foreach ($line in Get-Content -LiteralPath $ReplayFile) {
        Invoke-Line $line $t
        $t = $t.AddMilliseconds($ReplayStepMs)
        if ($ReplayDelayMs -gt 0) { Start-Sleep -Milliseconds $ReplayDelayMs }
    }
    if (-not $Quiet) { Write-Host '' }
    $sum = Get-Summary
    Write-Log ("Прогон завершён: строк {0}, показаний {1}, ошибок датчика {2}, изменений яркости {3}, итог {4}%" -f
        $sum.Lines, $sum.Readings, $sum.Errors, $sum.Applied.Count, $sum.Final)
    if ($PassThru) { return $sum }
    return
}

# ---- Automatic SRAM load ----
# The board is plugged in (BL702 COM port present) but sends no LUX lines: after power-up it
# runs the Flash design, the light meter is SRAM-only. Load it via JTAG, at most once a minute.
$script:lastLoadAttempt = [datetime]::MinValue
function Invoke-AutoLoad {
    if (-not $settings.AutoLoadFirmware) { return $false }
    $boards = @(Get-BoardPorts)
    if ($boards.Count -eq 0) { return $false }
    if (((Get-Date) - $script:lastLoadAttempt).TotalSeconds -lt 60) { return $false }
    $script:lastLoadAttempt = Get-Date

    $fs = [string]$settings.Bitstream
    if (-not [System.IO.Path]::IsPathRooted($fs)) { $fs = Join-Path $here $fs }
    if (-not (Test-Path -LiteralPath $fs)) {
        Write-Log "Плата подключена, но показаний нет; файл прошивки не найден: $fs"
        return $false
    }
    if (-not (Find-GowinProgrammer $settings.Programmer)) {
        Write-Log 'Плата подключена, но показаний нет, а GOWIN Programmer не найден: загрузите прошивку вручную (см. LAPTOP_SETUP.md).'
        return $false
    }
    Write-Log ("Плата подключена ({0}), но измеритель не запущен (после включения стартует Flash). Загрузка прошивки в SRAM..." -f ($boards -join ', '))
    try {
        $r = Invoke-BitstreamLoad -Bitstream $fs -Target sram -Programmer $settings.Programmer
    } catch {
        # Known BL702 state: both cables reported with "USB location: 0" -> only a USB replug helps
        Write-Log "Загрузка не удалась: $($_.Exception.Message). Если повторяется - переподключите USB-кабель платы."
        return $false
    }
    if (-not $r.Success) { Write-Log "Загрузка не удалась: $($r.Summary)"; return $false }
    Write-Log "Прошивка загружена (JTAG location $($r.Location))."
    Start-Sleep -Seconds 1
    return $true
}

# ---- Live mode: find board -> read lines -> set brightness; reconnect on any error ----
$mutex = New-Object System.Threading.Mutex($false, 'Local\SipeedLuxAutoBrightness')
if (-not $mutex.WaitOne(0)) {
    Write-Host 'Автояркость уже запущена (возможно, в фоне через автозагрузку).' -ForegroundColor Yellow
    Write-Host 'Остановить фоновый экземпляр: Stop-AutoBrightness.bat'
    exit 1
}

Write-Log 'Автояркость запущена. Остановка: Ctrl+C или закрыть окно.'
try {
    while ($true) {
        Write-Status 'Поиск платы...'
        $p = Find-LightMeterPort -Preferred $settings.Port
        if (-not $p) {
            if (Invoke-AutoLoad) { continue }
            Write-Status 'Плата не найдена (подключите USB). Повтор через 3 с...'
            Start-Sleep -Seconds 3
            continue
        }
        $sp = New-Object System.IO.Ports.SerialPort $p, 115200, 'None', 8, 'One'
        $sp.ReadTimeout = 500
        $sp.NewLine = "`n"
        try {
            $sp.Open()
            Clear-SerialBacklog $sp   # drop minutes-old lines buffered by the board's USB bridge
            Write-Log "Плата подключена: $p"
            $lastData = Get-Date
            while ($true) {
                try {
                    $line = $sp.ReadLine()
                } catch [System.TimeoutException] {
                    if (((Get-Date) - $lastData).TotalSeconds -gt $settings.NoDataTimeoutSec) {
                        throw "нет данных $($settings.NoDataTimeoutSec) с"
                    }
                    continue
                }
                $lastData = Get-Date
                Invoke-Line $line $lastData
            }
        } catch {
            Write-Log "Связь с платой потеряна ($p): $($_.Exception.Message). Переподключение..."
        } finally {
            $sp.Dispose()
        }
        Start-Sleep -Seconds 2
    }
} finally {
    $mutex.ReleaseMutex()
    $mutex.Dispose()
    Write-Log 'Автояркость остановлена.'
}
