# Windows kurulumunu ve Android APK'sini derleyip dist klasorune koyar.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)

function Invoke-Step([string]$Name, [scriptblock]$Command, [int]$Tries = 1) {
    for ($try = 1; $try -le $Tries; $try++) {
        Write-Host "== $Name"
        & $Command
        if ($LASTEXITCODE -eq 0) { return }
        if ($try -lt $Tries) { Start-Sleep -Seconds 2 }
    }
    throw "$Name basarisiz ($LASTEXITCODE)"
}

$iscc = @(
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 bulunamadi: https://jrsoftware.org/isdl.php' }

$crt = Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\*\VC\Redist\MSVC\14.*\x64\Microsoft.VC143.CRT",
    "$env:ProgramFiles\Microsoft Visual Studio\2022\*\VC\Redist\MSVC\14.*\x64\Microsoft.VC143.CRT" `
    -Directory -ErrorAction SilentlyContinue | Sort-Object { [version]$_.Parent.Parent.Name } | Select-Object -Last 1
if (-not $crt) { throw 'Visual C++ calisma zamani dosyalari bulunamadi' }

Invoke-Step 'Windows' { flutter build windows --release }
# Flutter, Windows'ta simge yazi tipini kucultmez (1,6 MB, kullanilan birkac KB). Ayni kod icin kucultulmusu
# ayrica uretilir. APK'ninki alinmaz: yalnizca Windows'ta cikan bir simge onda eksik olabilir.
Invoke-Step 'Simgeler' {
    # Tirnaksiz yazilirsa PowerShell noktadan ikiye boler.
    flutter assemble --output=build\simgeler -dTargetPlatform=windows-x64 '-dTargetFile=lib\main.dart' `
        -dBuildMode=release -dTreeShakeIcons=true copy_flutter_bundle
}
Copy-Item build\simgeler\fonts\MaterialIcons-Regular.otf build\windows\x64\runner\Release\data\flutter_assets\fonts -Force
$version = (Get-Item build\windows\x64\runner\Release\lft.exe).VersionInfo
& tool\share_package.ps1 -Out build\share -Version ('{0}.{1}.{2}.{3}' -f $version.FileMajorPart,
    $version.FileMinorPart, $version.FileBuildPart, $version.FilePrivatePart)
# Virus tarayici yeni yazilan dosyayi bir an kilitleyebiliyor; o zaman yeniden denenir.
Invoke-Step 'Kurulum' { & $iscc /Q "/DVCRedist=$($crt.FullName)" windows\installer\lft.iss } -Tries 4
Invoke-Step 'Android' { flutter build apk --release --target-platform android-arm64 }
Copy-Item build\app\outputs\flutter-apk\app-release.apk dist\LFT.apk -Force
if (-not (Test-Path android\key.properties)) {
    Write-Warning 'android\key.properties yok: APK hata ayiklama anahtariyla imzalandi, yayinlama.'
}
Get-ChildItem dist | Select-Object Name, @{ n = 'MB'; e = { [math]::Round($_.Length / 1MB, 1) } }
