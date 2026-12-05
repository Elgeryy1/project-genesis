<#
.SYNOPSIS
  Inventario de SOLO LECTURA del equipo Windows de referencia (Project Genesis).

.DESCRIPTION
  No cambia ninguna configuración, no instala nada, no inicia servicios y no
  escribe fuera de la carpeta de salida. Cada sección es independiente: si una
  consulta necesita privilegios que no hay, se registra como "no disponible"
  y se continúa.

  Privacidad: no recoge números de serie, direcciones MAC, claves de producto,
  claves de recuperación, nombre del equipo ni nombre de usuario. Los valores
  de la configuración de G-Helper cuyo nombre sugiera un secreto se omiten.

.PARAMETER OutDir
  Carpeta de salida. Se crean inventory.json e inventory.md.

.EXAMPLE
  pwsh -NoProfile -File Get-GenesisInventory.ps1 -OutDir ..\..\..\hardware\g14-ga403wp\inventory\2026-12-04
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutDir
)

$ErrorActionPreference = 'Stop'
$Script:Version = '0.1.0'
$inv = [ordered]@{}
$notes = New-Object System.Collections.Generic.List[string]

# Identificador de dispositivo sin el sufijo de instancia. Ese sufijo puede ser
# el número de serie del dispositivo (DSN en PCI, iSerial en USB).
function Get-DeviceIdOnly([string]$Id) {
    if (-not $Id) { return $Id }
    $parts = $Id.Split('\')
    if ($parts.Count -le 2 -or $parts[0] -eq 'SWD') { return $Id }
    return ($parts[0..1] -join '\')
}

function Invoke-Section {
    param([string]$Name, [scriptblock]$Body)
    try {
        $inv[$Name] = & $Body
    } catch {
        $inv[$Name] = [ordered]@{ unavailable = $true; reason = $_.Exception.Message }
        $notes.Add("$Name : no disponible ($($_.Exception.Message))")
    }
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

$inv['meta'] = [ordered]@{
    tool        = 'Get-GenesisInventory.ps1'
    version     = $Script:Version
    collectedAt = (Get-Date).ToString('o')
    elevated    = (Test-Admin)
    psVersion   = $PSVersionTable.PSVersion.ToString()
    readOnly    = $true
}

Invoke-Section 'system' {
    $cs = Get-CimInstance Win32_ComputerSystem
    $bios = Get-CimInstance Win32_BIOS
    $bb = Get-CimInstance Win32_BaseBoard
    [ordered]@{
        manufacturer        = $cs.Manufacturer
        model               = $cs.Model
        systemFamily        = $cs.SystemFamily
        totalPhysicalBytes  = [int64]$cs.TotalPhysicalMemory
        logicalProcessors   = $cs.NumberOfLogicalProcessors
        hypervisorPresent   = $cs.HypervisorPresent
        biosVersion         = $bios.SMBIOSBIOSVersion
        biosReleaseDate     = $bios.ReleaseDate
        baseboardProduct    = $bb.Product
        baseboardVersion    = $bb.Version
    }
}

Invoke-Section 'os' {
    $os = Get-CimInstance Win32_OperatingSystem
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    [ordered]@{
        caption        = $os.Caption
        version        = $os.Version
        build          = $os.BuildNumber
        ubr            = $cv.UBR
        displayVersion = $cv.DisplayVersion
        editionId      = $cv.EditionID
        installType    = $cv.InstallationType
        architecture   = $os.OSArchitecture
        # Distribuciones modificadas de Windows (p. ej. AtlasOS) cambian valores de seguridad por defecto.
        atlasModulesPresent = (Test-Path "$env:SystemRoot\AtlasModules")
    }
}

Invoke-Section 'license' {
    # Solo el canal de licencia. Se descartan líneas con claves parciales.
    $raw = & cscript.exe //nologo "$env:SystemRoot\System32\slmgr.vbs" /dli 2>&1 | Out-String
    $lines = $raw -split "`r?`n" | Where-Object { $_ -match '(?i)channel|canal|descrip|description|license status|estado de (la )?licencia' -and $_ -notmatch '(?i)product key|clave de producto|clave parcial|partial' }
    $oem = $null
    try { $oem = (Get-CimInstance SoftwareLicensingService).OA3xOriginalProductKeyDescription } catch { }
    [ordered]@{ slmgrSummary = @($lines | ForEach-Object { $_.Trim() }); firmwareKeyDescription = $oem }
}

Invoke-Section 'cpu' {
    $p = Get-CimInstance Win32_Processor
    [ordered]@{
        name                          = $p.Name.Trim()
        cores                         = $p.NumberOfCores
        logical                       = $p.NumberOfLogicalProcessors
        maxClockMHz                   = $p.MaxClockSpeed
        virtualizationFirmwareEnabled = $p.VirtualizationFirmwareEnabled
        slat                          = $p.SecondLevelAddressTranslationExtensions
        l2KB                          = $p.L2CacheSize
        l3KB                          = $p.L3CacheSize
    }
}

Invoke-Section 'cpuTopology' {
    # Clases de eficiencia y hermanos SMT por núcleo, vía GetLogicalProcessorInformationEx.
    if (-not ('Genesis.Topo' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace Genesis {
  public class CoreInfo { public int Index; public byte EfficiencyClass; public bool Smt; public ulong Mask; public ushort Group; }
  public static class Topo {
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetLogicalProcessorInformationEx(int rel, IntPtr buf, ref uint len);
    public static List<CoreInfo> Cores() {
      uint len = 0; GetLogicalProcessorInformationEx(0, IntPtr.Zero, ref len);
      IntPtr buf = Marshal.AllocHGlobal((int)len);
      var list = new List<CoreInfo>();
      try {
        if (!GetLogicalProcessorInformationEx(0, buf, ref len)) throw new System.ComponentModel.Win32Exception();
        long off = 0; int idx = 0;
        while (off < len) {
          IntPtr p = new IntPtr(buf.ToInt64() + off);
          int rel = Marshal.ReadInt32(p); int size = Marshal.ReadInt32(p, 4);
          if (rel == 0) {
            byte flags = Marshal.ReadByte(p, 8); byte eff = Marshal.ReadByte(p, 9);
            ushort groupCount = (ushort)Marshal.ReadInt16(p, 30);
            ulong mask = (ulong)Marshal.ReadInt64(p, 32); ushort grp = (ushort)Marshal.ReadInt16(p, 40);
            list.Add(new CoreInfo { Index = idx++, EfficiencyClass = eff, Smt = (flags & 1) != 0, Mask = mask, Group = grp });
          }
          off += size;
        }
      } finally { Marshal.FreeHGlobal(buf); }
      return list;
    }
  }
}
'@
    }
    $cores = [Genesis.Topo]::Cores()
    $out = foreach ($c in $cores) {
        $lps = @(0..63 | Where-Object { ($c.Mask -shr $_) -band 1 })
        [ordered]@{ core = $c.Index; efficiencyClass = $c.EfficiencyClass; smt = $c.Smt; group = $c.Group; logicalProcessors = $lps }
    }
    $classes = $cores | Group-Object EfficiencyClass | ForEach-Object { [ordered]@{ efficiencyClass = [int]$_.Name; cores = $_.Count } }
    [ordered]@{ cores = @($out); classSummary = @($classes) }
}

Invoke-Section 'memory' {
    $mods = Get-CimInstance Win32_PhysicalMemory
    [ordered]@{
        modules = @($mods | ForEach-Object { [ordered]@{ capacityBytes = [int64]$_.Capacity; configuredSpeedMTs = $_.ConfiguredClockSpeed; smbiosType = $_.SMBIOSMemoryType; formFactor = $_.FormFactor } })
        installedBytes = [int64](($mods | Measure-Object Capacity -Sum).Sum)
        usableBytes    = [int64](Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
    }
}

Invoke-Section 'gpus' {
    $vc = Get-CimInstance Win32_VideoController
    # Todos los dispositivos de pantalla conocidos, también los que no están presentes ahora (p. ej. dGPU apagada).
    $pnp = Get-PnpDevice -Class Display
    $nvidiaPci = Get-PnpDevice | Where-Object { $_.InstanceId -like 'PCI\VEN_10DE*' }
    [ordered]@{
        active = @($vc | ForEach-Object { [ordered]@{ name = $_.Name; driverVersion = $_.DriverVersion; pnpId = (Get-DeviceIdOnly $_.PNPDeviceID); hRes = $_.CurrentHorizontalResolution; vRes = $_.CurrentVerticalResolution; refreshHz = $_.CurrentRefreshRate; adapterRamBytes = [int64]$_.AdapterRAM } })
        displayClassAllKnown = @($pnp | ForEach-Object { [ordered]@{ name = $_.FriendlyName; status = "$($_.Status)"; present = $_.Present; instanceId = (Get-DeviceIdOnly $_.InstanceId) } })
        nvidiaPciFunctions = @($nvidiaPci | ForEach-Object { [ordered]@{ name = $_.FriendlyName; class = $_.Class; status = "$($_.Status)"; present = $_.Present; instanceId = (Get-DeviceIdOnly $_.InstanceId) } })
    }
}

Invoke-Section 'monitors' {
    $ids = Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID
    $conn = Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorConnectionParams
    $basic = Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorBasicDisplayParams
    $dec = { param($a) if ($a) { -join ($a | Where-Object { $_ -ne 0 } | ForEach-Object { [char]$_ }) } }
    $tech = @{ '0' = 'VGA'; '4' = 'DVI'; '5' = 'HDMI'; '10' = 'DisplayPort-external'; '11' = 'DisplayPort-embedded(eDP)'; '2147483648' = 'internal' }
    @($ids | ForEach-Object {
        $inst = $_.InstanceName
        $c = $conn | Where-Object InstanceName -eq $inst
        $b = $basic | Where-Object InstanceName -eq $inst
        $t = "$([uint32]$c.VideoOutputTechnology)"
        [ordered]@{
            manufacturer = (& $dec $_.ManufacturerName)
            model        = (& $dec $_.UserFriendlyName)
            productCode  = (& $dec $_.ProductCodeID)
            yearOfManufacture = $_.YearOfManufacture
            outputTechnology = $(if ($tech.ContainsKey($t)) { $tech[$t] } else { "code:$t" })
            maxHorizontalCm = $b.MaxHorizontalImageSize
            maxVerticalCm   = $b.MaxVerticalImageSize
            # Instancia recortada: identifica el adaptador sin incluir el número de serie del panel.
            instancePrefix = ($inst -split '\\')[0..1] -join '\'
        }
    })
}

Invoke-Section 'virtualizationSecurity' {
    $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard
    $sbReg = $null
    try { $sbReg = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State').UEFISecureBootEnabled } catch { }
    $sbCmd = $null
    try { $sbCmd = Confirm-SecureBootUEFI } catch { $sbCmd = "no disponible: $($_.Exception.Message)" }
    $vbsMap = @{ 0 = 'desactivada'; 1 = 'configurada, no en ejecución'; 2 = 'en ejecución' }
    $svcMap = @{ 1 = 'Credential Guard'; 2 = 'HVCI (integridad de memoria)'; 3 = 'System Guard Secure Launch'; 4 = 'SMM Firmware Measurement'; 5 = 'Kernel-mode Hardware-enforced Stack Protection'; 7 = 'Hypervisor-Enforced Paging Translation' }
    [ordered]@{
        vbsStatus           = $vbsMap[[int]$dg.VirtualizationBasedSecurityStatus]
        servicesConfigured  = @($dg.SecurityServicesConfigured | ForEach-Object { $svcMap[[int]$_] ?? "id:$_" })
        servicesRunning     = @($dg.SecurityServicesRunning | ForEach-Object { $svcMap[[int]$_] ?? "id:$_" })
        availableProperties = @($dg.AvailableSecurityProperties)
        secureBootRegistry  = $sbReg
        secureBootCmdlet    = $sbCmd
    }
}

Invoke-Section 'tpm' {
    try {
        $t = Get-Tpm
        [ordered]@{ present = $t.TpmPresent; ready = $t.TpmReady; enabled = $t.TpmEnabled; manufacturer = $t.ManufacturerIdTxt; manufacturerVersion = $t.ManufacturerVersion; source = 'Get-Tpm' }
    } catch {
        $pnp = Get-PnpDevice -Class SecurityDevices -ErrorAction SilentlyContinue
        [ordered]@{ source = 'PnP (Get-Tpm requiere administrador)'; devices = @($pnp | ForEach-Object { [ordered]@{ name = $_.FriendlyName; status = "$($_.Status)" } }) }
    }
}

Invoke-Section 'bitlocker' {
    # Sin privilegios: propiedad del Shell, que no expone protectores ni claves.
    $shell = New-Object -ComObject Shell.Application
    $map = @{ 0 = 'no cifrable / desconocido'; 1 = 'activada'; 2 = 'desactivada'; 3 = 'cifrando'; 4 = 'descifrando'; 5 = 'suspendida'; 6 = 'activada (bloqueada)' }
    @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
        $v = $shell.NameSpace("$($_.DeviceID)\").Self.ExtendedProperty('System.Volume.BitLockerProtection')
        [ordered]@{ drive = $_.DeviceID; protection = $(if ($null -ne $v) { $map[[int]$v] } else { 'desconocido' }); rawValue = $v }
    })
}

Invoke-Section 'optionalFeatures' {
    $want = 'Microsoft-Hyper-V-All|Microsoft-Hyper-V-Hypervisor|VirtualMachinePlatform|HypervisorPlatform|Containers-DisposableClientVM|Microsoft-Windows-Subsystem-Linux|Windows-Defender-ApplicationGuard'
    @(Get-CimInstance Win32_OptionalFeature | Where-Object { $_.Name -match $want } | ForEach-Object {
        [ordered]@{ name = $_.Name; state = @{ 1 = 'enabled'; 2 = 'disabled'; 3 = 'absent'; 4 = 'unknown' }[[int]$_.InstallState] }
    })
}

Invoke-Section 'wsl' {
    $out = & wsl.exe --list --verbose 2>&1 | Out-String
    # wsl.exe emite UTF-16; se limpian los nulos.
    [ordered]@{ listVerbose = ($out -replace "`0", '').Trim() }
}

Invoke-Section 'storage' {
    [ordered]@{
        disks = @(Get-Disk | ForEach-Object { [ordered]@{ number = $_.Number; model = $_.FriendlyName; bus = "$($_.BusType)"; sizeBytes = [int64]$_.Size; partitionStyle = "$($_.PartitionStyle)"; isBoot = $_.IsBoot; isSystem = $_.IsSystem } })
        partitions = @(Get-Partition | ForEach-Object { [ordered]@{ disk = $_.DiskNumber; number = $_.PartitionNumber; letter = "$($_.DriveLetter)"; sizeBytes = [int64]$_.Size; type = "$($_.Type)"; gptType = $_.GptType } })
        volumes = @(Get-Volume | Where-Object { $_.DriveLetter -or $_.FileSystemLabel } | ForEach-Object { [ordered]@{ letter = "$($_.DriveLetter)"; label = $_.FileSystemLabel; fs = $_.FileSystem; sizeBytes = [int64]$_.Size; freeBytes = [int64]$_.SizeRemaining; health = "$($_.HealthStatus)" } })
    }
}

Invoke-Section 'network' {
    [ordered]@{
        adapters = @(Get-NetAdapter -IncludeHidden:$false | ForEach-Object { [ordered]@{ name = $_.Name; description = $_.InterfaceDescription; status = "$($_.Status)"; linkSpeed = $_.LinkSpeed; virtual = $_.Virtual } })
        bluetooth = @(Get-PnpDevice -Class Bluetooth -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match '(?i)adapter|radio|mediatek|intel|realtek|qualcomm' } | ForEach-Object { [ordered]@{ name = $_.FriendlyName; status = "$($_.Status)" } })
    }
}

Invoke-Section 'power' {
    $bat = Get-CimInstance Win32_Battery
    $static = $null; $full = $null
    try { $static = Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData } catch { }
    try { $full = Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity } catch { }
    [ordered]@{
        sleepStates   = ((& powercfg.exe /a) | Out-String).Trim()
        activeScheme  = ((& powercfg.exe /getactivescheme) | Out-String).Trim()
        battery = @($bat | ForEach-Object { [ordered]@{ name = $_.Name; chargePercent = $_.EstimatedChargeRemaining; status = $_.BatteryStatus } })
        designCapacityMWh = $(if ($static) { $static.DesignedCapacity } else { $null })
        fullChargeCapacityMWh = $(if ($full) { $full.FullChargedCapacity } else { $null })
        onAC = [bool](Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus -ErrorAction SilentlyContinue | Select-Object -First 1).PowerOnline
    }
}

Invoke-Section 'asus' {
    $svc = Get-Service | Where-Object { $_.Name -match '(?i)asus|armoury|rog|atk' -or $_.DisplayName -match '(?i)asus|armoury' }
    $atk = Get-PnpDevice -PresentOnly | Where-Object { $_.FriendlyName -match '(?i)ATK|ASUS System Control|ASUS' -or $_.InstanceId -match '(?i)ATK4001|ASUS' }
    [ordered]@{
        services = @($svc | ForEach-Object { [ordered]@{ name = $_.Name; display = $_.DisplayName; status = "$($_.Status)"; startType = "$($_.StartType)" } })
        devices  = @($atk | ForEach-Object { [ordered]@{ name = $_.FriendlyName; class = $_.Class; status = "$($_.Status)"; instanceId = (Get-DeviceIdOnly $_.InstanceId) } })
    }
}

Invoke-Section 'ghelper' {
    $proc = Get-Process -Name GHelper -ErrorAction SilentlyContinue | Select-Object -First 1
    $exe = $null
    if ($proc) { try { $exe = $proc.Path } catch { } }
    if (-not $exe) {
        $cand = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Filter GHelper.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cand) { $exe = $cand.FullName }
    }
    $ver = if ($exe -and (Test-Path $exe)) { (Get-Item $exe).VersionInfo.FileVersion } else { $null }
    $cfgPath = Join-Path $env:APPDATA 'GHelper\config.json'
    $cfg = $null
    if (Test-Path $cfgPath) {
        $obj = Get-Content $cfgPath -Raw | ConvertFrom-Json
        $cfg = [ordered]@{}
        foreach ($p in $obj.PSObject.Properties) {
            if ($p.Name -match '(?i)key|token|pass|secret|serial|mac') { $cfg[$p.Name] = '<omitido>' } else { $cfg[$p.Name] = $p.Value }
        }
    }
    [ordered]@{ running = [bool]$proc; version = $ver; installedVia = $(if ($exe -match 'WinGet') { 'winget' } elseif ($exe) { 'otro' } else { $null }); configKeys = $(if ($cfg) { $cfg.Keys.Count } else { 0 }); config = $cfg }
}

Invoke-Section 'nvidiaSmi' {
    $smi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
    if (-not $smi) { return [ordered]@{ present = $false } }
    $q = & $smi.Source --query-gpu=name,driver_version,pstate,power.draw,power.limit,temperature.gpu,pcie.link.gen.current,pcie.link.width.current --format=csv 2>&1 | Out-String
    [ordered]@{ present = $true; query = $q.Trim() }
}

Invoke-Section 'virtualizationSoftware' {
    $roots = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $apps = Get-ItemProperty $roots -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match '(?i)vmware|virtualbox|docker|hyper-v|qemu|parsec|sunshine|moonlight|looking glass|armoury|myasus|nvidia app|g-helper|ghelper|steam|epic games|ea app|ubisoft|battle\.net|riot|xbox|gog galaxy|faceit|vanguard|easyanticheat|battleye' }
    @($apps | Sort-Object DisplayName -Unique | ForEach-Object { [ordered]@{ name = $_.DisplayName; version = $_.DisplayVersion; publisher = $_.Publisher } })
}

Invoke-Section 'steamGames' {
    # Solo nombres de juegos instalados (para la matriz de anticheat). Sin rutas de usuario ni identificadores de cuenta.
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if (-not $steam) { return @() }
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    $libs = @([IO.Path]::Combine($steam, 'steamapps'))
    if (Test-Path $vdf) {
        $libs += (Select-String -Path $vdf -Pattern '"path"\s+"([^"]+)"' | ForEach-Object { [IO.Path]::Combine(($_.Matches[0].Groups[1].Value -replace '\\\\', '\'), 'steamapps') })
    }
    # Bibliotecas en unidades no conectadas (p. ej. un SSD externo) se cuentan pero no se leen.
    $offline = @($libs | Select-Object -Unique | Where-Object { -not (Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue) }).Count
    if ($offline) { $notes.Add("steamGames : $offline biblioteca(s) de Steam en unidades no conectadas") }
    $names = foreach ($l in ($libs | Select-Object -Unique | Where-Object { Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue })) {
        Get-ChildItem $l -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue | ForEach-Object {
            $m = Select-String -Path $_.FullName -Pattern '"name"\s+"([^"]+)"' | Select-Object -First 1
            $id = Select-String -Path $_.FullName -Pattern '"appid"\s+"(\d+)"' | Select-Object -First 1
            if ($m) { [ordered]@{ appid = $(if ($id) { [int]$id.Matches[0].Groups[1].Value }); name = $m.Matches[0].Groups[1].Value } }
        }
    }
    @($names | Sort-Object { $_.name } -Unique)
}

Invoke-Section 'epicGames' {
    $dir = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    if (-not (Test-Path $dir)) { return @() }
    @(Get-ChildItem $dir -Filter *.item | ForEach-Object { (Get-Content $_.FullName -Raw | ConvertFrom-Json).DisplayName } | Sort-Object -Unique)
}

$inv['notes'] = @($notes)

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$jsonPath = Join-Path $OutDir 'inventory.json'
$inv | ConvertTo-Json -Depth 8 | Set-Content -Path $jsonPath -Encoding utf8

# Resumen legible.
$md = New-Object System.Text.StringBuilder
[void]$md.AppendLine('# Inventario Windows (solo lectura)')
[void]$md.AppendLine('')
[void]$md.AppendLine("Generado por Get-GenesisInventory.ps1 v$($Script:Version) el $($inv.meta.collectedAt). Elevado: $($inv.meta.elevated).")
[void]$md.AppendLine('')
foreach ($k in $inv.Keys) {
    if ($k -in 'meta', 'notes') { continue }
    [void]$md.AppendLine("## $k")
    [void]$md.AppendLine('')
    [void]$md.AppendLine('```json')
    [void]$md.AppendLine(($inv[$k] | ConvertTo-Json -Depth 6))
    [void]$md.AppendLine('```')
    [void]$md.AppendLine('')
}
if ($notes.Count) {
    [void]$md.AppendLine('## Secciones no disponibles')
    foreach ($n in $notes) { [void]$md.AppendLine("- $n") }
}
$md.ToString() | Set-Content -Path (Join-Path $OutDir 'inventory.md') -Encoding utf8
Write-Output "Inventario escrito en $jsonPath"
