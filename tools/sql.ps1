# Kopierar en SQL-fil till urklipp (med rätt teckenkodning, så att å/ä/ö blir rätt).
# Listan är först migreringarna (supabase\migrations), sedan flyttfilerna (supabase\flytt).
#   .\tools\sql.ps1                 visar listan och frågar vilken
#   .\tools\sql.ps1 inbjudningar    kopierar filen vars namn innehåller "inbjudningar" (om det bara finns en)
#   .\tools\sql.ps1 3               kopierar fil nummer 3 i listan
#   .\tools\sql.ps1 -List           bara listan
#   .\tools\sql.ps1 -Latest         kopierar den sista migreringen
# Klistra sedan in i Supabase, SQL Editor, och kör. Kör aldrig "supabase db push" mot det delade projektet.
# Filerna innehåller inga hemligheter. Dataexporten (flytt.json) hör inte till dem och ska aldrig in i git.
param(
  [string]$Which,
  [switch]$List,
  [switch]$Latest
)

$root = Split-Path -Parent $PSScriptRoot
$migs = @(Get-ChildItem -Path (Join-Path $root "supabase\migrations") -Filter *.sql -ErrorAction SilentlyContinue | Sort-Object Name)
$flytt = @(Get-ChildItem -Path (Join-Path $root "supabase\flytt") -Filter *.sql -ErrorAction SilentlyContinue | Sort-Object Name)
$files = @($migs) + @($flytt)
if ($files.Count -eq 0) { Write-Host "Inga SQL-filer hittades under $root\supabase" -ForegroundColor Red; exit 1 }

function Show-List {
  for ($i = 0; $i -lt $files.Count; $i++) {
    $kind = if ($i -lt $migs.Count) { "migrering" } else { "flytt    " }
    Write-Host ("{0,3}) {1}  {2}" -f ($i + 1), $kind, $files[$i].Name)
  }
}

if ($List) { Show-List; exit 0 }

$chosen = $null
if ($Latest) {
  if ($migs.Count -eq 0) { Write-Host "Inga migreringar." -ForegroundColor Red; exit 1 }
  $chosen = $migs[-1]
} else {
  if (-not $Which) {
    Show-List
    $Which = Read-Host "Nummer eller del av namnet"
  }
  if ($Which -match '^\d+$' -and [int]$Which -ge 1 -and [int]$Which -le $files.Count) {
    $chosen = $files[[int]$Which - 1]
  } else {
    $hits = @($files | Where-Object { $_.Name -like "*$Which*" })
    if ($hits.Count -eq 1) { $chosen = $hits[0] }
    elseif ($hits.Count -gt 1) {
      Write-Host "Flera filer matchar '$Which', var mer specifik eller välj nummer:" -ForegroundColor Yellow
      $hits | ForEach-Object { Write-Host ("  {0}" -f $_.Name) }
      exit 1
    } else {
      Write-Host "Ingen fil matchar '$Which'." -ForegroundColor Red
      exit 1
    }
  }
}

Get-Content -Raw -Encoding UTF8 -LiteralPath $chosen.FullName | Set-Clipboard
Write-Host "Kopierat till urklipp: $($chosen.Name)" -ForegroundColor Green
if ($chosen.Name -like "2_importera*") {
  Write-Host "Byt KLISTRA_IN_JSON_HÄR mot JSON-värdet från steg 1 innan du kör." -ForegroundColor Yellow
} else {
  Write-Host "Klistra in i Supabase, SQL Editor, och kör."
}
