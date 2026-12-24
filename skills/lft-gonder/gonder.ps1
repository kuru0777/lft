# Dosyaları LFT ile bir cihaza gönderir, ulaşana dek bekler. Kullanımı SKILL.md içinde.
param(
    [string]$To,
    [switch]$List,
    [string]$Check,
    [Parameter(Position = 0, ValueFromRemainingArguments)][string[]]$Paths
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false

$process = 'lft'
$port = 53421
$settings = "$env:APPDATA\LFT\LFT\shared_preferences.json"
# Komutu çalıştıran araçlar çoğunlukla iki dakikada keser; önce biz dönelim.
$patience = 90

function Stop-With([int]$Code, [string]$Message) { Write-Output $Message; exit $Code }

# LFT gidişatı bu dosyaya yazar.
function Get-ReportPath([string]$Id) { Join-Path ([IO.Path]::GetTempPath()) "lft-$Id.json" }

function Read-Report([string]$Path) {
    # Tam yazılırken okunursa yarım gelir; bir sonraki turda düzelir.
    try { return Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
}

function Wait-Result([string]$Id) {
    $path = Get-ReportPath $Id
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $report = $null
    $gone = 0
    while ($clock.Elapsed.TotalSeconds -lt $patience) {
        $latest = Read-Report $path
        if ($latest) { $report = $latest }
        $final = switch ($report.state) {
            'done' { 0, "Ulaştı: $($report.device)" }
            'notfound' { 3, "$($report.device) bulunamadı, gönderilmedi." }
            'declined' { 4, "$($report.device) kabul etmedi, dosya gitmedi." }
            'cancelled' { 4, 'Gönderim iptal edildi, dosya gitmedi.' }
            'failed' { 4, "Gönderilemedi: $($report.error)" }
        }
        if ($final) {
            Remove-Item -LiteralPath $path -ErrorAction SilentlyContinue
            Stop-With $final[0] $final[1]
        }
        if (-not $report -and $clock.Elapsed.TotalSeconds -gt 20) {
            Stop-With 6 'LFT ne yaptığını bildirmedi; sonucu bilinmiyor.'
        }
        if (Get-Process $process -ErrorAction SilentlyContinue) { $gone = 0 } else { $gone++ }
        if ($gone -gt 12) {
            Remove-Item -LiteralPath $path -ErrorAction SilentlyContinue
            Stop-With 4 'LFT kapandı, gönderim yarıda kaldı.'
        }
        Start-Sleep -Milliseconds 250
    }
    $progress = switch ($report.state) {
        'waiting' { "$($report.device) cihazında kabul edilmesi bekleniyor." }
        'active' { "$($report.device) cihazına gidiyor, yüzde $($report.percent)." }
        default { 'Cihaz aranıyor.' }
    }
    Stop-With 5 "$progress`nSonucu öğrenmek için: -Check $Id"
}

if ($Check) {
    if ($Check -notmatch '^[0-9a-f]{32}$') { Stop-With 1 'Gönderim numarası geçersiz.' }
    if (-not (Test-Path -LiteralPath (Get-ReportPath $Check))) { Stop-With 6 'Bu gönderimin kaydı yok; sonucu bilinmiyor.' }
    Wait-Result $Check
}

$program = Get-Process $process -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Path
if (-not $program) { $program = "$env:ProgramFiles\LFT\$process.exe" }
if (-not (Test-Path -LiteralPath $program) -or -not (Test-Path -LiteralPath $settings)) {
    Stop-With 1 'LFT bu bilgisayarda kurulu değil ya da hiç açılmamış.'
}

# 1.4'ten eski LFT sonucu bildirmez, tanımadığı seçeneği de yok sayar.
$version = [version]((Get-Item -LiteralPath $program).VersionInfo.FileVersion -replace '[^\d.].*$')
$reports = $version -ge [version]'1.4'

# Eski sürümlerde bu dosyada cihazın özel anahtarı da durur; yalnızca liste alınır.
$stored = (Get-Content -LiteralPath $settings -Raw -Encoding UTF8 | ConvertFrom-Json).'flutter.devices'
$devices = @()
if ($stored) { $devices = @($stored | ConvertFrom-Json | ForEach-Object { $_ }) }

# Cihaz şu an açık mı ve o adresteki gerçekten o mu?
function Test-Device($Device) {
    $reply = & curl.exe -s -k --noproxy '*' --max-time 3 -H 'x-lft: 1' "https://$($Device.address):$port/info"
    try { return ($reply | ConvertFrom-Json).id -eq $Device.id } catch { return $false }
}
function Format-Device($Device) { "$($Device.name) ($($Device.platform), $($Device.address))" }

if ($List) {
    if (-not $devices) { Stop-With 2 'LFT henüz hiçbir cihaz tanımıyor.' }
    foreach ($device in $devices) {
        $state = if (Test-Device $device) { 'açık' } else { 'ulaşılamıyor' }
        Write-Output "$(Format-Device $device): $state"
    }
    exit 0
}

if (-not $Paths) { Stop-With 1 'Gönderilecek dosya yazılmadı.' }
$files = foreach ($path in $Paths) {
    if (-not (Test-Path -LiteralPath $path)) { Stop-With 1 "Dosya yok: $path" }
    (Resolve-Path -LiteralPath $path).ProviderPath.TrimEnd('\')
}

$matching = @(switch -Regex ($To) {
    '^$' {
        $favorite = $devices | Where-Object affinity -gt 0 | Sort-Object affinity -Descending | Select-Object -First 1
        if ($favorite) { $favorite } else { $devices }
        break
    }
    '^(pc|bilgisayar|computer)$' { $devices | Where-Object platform -eq 'windows'; break }
    '^(telefon|tel|phone)$' { $devices | Where-Object platform -eq 'android'; break }
    default { $devices | Where-Object { $_.name.IndexOf($To, [StringComparison]::CurrentCultureIgnoreCase) -ge 0 } }
})
if ($matching.Count -eq 0) {
    Stop-With 2 ("Uygun cihaz yok. LFT'nin tanıdıkları:`n" + (($devices | ForEach-Object { Format-Device $_ }) -join "`n"))
}
# Adresi değişmiş olabilir; tek cihaz uyuyorsa LFT onu ağda kendisi arar.
$ready = @(if ($reports -and $matching.Count -eq 1) { $matching } else { $matching | Where-Object { Test-Device $_ } })
if ($ready.Count -eq 0) {
    Stop-With 3 ("Ulaşılamıyor, gönderilmedi: " + (($matching | ForEach-Object { Format-Device $_ }) -join ', '))
}
if ($ready.Count -gt 1) {
    Stop-With 2 ("Birden çok cihaz uyuyor:`n" + (($ready | ForEach-Object { Format-Device $_ }) -join "`n"))
}

$target = $ready[0]
if ($target.id -notmatch '^[0-9a-f]+$') { Stop-With 2 'Cihaz numarası geçersiz.' }
# Her yolun önünde hedef yazar; LFT hepsini tek aktarımda toplar.
$arguments = ($files | ForEach-Object { "--to=$($target.id) `"$_`"" }) -join ' '

$id = [guid]::NewGuid().ToString('N')
if ($reports) { $arguments += " --report=`"$(Get-ReportPath $id)`"" }

if ($env:LFT_DENEME) { Stop-With 0 "DENEME: $program $arguments" }
Start-Process -FilePath $program -ArgumentList $arguments
Write-Output "$($target.name) cihazına gönderiliyor:"
$files | ForEach-Object { Write-Output "  $_" }
if (-not $reports) { Stop-With 6 "LFT $version sonucu bildirmiyor; 1.4 ya da yenisi gerekir." }
Wait-Result $id
