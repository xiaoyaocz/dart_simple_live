param(
    [Parameter(Mandatory = $true)][string]$ReleaseDirectory,
    [Parameter(Mandatory = $true)][string]$OutputFile
)
$ErrorActionPreference = 'Stop'
$release = (Resolve-Path -LiteralPath $ReleaseDirectory).Path
foreach ($required in @(
    'simple_live_app.exe',
    'flutter_windows.dll',
    'dart_quickjs.dll',
    'data\app.so',
    'data\flutter_assets\NativeAssetsManifest.json'
)) {
    if (-not (Test-Path -LiteralPath (Join-Path $release $required))) { throw "Missing release asset: $required" }
}
if (Test-Path -LiteralPath (Join-Path $release 'native_assets.json')) {
    throw 'Release directory contains stray test manifest native_assets.json; remove it and rerun Windows release build.'
}
$manifestPath = Join-Path $release 'data\flutter_assets\NativeAssetsManifest.json'
$manifestText = [IO.File]::ReadAllText($manifestPath, [Text.UTF8Encoding]::new($false))
$manifestJson = $manifestText | ConvertFrom-Json
$windowsAssets = $manifestJson.'native-assets'.'windows_x64'
$quickjsAsset = if ($null -ne $windowsAssets) { $windowsAssets.'package:dart_quickjs/src/quickjs_bindings.g.dart' } else { $null }
if ($null -eq $quickjsAsset -or $quickjsAsset.Count -ne 2 -or $quickjsAsset[0] -ne 'absolute' -or $quickjsAsset[1] -ne 'dart_quickjs.dll') {
    throw "Invalid NativeAssetsManifest.json for QuickJS: $manifestText"
}
$quickjsBytes = [IO.File]::ReadAllBytes((Join-Path $release 'dart_quickjs.dll'))
if ($quickjsBytes.Length -lt 256 -or $quickjsBytes[0] -ne 0x4D -or $quickjsBytes[1] -ne 0x5A) {
    throw 'Invalid dart_quickjs.dll: missing MZ header'
}
$peOffset = [BitConverter]::ToUInt32($quickjsBytes, 0x3C)
if ($peOffset + 24 -ge $quickjsBytes.Length -or
    $quickjsBytes[$peOffset] -ne 0x50 -or $quickjsBytes[$peOffset + 1] -ne 0x45 -or
    $quickjsBytes[$peOffset + 2] -ne 0 -or $quickjsBytes[$peOffset + 3] -ne 0) {
    throw 'Invalid dart_quickjs.dll: missing PE header'
}
$machine = [BitConverter]::ToUInt16($quickjsBytes, $peOffset + 4)
$sectionCount = [BitConverter]::ToUInt16($quickjsBytes, $peOffset + 6)
$optHeaderSize = [BitConverter]::ToUInt16($quickjsBytes, $peOffset + 20)
$optStart = $peOffset + 24
$peMagic = [BitConverter]::ToUInt16($quickjsBytes, $optStart)
if ($machine -ne 0x8664 -or $peMagic -ne 0x020B) {
    throw ('dart_quickjs.dll must be PE32+ x64 (machine=0x{0:X4}, magic=0x{1:X4})' -f $machine, $peMagic)
}
$exportRva = [BitConverter]::ToUInt32($quickjsBytes, $optStart + 112)
if ($exportRva -eq 0) { throw 'dart_quickjs.dll has no export table' }
$sectionTableStart = $optStart + $optHeaderSize
$resolveRva = {
    param([uint32]$rva)
    for ($s = 0; $s -lt $sectionCount; $s++) {
        $sec = $sectionTableStart + ($s * 40)
        $vSize = [BitConverter]::ToUInt32($quickjsBytes, $sec + 8)
        $vAddr = [BitConverter]::ToUInt32($quickjsBytes, $sec + 12)
        $rawSize = [BitConverter]::ToUInt32($quickjsBytes, $sec + 16)
        $rawPtr = [BitConverter]::ToUInt32($quickjsBytes, $sec + 20)
        $span = [Math]::Max($vSize, $rawSize)
        if ($rva -ge $vAddr -and $rva -lt ($vAddr + $span)) {
            return [int]($rawPtr + ($rva - $vAddr))
        }
    }
    return -1
}
$exportOff = & $resolveRva $exportRva
if ($exportOff -lt 0) { throw 'Failed to locate export table in dart_quickjs.dll' }
$nameCount = [BitConverter]::ToUInt32($quickjsBytes, $exportOff + 24)
$namesRva = [BitConverter]::ToUInt32($quickjsBytes, $exportOff + 32)
$namesOff = & $resolveRva $namesRva
if ($namesOff -lt 0) { throw 'Failed to locate export names in dart_quickjs.dll' }
$hasJsNewRuntime = $false
for ($i = 0; $i -lt $nameCount; $i++) {
    $entryRva = [BitConverter]::ToUInt32($quickjsBytes, $namesOff + ($i * 4))
    $entryOff = & $resolveRva $entryRva
    if ($entryOff -lt 0) { continue }
    $end = $entryOff
    while ($end -lt $quickjsBytes.Length -and $quickjsBytes[$end] -ne 0) { $end++ }
    $symbol = [Text.Encoding]::ASCII.GetString($quickjsBytes, $entryOff, $end - $entryOff)
    if ($symbol -eq 'JS_NewRuntime') { $hasJsNewRuntime = $true; break }
}
if (-not $hasJsNewRuntime) {
    throw 'dart_quickjs.dll does not export required symbol JS_NewRuntime'
}
# The app's pubspec is the sole source of installer metadata and UI version text.
$pubspec = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../../pubspec.yaml')).Path
$versionMatch = [regex]::Match([IO.File]::ReadAllText($pubspec), '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$')
if (-not $versionMatch.Success) { throw 'pubspec.yaml must contain a numeric version: major.minor.patch+build' }
$parts = @(1..4 | ForEach-Object { [int]::Parse($versionMatch.Groups[$_].Value) })
if (@($parts | Where-Object { $_ -gt 65535 }).Count -gt 0) { throw 'Windows assembly version components must not exceed 65535' }
$nameVersion = '{0}.{1}.{2}' -f $parts[0], $parts[1], $parts[2]
$fullVersion = '{0}.{1}.{2}.{3}' -f $parts[0], $parts[1], $parts[2], $parts[3]
$appVersion = $nameVersion + '+' + $parts[3]
$releaseVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $release 'simple_live_app.exe')).FileVersion
if ($releaseVersion -ne $appVersion) { throw "Stale Release payload: expected $appVersion from pubspec, found $releaseVersion. Rebuild Windows first." }
$output = [IO.Path]::GetFullPath($OutputFile)
if (Test-Path -LiteralPath $output) { throw "Output already exists: $output" }
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $output) | Out-Null
$versionSource = $output + '.version.cs'
$versionText = 'internal static class InstallerVersion { internal const string Name = "' + $nameVersion + '"; internal const string Full = "' + $fullVersion + '"; }'
[IO.File]::WriteAllText($versionSource + '.tmp', $versionText, [Text.UTF8Encoding]::new($false))
Move-Item -LiteralPath ($versionSource + '.tmp') -Destination $versionSource -Force
$payload = $output + '.payload.zip'
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($release, $payload)
$payloadHash = $output + '.payload.sha256'
(Get-FileHash -LiteralPath $payload -Algorithm SHA256).Hash | Set-Content -Encoding ascii -LiteralPath $payloadHash
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$icon = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../runner/resources/app_icon.ico')).Path
$manifest = Join-Path $PSScriptRoot 'SimpleLiveInstaller.manifest'
& $compiler /nologo /target:winexe /platform:x64 /codepage:65001 /optimize+ "/out:$output" "/win32icon:$icon" "/win32manifest:$manifest" "/resource:$icon,SimpleLive.Icon" "/resource:$payload,SimpleLive.Payload" "/resource:$payloadHash,SimpleLive.Payload.SHA256" /reference:System.IO.Compression.dll /reference:System.IO.Compression.FileSystem.dll /reference:System.Windows.Forms.dll /reference:System.Drawing.dll (Join-Path $PSScriptRoot 'SimpleLiveInstaller.cs') $versionSource
if ($LASTEXITCODE -ne 0) { throw "Installer compilation failed: $LASTEXITCODE" }
Get-FileHash -LiteralPath $output -Algorithm SHA256
