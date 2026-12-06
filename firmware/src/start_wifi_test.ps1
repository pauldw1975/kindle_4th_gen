# Run with Windows PowerShell 5.1 for its WinRT projection.
param(
    [Parameter(Mandatory = $true)] [string] $BuildDirectory,
    [Parameter(Mandatory = $true)] [string] $ZipCode,
    [Parameter(Mandatory = $true)] [string] $BaseArchive,
    [Parameter(Mandatory = $true)] [string] $BaseSha256
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and
    $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1

function Wait-WinRt($Operation, [Type] $ResultType) {
    $task = $asTask.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    $task.GetAwaiter().GetResult()
}

$network = [Windows.Networking.Connectivity.NetworkInformation,Windows.Networking.Connectivity,ContentType=WindowsRuntime]
$managerType = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime]
$configType = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringSessionAccessPointConfiguration,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime]
$resultType = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult,Windows.Networking.NetworkOperators,ContentType=WindowsRuntime]
$profile = $network::GetInternetConnectionProfile()
if (-not $profile) { throw 'No active Windows internet connection profile.' }
$manager = $managerType::CreateFromConnectionProfile($profile)
if ($manager.TetheringOperationalState -ne 'Off') { throw 'The hotspot is already active.' }

$config = $configType::new()
$config.Ssid = 'Kindle-Test-' + [Guid]::NewGuid().ToString('N').Substring(0, 8)
$config.Passphrase = [Guid]::NewGuid().ToString('N')
$config.Band = 'TwoPointFourGigahertz'
$config.AuthenticationKind = 'Wpa2'
$config.PerformancePriority = 'TetheringOverStation'

$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$py = (python -B -c 'import sys; print(sys.executable)').Trim()
$started = $false
$server = $null
try {
    $result = Wait-WinRt ($manager.StartTetheringAsync($config)) $resultType
    if ($result.Status -ne 'Success') { throw "Hotspot startup returned $($result.Status)." }
    $started = $true
    Write-Output 'A temporary 2.4 GHz WPA2 test hotspot is active.'

    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    do {
        $address = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -eq '192.168.137.1' -and $_.AddressState -eq 'Preferred' } |
            Select-Object -First 1 -ExpandProperty IPAddress
        $bindReady = $false
        if ($address) {
            $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Parse($address), 0)
            try {
                $listener.Start()
                $bindReady = $true
            } catch [System.Net.Sockets.SocketException] {
                $bindReady = $false
            } finally {
                $listener.Stop()
            }
        }
        if (-not $bindReady) { Start-Sleep -Milliseconds 500 }
    } until ($bindReady -or [DateTime]::UtcNow -ge $deadline)
    if (-not $bindReady) { throw 'The hotspot IPv4 gateway did not become available for the server.' }

    $archive = Join-Path $BuildDirectory 'share/stock-wifi-weather.cpio.gz'
    $reference = Join-Path $BuildDirectory 'wifi-reference-rootfs.img'
    @{ ssid = $config.Ssid; passphrase = $config.Passphrase } | ConvertTo-Json -Compress |
        & $py -B (Join-Path $PSScriptRoot 'build_wifi_probe.py') --base $BaseArchive --base-sha256 $BaseSha256 --host $address --reference $reference --output $archive
    if ($LASTEXITCODE -ne 0) { throw 'The Wi-Fi probe build failed.' }

    $env:PYTHONPATH = Join-Path $BuildDirectory 'wifi-host-deps'
    $outLog = Join-Path $BuildDirectory 'stock-wifi-server-out.log'
    $errLog = Join-Path $BuildDirectory 'stock-wifi-server-err.log'
    $server = Start-Process -FilePath $py -ArgumentList @(
        '-u', '-B', 'apps/weather/src/serve_wifi_forecast.py', '--bind', $address, '--zip', $ZipCode, '--verify-refresh'
    ) -WorkingDirectory $repo -WindowStyle Hidden -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog

    $deadline = [DateTime]::UtcNow.AddSeconds(25)
    do {
        if ($server.HasExited) { throw 'The weather server exited during startup.' }
        $ready = Select-String -LiteralPath $outLog -Pattern 'Weather card ready' -Quiet
        if (-not $ready) { Start-Sleep -Milliseconds 500 }
    } until ($ready -or [DateTime]::UtcNow -ge $deadline)
    if (-not $ready) { throw 'The weather server did not become ready.' }

    $response = Invoke-WebRequest -Uri "http://$address`:8765/card.gray" -UseBasicParsing -TimeoutSec 5
    if ($response.StatusCode -ne 200 -or $response.RawContentLength -ne 480000) {
        throw 'The weather server failed the grayscale payload check.'
    }
    Write-Output "The $($response.RawContentLength)-byte weather card is available. Server PID $($server.Id)."
} catch {
    if ($server -and -not $server.HasExited) { $server.Kill() }
    if ($started) { $null = Wait-WinRt ($manager.StopTetheringAsync()) $resultType }
    throw
}
