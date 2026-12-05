# =============================================================================
# GenesisSsd.ps1 — Identidad del SSD externo ROG ESD-S1CL (Project Genesis).
# Se carga con «. .\GenesisSsd.ps1» desde Install-GenesisUbuntuSsd.ps1 y
# Prepare-GenesisPrimerArranque.ps1.
#
# Get-GenesisSsd devuelve el disco si coinciden el GUID de la tabla GPT, el
# modelo, el bus USB, el tamaño y el PARTUUID y tamaño de las 4 particiones, y
# si no es el disco de arranque ni el de sistema. Si algo no coincide, lanza
# una excepción con el motivo.
# =============================================================================

$GenesisSsdGuid = '{86467aac-1553-4f7f-9e28-28eba76153b6}'
$GenesisSsdParticiones = @{
    1 = @{ Guid = '{1844dc85-6b79-440b-bbfe-a286604cbabe}'; MiB = 16 }
    2 = @{ Guid = '{6be117c0-3be0-40c0-8552-f40fad2a69a6}'; MiB = 823146 }
    3 = @{ Guid = '{21228084-b77c-4dca-88ed-842f86fa427a}'; MiB = 1024 }
    4 = @{ Guid = '{2b7aca62-2e3e-4b99-8be8-b55c14f98f0b}'; MiB = 152576 }
}

function Get-GenesisSsd {
    $d = @(Get-Disk | Where-Object { $_.Guid -eq $GenesisSsdGuid })
    if ($d.Count -ne 1) { throw "no encuentro un único disco con la tabla GPT $GenesisSsdGuid." }
    $d = $d[0]
    if ($d.FriendlyName -ne 'ROG ESD-S1CL' -or $d.BusType -ne 'USB' -or $d.IsBoot -or $d.IsSystem -or [math]::Round($d.Size / 1GB) -ne 954) {
        throw 'el disco no es el ROG ESD-S1CL externo esperado.'
    }
    $parts = @(Get-Partition -DiskNumber $d.Number | Sort-Object PartitionNumber)
    if ($parts.Count -ne 4) { throw "el disco tiene $($parts.Count) particiones y se esperaban 4." }
    foreach ($p in $parts) {
        $e = $GenesisSsdParticiones[[int]$p.PartitionNumber]
        if (-not $e -or $p.Guid -ne $e.Guid) { throw "la partición $($p.PartitionNumber) no tiene el PARTUUID esperado." }
        $mib = [math]::Round($p.Size / 1MB)
        if ([math]::Abs($mib - $e.MiB) -gt 1) { throw "la partición $($p.PartitionNumber) mide $mib MiB y se esperaban $($e.MiB)." }
    }
    $d
}
