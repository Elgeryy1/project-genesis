<#
.SYNOPSIS
  Carga breve en todos los núcleos y frecuencia efectiva de la CPU, para ver si
  un límite de potencia (G-Helper) se aplica de verdad en Windows (HW-2, R8).

.DESCRIPTION
  Project Genesis, 2026-12-05. Sirve para comparar con Windows nativo lo
  medido en Linux con RAPL (HW-2): en el G14 los límites SPL/SPPT/FPPT sí se
  cumplen si se escriben después de que el firmware aplique el modo.

  Lanza un bucle por procesador lógico durante -Segundos (por defecto 6), mide
  por CIM la frecuencia efectiva (Processor Frequency × % Processor
  Performance) y, si Windows los publica, los contadores «Energy Meter». Para
  los bucles al terminar, aunque se corte con Ctrl+C.

  Solo lee. No cambia ajustes de Windows ni de G-Helper: los límites los pone
  el propietario en G-Helper. Guarda una línea en resultados.csv junto al
  script, con la configuración de G-Helper relevante (modo y límites).

.PARAMETER Etiqueta
  Nombre de la pasada, por ejemplo «turbo-sin-limites» o «turbo-25-25-35».

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Measure-GenesisCpuLoad.ps1 -Etiqueta turbo-sin-limites
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9._-]{1,64}$')][string]$Etiqueta,
    [ValidateRange(3, 15)][int]$Segundos = 6
)
$ErrorActionPreference = 'Stop'
$aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$csv = Join-Path $aqui 'resultados.csv'

# Configuración de G-Helper (solo lectura): modo y claves de límites.
$gh = [ordered]@{}
$ghPath = Join-Path $env:APPDATA 'GHelper\config.json'
if (Test-Path $ghPath) {
    try {
        $cfg = Get-Content $ghPath -Raw | ConvertFrom-Json
        foreach ($p in $cfg.PSObject.Properties) {
            if ($p.Name -match '^(performance_mode|mode|limit_|fan_profile|auto_apply)') { $gh[$p.Name] = $p.Value }
        }
    } catch { $gh['error'] = "config.json ilegible" }
} else { $gh['error'] = 'sin config de G-Helper' }

# Clases CIM de rendimiento: sus nombres no se traducen (Get-Counter sí, en un
# Windows en español fallaría con rutas en inglés).
$claseCpu = 'Win32_PerfFormattedData_Counters_ProcessorInformation'
$claseEnergia = 'Win32_PerfFormattedData_Counters_EnergyMeter'
$hayEnergia = $true
try { $null = Get-CimInstance -ClassName $claseEnergia -ErrorAction Stop } catch { $hayEnergia = $false }

$mhz = @(); $w = @()
$cargas = @()
try {
    $n = [Environment]::ProcessorCount
    for ($i = 0; $i -lt $n; $i++) {
        $cargas += Start-Process -FilePath powershell.exe -WindowStyle Hidden -PassThru `
            -ArgumentList '-NoProfile', '-Command', 'while ($true) { }'
    }
    Start-Sleep -Milliseconds 800
    for ($s = 0; $s -lt $Segundos; $s++) {
        Start-Sleep -Seconds 1
        $c = Get-CimInstance -ClassName $claseCpu -Filter "Name='_Total'"
        $mhz += [double]$c.ProcessorFrequency * [double]$c.PercentProcessorPerformance / 100
        if ($hayEnergia) {
            $suma = (Get-CimInstance -ClassName $claseEnergia | Measure-Object -Property Power -Sum).Sum
            $w += [double]$suma / 1000
        }
    }
} finally {
    $cargas | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
}

$mhzMedia = [math]::Round(($mhz | Measure-Object -Average).Average)
$wMedia = $null
if ($w.Count -gt 0) { $wMedia = [math]::Round(($w | Measure-Object -Average).Average, 1) }

$fila = [pscustomobject]@{
    fecha        = (Get-Date).ToString('s')
    etiqueta     = $Etiqueta
    segundos     = $Segundos
    mhz_efectivo = $mhzMedia
    vatios_energy_meter = $wMedia
    ghelper      = ($gh | ConvertTo-Json -Compress)
}
$fila | Export-Csv -Path $csv -NoTypeInformation -Append -Encoding UTF8
$txtW = if ($null -ne $wMedia) { ", $wMedia W (Energy Meter)" } else { '' }
Write-Host ("{0}: {1} MHz de media con todos los núcleos{2}. Guardado en {3}" -f $Etiqueta, $mhzMedia, $txtW, $csv)
