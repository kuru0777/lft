# Paylas penceresi icin gereken paketi (lft.msix) ve sertifikasini (lft.cer) uretir.
#
# Windows boyle bir paketi yalnizca guvendigi bir imzayla kabul eder. Imza anahtari her
# derlemede yeniden uretilir ve imzadan hemen sonra silinir. Boylece kurulan bilgisayarda
# guvenilen sertifikayla sonradan baska bir sey imzalanamaz.
param([Parameter(Mandatory)][string]$Version, [Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$source = Join-Path (Split-Path $PSScriptRoot) 'windows\share'

$tools = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\makeappx.exe" |
    Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
if (-not $tools) { throw 'Windows SDK bulunamadi (makeappx.exe)' }

if (Test-Path $Out) { Remove-Item $Out -Recurse -Force }
$staging = Join-Path $Out 'paket'
New-Item -ItemType Directory $staging | Out-Null
# Simgeler pakette degil, manifestte yazdigi gibi kurulum klasorundeki share icindedir.
$manifest = [xml](Get-Content "$source\AppxManifest.xml" -Raw -Encoding UTF8)
$manifest.Package.Identity.Version = $Version
$manifest.Save("$staging\AppxManifest.xml")

$msix = Join-Path $Out 'lft.msix'
& $tools.FullName pack /o /nv /d $staging /p $msix | Out-Null
if ($LASTEXITCODE -ne 0) { throw "makeappx basarisiz ($LASTEXITCODE)" }
Remove-Item $staging -Recurse -Force

$key = [Security.Cryptography.RSA]::Create(3072)
$request = New-Object Security.Cryptography.X509Certificates.CertificateRequest(
    $manifest.Package.Identity.Publisher, $key,
    [Security.Cryptography.HashAlgorithmName]::SHA256,
    [Security.Cryptography.RSASignaturePadding]::Pkcs1)
$codeSigning = New-Object Security.Cryptography.OidCollection
[void]$codeSigning.Add((New-Object Security.Cryptography.Oid '1.3.6.1.5.5.7.3.3'))
foreach ($extension in @(
        (New-Object Security.Cryptography.X509Certificates.X509BasicConstraintsExtension($false, $false, 0, $true)),
        (New-Object Security.Cryptography.X509Certificates.X509KeyUsageExtension('DigitalSignature', $true)),
        (New-Object Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension($codeSigning, $true)))) {
    $request.CertificateExtensions.Add($extension)
}
$now = [DateTimeOffset]::Now
$certificate = $request.CreateSelfSigned($now.AddDays(-1), $now.AddYears(20))
[IO.File]::WriteAllBytes((Join-Path $Out 'lft.cer'), $certificate.Export('Cert'))

$pfx = [IO.Path]::GetTempFileName()
try {
    $password = [guid]::NewGuid().ToString('N')
    [IO.File]::WriteAllBytes($pfx, $certificate.Export('Pfx', $password))
    & (Join-Path $tools.DirectoryName 'signtool.exe') sign /q /fd SHA256 /f $pfx /p $password $msix
    if ($LASTEXITCODE -ne 0) { throw "signtool basarisiz ($LASTEXITCODE)" }
} finally {
    Remove-Item $pfx -Force
    $key.Dispose()
}
