param(
    [Parameter(Mandatory = $true)]
    [string]$Destination
)

$ErrorActionPreference = 'Stop'
$expectedBytes = 367001600
$devices = pnputil /enum-devices /connected | Out-String
$volumes = @([IO.DriveInfo]::GetDrives() | Where-Object {
    $_.IsReady -and $_.DriveFormat -eq 'FAT32' -and $_.VolumeLabel -eq 'Kindle'
})
if ($devices -notmatch 'USB\\(?:VID_0525&PID_A4A5|VID_1949&PID_0004)' -or $volumes.Count -ne 1) {
    throw 'Expected one Kindle FAT32 USB volume.'
}
$source = Join-Path $volumes[0].RootDirectory.FullName 'KindleCustom\Recovery'
$remote = Join-Path $source 'MAIN.BIN'
$stamp = Get-Content -Raw -LiteralPath (Join-Path $source 'MAIN.SHA256')
if ($stamp -notmatch '^(?<Hash>[a-fA-F0-9]{64})  MAIN\.BIN\s*$' -or
    (Get-Item -LiteralPath $remote).Length -ne $expectedBytes) {
    throw 'The Kindle backup has an unexpected checksum record or image length.'
}
$expectedHash = $Matches.Hash

$folder = (Resolve-Path -LiteralPath $Destination).Path
$image = Join-Path $folder 'MAIN.BIN'
$manifest = Join-Path $folder 'main-sha256.txt'
if ([IO.File]::Exists($image) -or [IO.File]::Exists($manifest)) {
    throw 'A main-partition backup already exists in the destination.'
}
$pending = Join-Path $folder ('main-' + [Guid]::NewGuid().ToString('N') + '.pending')
[IO.File]::Copy($remote, $pending, $false)
if ((Get-FileHash -LiteralPath $pending -Algorithm SHA256).Hash -ne $expectedHash) {
    throw 'The locally saved image did not match the checksum computed on the Kindle.'
}
[IO.File]::Move($pending, $image)
[IO.File]::WriteAllText($manifest, "$($expectedHash.ToLowerInvariant())  MAIN.BIN`n", [Text.Encoding]::ASCII)
"Verified $expectedBytes bytes at $image"
