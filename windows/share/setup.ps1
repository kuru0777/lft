# LFT'yi Windows'un Paylas penceresine ekler ya da oradan kaldirir. Kurulum calistirir:
#   -Trust     paketi imzalayan sertifikayi bu bilgisayarda guvenilir sayar (yonetici)
#   -Register  paketi, calistiran kullaniciya kaydeder
#   -Remove    paketi butun kullanicilardan, sertifikayi bilgisayardan siler (yonetici)
param([switch]$Trust, [switch]$Register, [switch]$Remove)
# Yonetici olarak calisirken kullanicinin kendi klasorundeki moduller yuklenmesin.
$env:PSModulePath = "$PSHOME\Modules"
$ErrorActionPreference = 'Stop'
$name = 'app.lft'
$subject = 'CN=LFT, OU=app.lft'
$store = 'Cert:\LocalMachine\TrustedPeople'

function Remove-OurCertificates {
    Get-ChildItem $store | Where-Object Subject -eq $subject | Remove-Item
}

try {
    if ($Trust) {
        # Her surum kendi sertifikasiyla gelir; eskisine artik gerek yok.
        Remove-OurCertificates
        Import-Certificate -FilePath "$PSScriptRoot\lft.cer" -CertStoreLocation $store | Out-Null
    }
    if ($Register) {
        # Ayni surum yeniden kurulurken icerigi farkli paket reddedilir.
        Get-AppxPackage $name | Remove-AppxPackage
        Add-AppxPackage -Path "$PSScriptRoot\lft.msix" -ExternalLocation (Split-Path $PSScriptRoot)
    }
    if ($Remove) {
        Get-AppxPackage $name -AllUsers | Remove-AppxPackage -AllUsers
        Remove-OurCertificates
    }
} catch {
    "$(Get-Date -Format s) $($PSBoundParameters.Keys) $_" | Out-File "$env:TEMP\LFT-Paylas.log" -Append -Encoding utf8
    exit 1
}
