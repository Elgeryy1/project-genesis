<#
.SYNOPSIS
  Registro de SOLO LECTURA del consumo real de la batería en Windows nativo
  (experimento BASE-1 de docs/TEST_PLAN.md, Project Genesis).

.DESCRIPTION
  Cada N segundos lee de WMI (root\wmi) BatteryStatus (DischargeRate en mW,
  RemainingCapacity, Voltage, PowerOnline), BatteryFullChargedCapacity y
  BatteryStaticData.DesignedCapacity, y escribe una fila en un CSV con marca de
  tiempo. Al terminar (por duración o con Ctrl+C) escribe un resumen JSON con los
  W medios, la mediana, el mínimo, el máximo, los minutos, los Wh consumidos
  (integrando la potencia en el tiempo) y las horas estimadas con la capacidad
  completa medida.

  No cambia ninguna configuración: no toca el plan de energía, el modo de
  energía, el brillo, la frecuencia de refresco ni el límite de carga. Solo lee
  WMI y, con -IncludePowerPlan, el registro. Solo escribe el CSV y el JSON en
  -OutDir.

  Con el cargador conectado la medida NO es válida: DischargeRate vale 0 o no
  representa el consumo. El script avisa, sigue registrando y marca el resumen
  como no válido.

.PARAMETER Scenario
  Etiqueta del escenario, p. ej. "reposo-eco-60hz". Solo letras, números, punto,
  guion y guion bajo (se usa en el nombre de los ficheros).

.PARAMETER IntervalSeconds
  Segundos entre muestras. Por defecto 5, como pide BASE-1.

.PARAMETER DurationSeconds
  Duración de la medida en segundos. 0 (por defecto) = hasta pulsar Ctrl+C.

.PARAMETER OutDir
  Carpeta de salida. Por defecto, la carpeta actual. Se crean
  battery-<escenario>-<fecha>.csv y battery-<escenario>-<fecha>.summary.json.

.PARAMETER IncludePowerPlan
  Registra en cada muestra el plan de energía activo (powercfg /getactivescheme,
  solo consulta) y el modo de energía de Windows que se aplica con batería
  (ActiveOverlayDcPowerScheme, lectura del registro).

.PARAMETER IncludeRefreshRate
  Registra en cada muestra la frecuencia de refresco actual (Win32_VideoController).

.EXAMPLE
  pwsh -NoProfile -File Measure-GenesisBattery.ps1 -Scenario reposo-eco-60hz -DurationSeconds 1800 -OutDir ..\..\..\benchmarks\results\2026-12-05-BASE-1

.EXAMPLE
  pwsh -NoProfile -File Measure-GenesisBattery.ps1 -Scenario video-standard-120hz -IncludePowerPlan -IncludeRefreshRate
  (hasta Ctrl+C)
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[\p{L}\p{N}._-]+$')]
    [string]$Scenario,

    [ValidateRange(1, 3600)]
    [int]$IntervalSeconds = 5,

    [ValidateRange(0, 604800)]
    [int]$DurationSeconds = 0,

    [string]$OutDir = '.',

    [switch]$IncludePowerPlan,

    [switch]$IncludeRefreshRate
)

$ErrorActionPreference = 'Stop'
$Script:Version = '0.1.0'
$Script:StaticDataError = $null
$inv = [Globalization.CultureInfo]::InvariantCulture

# Valores por encima de 1 kW no son una descarga real (lectura corrupta o sin signo).
$MaxPlausibleMilliwatts = 1000000

# Modos de energía de Windows (superposición del plan): GUID conocido -> nombre.
$PowerModeNames = @{
    '961cc777-2547-4f9d-8174-7d86181b8a7a' = 'mejor eficiencia energética'
    '00000000-0000-0000-0000-000000000000' = 'equilibrado'
    'ded574b5-45a0-4f42-8737-46345c09c238' = 'mejor rendimiento'
}

function Format-Number {
    param($Value, [int]$Decimals = 3)
    if ($null -eq $Value) { return '' }
    return ([double]$Value).ToString("F$Decimals", $inv)
}

function ConvertTo-CsvField {
    param($Value)
    if ($null -eq $Value) { return '' }
    $s = [string]$Value
    if ($s -match '[",\r\n]') { return '"' + ($s -replace '"', '""') + '"' }
    return $s
}

function Get-BatteryReading {
    # Suma las baterías presentes (el G14 tiene una). Devuelve $null si no hay batería.
    $status = @(Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus -ErrorAction Stop)
    if ($status.Count -eq 0) { return $null }
    $full = @(); $static = @()
    try { $full = @(Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction Stop) } catch { }
    try { $static = @(Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -ErrorAction Stop) } catch {
        # En algunos equipos falla sin privilegios de administrador.
        if (-not $Script:StaticDataError) { $Script:StaticDataError = $_.Exception.Message }
    }

    $discharge = [int64]0; $charge = [int64]0; $remaining = [int64]0; $voltage = $null
    $online = $false; $charging = $false; $discharging = $false; $implausible = $false
    foreach ($b in $status) {
        $d = [int64]$b.DischargeRate
        if ($d -gt $MaxPlausibleMilliwatts) { $implausible = $true } else { $discharge += $d }
        $charge += [int64]$b.ChargeRate
        $remaining += [int64]$b.RemainingCapacity
        if ($null -eq $voltage -and $b.Voltage) { $voltage = [int64]$b.Voltage }
        if ($b.PowerOnline) { $online = $true }
        if ($b.Charging) { $charging = $true }
        if ($b.Discharging) { $discharging = $true }
    }
    $fullSum = $null
    if ($full.Count -gt 0) { $fullSum = [int64](($full | Measure-Object -Property FullChargedCapacity -Sum).Sum) }
    $designSum = $null
    if ($static.Count -gt 0) { $designSum = [int64](($static | Measure-Object -Property DesignedCapacity -Sum).Sum) }

    [pscustomobject]@{
        PowerOnline              = $online
        Charging                 = $charging
        Discharging              = $discharging
        DischargeRateMilliwatts  = $discharge
        ImplausibleRate          = $implausible
        ChargeRateMilliwatts     = $charge
        RemainingMilliwattHours  = $remaining
        VoltageMillivolts        = $voltage
        FullChargedMilliwattHours = $fullSum
        DesignedMilliwattHours   = $designSum
    }
}

function Get-PowerContext {
    $plan = $null; $mode = $null
    # powercfg /getactivescheme solo consulta y no necesita administrador
    # (Win32_PowerPlan sí lo pide en algunos equipos).
    try {
        $txt = (& powercfg.exe /getactivescheme 2>$null | Out-String).Trim()
        if ($txt -match '\(([^)]*)\)\s*$') { $plan = $Matches[1] }
        elseif ($txt -match '[0-9a-fA-F-]{36}') { $plan = "guid:$($Matches[0])" }
    } catch { }
    if (-not $plan) {
        try {
            $p = Get-CimInstance -Namespace root\cimv2\power -ClassName Win32_PowerPlan -Filter 'IsActive = TRUE' -ErrorAction Stop | Select-Object -First 1
            if ($p) { $plan = $p.ElementName }
        } catch { $plan = 'no disponible' }
    }
    try {
        $k = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes' -ErrorAction Stop
        # Con batería manda la superposición de CC (DC).
        $g = [string]$k.ActiveOverlayDcPowerScheme
        if ($g) {
            $g = $g.ToLowerInvariant()
            $mode = $(if ($PowerModeNames.ContainsKey($g)) { $PowerModeNames[$g] } else { "guid:$g" })
        }
    } catch { $mode = 'no disponible' }
    [pscustomobject]@{ Plan = $plan; Mode = $mode }
}

function Get-RefreshText {
    try {
        $rates = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object { $_.CurrentRefreshRate } | ForEach-Object { [int]$_.CurrentRefreshRate })
        return ($rates -join '/')
    } catch { return 'no disponible' }
}

function Get-Median {
    param([double[]]$Values)
    if (-not $Values -or $Values.Count -eq 0) { return $null }
    $s = $Values | Sort-Object
    $n = $s.Count
    if ($n % 2 -eq 1) { return [double]$s[($n - 1) / 2] }
    return ([double]$s[$n / 2 - 1] + [double]$s[$n / 2]) / 2
}

# Estadísticas de una lista de muestras {Elapsed (s), Watts, Valid}.
# W medios, mediana, mín y máx de las muestras válidas, y Wh por integración con
# trapecios entre muestras consecutivas válidas.
function Get-BatteryStats {
    param([object[]]$Samples)
    $valid = @($Samples | Where-Object { $_.Valid })
    $w = [double[]]@($valid | ForEach-Object { [double]$_.Watts })
    $wh = 0.0; $integratedSeconds = 0.0
    for ($i = 1; $i -lt $Samples.Count; $i++) {
        $a = $Samples[$i - 1]; $b = $Samples[$i]
        if ($a.Valid -and $b.Valid) {
            $dt = $b.Elapsed - $a.Elapsed
            $wh += ($a.Watts + $b.Watts) / 2.0 * $dt / 3600.0
            $integratedSeconds += $dt
        }
    }
    $mean = $null; $median = $null; $min = $null; $max = $null
    if ($w.Count -gt 0) {
        $m = $w | Measure-Object -Average -Minimum -Maximum
        $mean = [double]$m.Average; $min = [double]$m.Minimum; $max = [double]$m.Maximum
        $median = Get-Median $w
    }
    [pscustomobject]@{
        ValidCount = $w.Count; Mean = $mean; Median = $median; Min = $min; Max = $max
        WattHours = $wh; IntegratedSeconds = $integratedSeconds
    }
}

# --- Preparación --------------------------------------------------------------
$first = Get-BatteryReading
if ($null -eq $first) {
    Write-Error 'No hay ninguna batería en WMI (root\wmi BatteryStatus). Nada que medir.'
    exit 1
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$outFull = (Resolve-Path -LiteralPath $OutDir).Path
$stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
$base = "battery-$Scenario-$stamp"
$csvPath = Join-Path $outFull "$base.csv"
$jsonPath = Join-Path $outFull "$base.summary.json"

$columns = @('marca_tiempo', 'segundos', 'escenario', 'cargador_conectado', 'cargando', 'descargando',
    'descarga_mW', 'descarga_W', 'carga_mW', 'capacidad_restante_mWh', 'tension_mV',
    'capacidad_completa_mWh', 'capacidad_diseno_mWh', 'plan_energia', 'modo_energia', 'refresco_Hz')
$writer = New-Object System.IO.StreamWriter($csvPath, $false, (New-Object System.Text.UTF8Encoding($false)))
$writer.WriteLine(($columns -join ','))
$writer.Flush()

if ($first.PowerOnline) {
    Write-Warning 'El cargador está conectado: DischargeRate no mide el consumo y la medida NO es válida para BASE-1. Desconéctalo y repite.'
}
$limitText = $(if ($DurationSeconds -gt 0) { "$DurationSeconds s" } else { 'hasta Ctrl+C' })
Write-Host "Midiendo '$Scenario' cada $IntervalSeconds s ($limitText). CSV: $csvPath"

$samples = New-Object System.Collections.Generic.List[object]
$warnings = New-Object System.Collections.Generic.List[string]
$plansSeen = @{}; $modesSeen = @{}; $ratesSeen = @{}
$startTime = Get-Date
$clock = [Diagnostics.Stopwatch]::StartNew()
$lastOnline = [bool]$first.PowerOnline
$readErrors = 0

# --- Bucle de medida ----------------------------------------------------------
try {
    $k = 0
    while ($true) {
        $target = [int64]$k * $IntervalSeconds * 1000
        if ($DurationSeconds -gt 0 -and $target -gt [int64]$DurationSeconds * 1000) { break }
        $wait = $target - $clock.ElapsedMilliseconds
        if ($wait -gt 0) { Start-Sleep -Milliseconds $wait }

        $now = Get-Date
        $elapsed = $clock.Elapsed.TotalSeconds
        try {
            $r = Get-BatteryReading
        } catch {
            $readErrors++
            if ($readErrors -le 3) { $warnings.Add("Lectura WMI fallida a los $([math]::Round($elapsed, 1)) s: $($_.Exception.Message)") }
            $k++
            continue
        }
        if ($null -eq $r) { $k++; continue }

        $ctx = $null; $refresh = $null
        if ($IncludePowerPlan) { $ctx = Get-PowerContext; $plansSeen[[string]$ctx.Plan] = $true; $modesSeen[[string]$ctx.Mode] = $true }
        if ($IncludeRefreshRate) { $refresh = Get-RefreshText; $ratesSeen[[string]$refresh] = $true }

        if ($r.PowerOnline -ne $lastOnline) {
            if ($r.PowerOnline) {
                Write-Warning "Cargador conectado a los $([math]::Round($elapsed, 1)) s: las muestras con cargador no cuentan."
                $warnings.Add("Cargador conectado a los $([math]::Round($elapsed, 1)) s.")
            } else {
                $warnings.Add("Cargador desconectado a los $([math]::Round($elapsed, 1)) s.")
            }
            $lastOnline = $r.PowerOnline
        }
        if ($r.ImplausibleRate) { $warnings.Add("DischargeRate fuera de rango a los $([math]::Round($elapsed, 1)) s; se ignora.") }

        $watts = $r.DischargeRateMilliwatts / 1000.0
        $sample = [pscustomobject]@{
            Time = $now; Elapsed = $elapsed; Reading = $r; Watts = $watts
            Valid = ((-not $r.PowerOnline) -and $r.DischargeRateMilliwatts -gt 0 -and -not $r.ImplausibleRate)
        }
        $samples.Add($sample)

        $row = @(
            $now.ToString("yyyy-MM-dd'T'HH:mm:ss.fffzzz", $inv),
            (Format-Number $elapsed 3),
            $Scenario,
            $(if ($r.PowerOnline) { 1 } else { 0 }),
            $(if ($r.Charging) { 1 } else { 0 }),
            $(if ($r.Discharging) { 1 } else { 0 }),
            $r.DischargeRateMilliwatts,
            (Format-Number $watts 3),
            $r.ChargeRateMilliwatts,
            $r.RemainingMilliwattHours,
            $r.VoltageMillivolts,
            $r.FullChargedMilliwattHours,
            $r.DesignedMilliwattHours,
            $(if ($ctx) { $ctx.Plan } else { $null }),
            $(if ($ctx) { $ctx.Mode } else { $null }),
            $refresh
        )
        $writer.WriteLine((($row | ForEach-Object { ConvertTo-CsvField $_ }) -join ','))
        $writer.Flush()
        $k++
    }
} finally {
    # Se ejecuta también con Ctrl+C: cierra el CSV y escribe el resumen.
    $writer.Dispose()
    $endTime = Get-Date

    $onlineCount = @($samples | Where-Object { $_.Reading.PowerOnline }).Count
    $stats = Get-BatteryStats -Samples $samples.ToArray()
    $wh = $stats.WattHours; $integratedSeconds = $stats.IntegratedSeconds

    $fullValues = @($samples | ForEach-Object { $_.Reading.FullChargedMilliwattHours } | Where-Object { $_ })
    $designValues = @($samples | ForEach-Object { $_.Reading.DesignedMilliwattHours } | Where-Object { $_ })
    $fullMWh = $(if ($fullValues.Count) { [int64]$fullValues[-1] } else { $null })
    $designMWh = $(if ($designValues.Count) { [int64]$designValues[-1] } else { $null })

    $mean = $stats.Mean; $median = $stats.Median; $min = $stats.Min; $max = $stats.Max; $hours = $null
    if ($null -ne $mean -and $fullMWh -and $mean -gt 0) { $hours = ($fullMWh / 1000.0) / $mean }

    $remFirst = $null; $remLast = $null
    if ($samples.Count -gt 0) { $remFirst = $samples[0].Reading.RemainingMilliwattHours; $remLast = $samples[$samples.Count - 1].Reading.RemainingMilliwattHours }

    $isValid = ($onlineCount -eq 0 -and $stats.ValidCount -ge 2)
    if ($onlineCount -gt 0) { $warnings.Insert(0, "Cargador conectado en $onlineCount de $($samples.Count) muestras: la medida NO es válida para BASE-1.") }
    if ($stats.ValidCount -lt 2) { $warnings.Add('Menos de dos muestras válidas en descarga: no hay medida.') }
    # La etiqueta del escenario frente a la frecuencia medida (p. ej. «-60hz»).
    if ($IncludeRefreshRate -and $Scenario -match '(?i)(\d+)hz') {
        $labelHz = $Matches[1]
        $otherRates = @($ratesSeen.Keys | Where-Object { $_ -ne $labelHz })
        if ($otherRates.Count -gt 0) { $warnings.Add("La etiqueta del escenario dice $labelHz Hz, pero se midió: $($ratesSeen.Keys -join ', ') Hz.") }
    }
    if ($readErrors -gt 0) { $warnings.Add("$readErrors lectura(s) WMI fallidas.") }
    if (-not $designMWh -and $Script:StaticDataError) { $warnings.Add("BatteryStaticData no disponible (capacidad de diseño desconocida; suele requerir administrador): $Script:StaticDataError") }

    $round = { param($x, $d) if ($null -eq $x) { $null } else { [math]::Round([double]$x, $d) } }
    $summary = [ordered]@{
        herramienta     = 'Measure-GenesisBattery.ps1'
        version         = $Script:Version
        experimento     = 'BASE-1'
        escenario       = $Scenario
        inicio          = $startTime.ToString('o')
        fin             = $endTime.ToString('o')
        intervalo_s     = $IntervalSeconds
        duracion_pedida_s = $DurationSeconds
        minutos         = & $round (($endTime - $startTime).TotalMinutes) 3
        muestras        = $samples.Count
        muestras_validas = $stats.ValidCount
        muestras_con_cargador = $onlineCount
        valida          = $isValid
        potencia_W      = [ordered]@{
            media   = & $round $mean 3
            mediana = & $round $median 3
            min     = & $round $min 3
            max     = & $round $max 3
        }
        wh_consumidos_integrados = & $round $wh 4
        segundos_integrados = & $round $integratedSeconds 1
        wh_por_capacidad_restante = $(if ($null -ne $remFirst -and $null -ne $remLast) { & $round (($remFirst - $remLast) / 1000.0) 3 } else { $null })
        capacidad_completa_Wh = $(if ($fullMWh) { & $round ($fullMWh / 1000.0) 3 } else { $null })
        capacidad_diseno_Wh   = $(if ($designMWh) { & $round ($designMWh / 1000.0) 3 } else { $null })
        salud_pct             = $(if ($fullMWh -and $designMWh) { & $round ($fullMWh * 100.0 / $designMWh) 1 } else { $null })
        horas_estimadas_capacidad_completa = & $round $hours 2
        plan_energia    = @($plansSeen.Keys)
        modo_energia    = @($modesSeen.Keys)
        refresco_Hz     = @($ratesSeen.Keys)
        csv             = (Split-Path -Leaf $csvPath)
        avisos          = @($warnings)
    }
    $summary | ConvertTo-Json -Depth 5 | Set-Content -Path $jsonPath -Encoding utf8

    $meanText = $(if ($null -ne $mean) { $mean.ToString('F2', [Globalization.CultureInfo]::GetCultureInfo('es-ES')) + ' W' } else { 'sin datos' })
    $hoursText = $(if ($null -ne $hours) { $hours.ToString('F2', [Globalization.CultureInfo]::GetCultureInfo('es-ES')) + ' h' } else { 'sin datos' })
    Write-Host "Fin. $($samples.Count) muestras, $($stats.ValidCount) válidas. Media: $meanText. Estimación a capacidad completa: $hoursText."
    Write-Host "Resumen: $jsonPath"
    if (-not $isValid) { Write-Warning 'La medida no es válida para BASE-1 (ver «avisos» en el resumen).' }
}
