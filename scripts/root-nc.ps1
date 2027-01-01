# Minimal interactive TCP client for the rootd daemon (127.0.0.1:1337).
# Usage: powershell -File root-nc.ps1 <host> <port>
param([string]$Host_ = "127.0.0.1", [int]$Port = 1337)
try {
    $client = New-Object System.Net.Sockets.TcpClient
    $client.Connect($Host_, $Port)
} catch {
    Write-Host "[!] Could not connect to $Host_`:$Port - is the daemon running and adb-forwarded?" -ForegroundColor Red
    exit 1
}
$stream = $client.GetStream()
$writer = New-Object System.IO.StreamWriter($stream)
$writer.AutoFlush = $true
Write-Host "[*] Connected to root daemon $Host_`:$Port. Type commands; 'exit' to quit." -ForegroundColor Green

# background reader: pump socket -> console
$reader = New-Object System.IO.StreamReader($stream)
$job = Start-Job -ScriptBlock { param($s) } -ArgumentList $null  # placeholder (kept simple below)
Remove-Job $job -Force

# simple synchronous loop
while ($client.Connected) {
    # drain any available output first
    Start-Sleep -Milliseconds 120
    while ($stream.DataAvailable) {
        $buf = New-Object byte[] 4096
        $n = $stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { break }
        [Console]::Out.Write([System.Text.Encoding]::UTF8.GetString($buf, 0, $n))
    }
    $line = Read-Host
    if ($line -eq "exit") { try { $writer.WriteLine("exit") } catch {}; break }
    try { $writer.WriteLine($line) } catch { break }
}
$client.Close()
Write-Host "`n[*] Disconnected." -ForegroundColor Yellow
