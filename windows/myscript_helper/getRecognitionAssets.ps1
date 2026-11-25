# MyScript iink SDK'sının matematik tanıması için gereken conf/kaynak
# paketlerini indirir. MyScript'in resmi getRecognitionAssets.ps1'i
# "shell.application" COM nesnesiyle (Copyhere) zip açıyor -- bu yöntem
# ASENKRON/güvenilmez (bir sonraki zip'in indirilmesi öncekinin çıkarılması
# tam bitmeden başlayabiliyor), bu da ara sıra eksik/yarım dosyalarla
# sonuçlanan "Invalid Analyzer configuration" hatasına yol açtı (uçtan uca
# test ederek tespit edildi). Bunun yerine PowerShell'in yerleşik, SENKRON
# Expand-Archive komutu kullanılıyor.
#
# ÖNEMLİ: MyScript iink SDK'sında bağımsız bir "Math" OffscreenEditor part
# türü YOKTUR -- matematik blokları "Raw Content" part'ı içinde
# SetItemsType(..., "Math", true) ile işaretlenir (bkz. Program.cs'teki not).
# Yalnızca math+math2+raw-content paketleriyle denendiğinde motor "Invalid
# Analyzer configuration" hatası verdi -- Raw Content analiz motorunun tam
# konfigürasyon/kaynak setine (diagram/en_US paketleri dahil, bu içerik
# türleri kullanılmasa bile) ihtiyacı var. Bu yüzden resmi örneklerin
# indirdiği TAM seti indiriyoruz -- uçtan uca test edilerek çalıştığı
# doğrulanan tek konfigürasyon budur.
$ErrorActionPreference = "Stop"

$required = @(
  "$PSScriptRoot\recognition-assets\conf\diagram.conf",
  "$PSScriptRoot\recognition-assets\conf\raw-content.conf",
  "$PSScriptRoot\recognition-assets\conf\raw-content2.conf",
  "$PSScriptRoot\recognition-assets\conf\math.conf",
  "$PSScriptRoot\recognition-assets\conf\math2.conf",
  "$PSScriptRoot\recognition-assets\conf\en_US.conf",
  "$PSScriptRoot\recognition-assets\conf\mul_Latn.conf",
  "$PSScriptRoot\recognition-assets\resources\analyzer\ank-diagram.res",
  "$PSScriptRoot\recognition-assets\resources\analyzer\ank-raw-content.res",
  "$PSScriptRoot\recognition-assets\resources\document_layout\dl-raw-content.res",
  "$PSScriptRoot\recognition-assets\resources\en_US\en_US-ak-cur.res",
  "$PSScriptRoot\recognition-assets\resources\en_US\en_US-ak-superimposed.res",
  "$PSScriptRoot\recognition-assets\resources\en_US\en_US-lk-text.res",
  "$PSScriptRoot\recognition-assets\resources\handwriting_recognition\mul_Latn-text.res",
  "$PSScriptRoot\recognition-assets\resources\math\math-ak.res",
  "$PSScriptRoot\recognition-assets\resources\math\math-grm-standard.res",
  "$PSScriptRoot\recognition-assets\resources\math\math-sr.res",
  "$PSScriptRoot\recognition-assets\resources\shape\shk-diagram.res"
)

$missing = $required | Where-Object { -not (Test-Path $_) }
if ($missing.Count -eq 0) {
  Write-Host "[myscript_helper] Recognition assets already present, skipping download."
  exit 0
}

if (Test-Path "$PSScriptRoot\recognition-assets") {
  Remove-Item "$PSScriptRoot\recognition-assets" -Recurse -Force
}
New-Item -ItemType Directory -Force -Path "$PSScriptRoot\recognition-assets" | Out-Null

$zips = @(
  "myscript-iink-recognition-math.zip",
  "myscript-iink-recognition-math2.zip",
  "myscript-iink-recognition-diagram.zip",
  "myscript-iink-recognition-raw-content.zip",
  "myscript-iink-recognition-raw-content2.zip",
  "myscript-iink-recognition-text-en_US.zip",
  "myscript-iink-handwriting-recognition.zip"
)

foreach ($zipName in $zips) {
  $url = "https://download.myscript.com/iink/recognitionAssets_iink_4.5/$zipName"
  $file = "$PSScriptRoot\$zipName"
  Write-Host "[myscript_helper] Downloading $url"
  (New-Object System.Net.WebClient).DownloadFile($url, $file)
  # -Force: birden fazla zip'in ortak alt klasörlere (conf/, resources/)
  # yazması normaldir; Expand-Archive senkron çalıştığı için -- COM
  # Copyhere'in aksine -- bu satır tamamlanmadan bir sonraki indirme
  # başlamaz.
  Expand-Archive -Path $file -DestinationPath $PSScriptRoot -Force
  Remove-Item $file
}

Write-Host "[myscript_helper] Recognition assets ready."
