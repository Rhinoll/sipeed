param(
    [string]$Port = 'COM5',
    [int]$Baud = 115200,
    [int]$Seconds = 0   # 0 = until Ctrl+C
)
$ErrorActionPreference = 'Stop'
$sp = New-Object System.IO.Ports.SerialPort $Port, $Baud, 'None', 8, 'One'
$sp.ReadTimeout = 500
$sp.NewLine = "`n"
$sp.Open()
# The board's USB bridge (BL702) dumps a backlog of old lines a few ms AFTER the port opens
# (~5 KB). Drop it until the stream is live, otherwise you read data that is a minute old.
$sw = [System.Diagnostics.Stopwatch]::StartNew()
do {
    Start-Sleep -Milliseconds 150
    $n = $sp.BytesToRead
    $sp.DiscardInBuffer()
} while ($n -gt 120 -and $sw.ElapsedMilliseconds -lt 3000)
"Listening on $Port @ $Baud (Ctrl+C to stop)..."
$deadline = if ($Seconds -gt 0) { (Get-Date).AddSeconds($Seconds) } else { [datetime]::MaxValue }
try {
    while ((Get-Date) -lt $deadline) {
        try { $sp.ReadLine().TrimEnd("`r") } catch [System.TimeoutException] { }
    }
} finally {
    $sp.Close()
}
