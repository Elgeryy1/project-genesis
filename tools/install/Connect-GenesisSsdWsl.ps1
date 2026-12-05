# =============================================================================
# Connect-GenesisSsdWsl.ps1 — Conecta o desconecta el SSD externo de WSL para
# trabajar en su Ubuntu durante un rato (Project Genesis).
#
#   Connect-GenesisSsdWsl.ps1              comprueba el disco y lo conecta entero
#                                          a WSL («wsl --mount --bare»)
#   Connect-GenesisSsdWsl.ps1 -Desconectar lo desconecta y lo vuelve a poner en
#                                          línea en Windows
#
# Mientras está conectado, Windows lo tiene fuera de línea: «Juegos» (D:) no está
# disponible. Para que WSL no se apague y suelte el disco, conviene tener un
# proceso vivo en la distribución (p. ej. «sleep infinity»). Necesita
# administrador. Registro en hardware/g14-ga403wp/boot/<fecha>-wsl/.
# =============================================================================
#   Connect-GenesisSsdWsl.ps1 -Forzar      como el primero, pero si algo tiene
#                                          «Juegos» abierta la desmonta igualmente
#                                          (solo con permiso del propietario)
#   Connect-GenesisSsdWsl.ps1 -Reconectar  suelta y vuelve a conectar el disco a
#                                          WSL sin ponerlo en línea en Windows
param([switch]$Desconectar, [switch]$Forzar, [switch]$Reconectar)
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$out = Join-Path $repo ("hardware\g14-ga403wp\boot\" + (Get-Date -Format 'yyyy-MM-dd') + '-wsl')
New-Item -ItemType Directory -Force $out | Out-Null
Start-Transcript -Path (Join-Path $out 'windows.log') -Append | Out-Null
try {
    if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'hace falta una PowerShell de administrador. No se ha cambiado nada.' }
    . (Join-Path $PSScriptRoot 'GenesisSsd.ps1')
    if ($Reconectar) {
        # La conexión de WSL con el disco se ha roto (errores de E/S en todo el
        # disco): soltarla y volver a conectarlo sin ponerlo en línea en Windows.
        $d = Get-Disk | Where-Object { $_.FriendlyName -eq 'ROG ESD-S1CL' -and $_.BusType -eq 'USB' }
        if (@($d).Count -ne 1) { throw 'no encuentro un único ROG ESD-S1CL por USB.' }
        wsl --unmount "\\.\PHYSICALDRIVE$($d.Number)"
        Start-Sleep -Seconds 5
        $d = Get-Disk | Where-Object { $_.FriendlyName -eq 'ROG ESD-S1CL' -and $_.BusType -eq 'USB' }
        if (-not $d.IsOffline) { Set-Disk -Number $d.Number -IsOffline $true; Start-Sleep -Seconds 3 }
        $d = Get-GenesisSsd
        wsl --mount "\\.\PHYSICALDRIVE$($d.Number)" --bare
        if ($LASTEXITCODE -ne 0) { throw "wsl --mount falló ($LASTEXITCODE)." }
        Write-Host "CONECTADO de nuevo: disco $($d.Number) en WSL." -ForegroundColor Green
    } elseif ($Desconectar) {
        $d = Get-Disk | Where-Object { $_.FriendlyName -eq 'ROG ESD-S1CL' -and $_.BusType -eq 'USB' }
        if (@($d).Count -ne 1) { throw 'no encuentro un único ROG ESD-S1CL por USB.' }
        wsl --unmount "\\.\PHYSICALDRIVE$($d.Number)"
        Start-Sleep -Seconds 5
        if ((Get-Disk -Number $d.Number).IsOffline) { Set-Disk -Number $d.Number -IsOffline $false; Start-Sleep -Seconds 3 }
        $d = Get-GenesisSsd
        $j = Get-Volume -FileSystemLabel 'Juegos' -ErrorAction SilentlyContinue
        Write-Host ("DESCONECTADO. Disco {0} en línea. Juegos: {1}, {2:N1} GB usados, {3}." -f $d.Number, $j.DriveLetter, (($j.Size - $j.SizeRemaining) / 1GB), $j.HealthStatus) -ForegroundColor Green
    } else {
        $d = Get-GenesisSsd
        $j = Get-Volume -FileSystemLabel 'Juegos' -ErrorAction SilentlyContinue
        if ($j) { Write-Host ("Juegos antes: {0:N1} GB usados, {1}." -f (($j.Size - $j.SizeRemaining) / 1GB), $j.HealthStatus) }
        if ($Forzar) {
            # Algo tiene abierta una partición del disco y wsl --mount no puede
            # bloquearla (ERROR_DRIVE_LOCKED). Ponerlo fuera de línea desmonta sus
            # volúmenes aunque haya ficheros abiertos. Solo con permiso del propietario.
            Write-Host 'Forzando: disco fuera de línea en Windows antes de conectarlo.' -ForegroundColor Yellow
            Set-Disk -Number $d.Number -IsOffline $true
            Start-Sleep -Seconds 3
        }
        wsl --mount "\\.\PHYSICALDRIVE$($d.Number)" --bare
        if ($LASTEXITCODE -ne 0) { throw "wsl --mount falló ($LASTEXITCODE). Cierre lo que esté usando D: y vuelva a intentarlo." }
        Write-Host "CONECTADO: disco $($d.Number) ($($d.FriendlyName)) en WSL. Juegos (D:) no está disponible hasta desconectarlo." -ForegroundColor Green
    }
} catch {
    Write-Host "PARADA: $($_.Exception.Message)" -ForegroundColor Red
} finally {
    try { Stop-Transcript | Out-Null } catch {}
}
