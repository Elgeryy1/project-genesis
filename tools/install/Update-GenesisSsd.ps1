# =============================================================================
# Update-GenesisSsd.ps1 — Añade herramientas al Ubuntu del SSD externo desde
# Windows con WSL2. Ahora: el comando genesis-wifi.
#
# 1. Comprueba la identidad del disco (GenesisSsd.ps1).
# 2. Lo conecta entero a WSL con «wsl --mount --bare»: Windows lo deja fuera de
#    línea mientras tanto, así que nadie más escribe en él.
# 3. Ejecuta tools/install/actualizar-ssd.sh: escribe solo en la partición 4.
# 4. Lo desconecta y comprueba que «Juegos» (D:) vuelve igual.
#
# No toca la NVRAM, el NVMe interno, la BIOS ni Secure Boot. Necesita
# administrador. Registro en hardware/g14-ga403wp/boot/<fecha>-actualizacion/.
# =============================================================================
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$nombre = (Get-Date -Format 'yyyy-MM-dd') + '-actualizacion'
$out = Join-Path $repo "hardware\g14-ga403wp\boot\$nombre"
New-Item -ItemType Directory -Force $out | Out-Null
Start-Transcript -Path (Join-Path $out 'windows.log') -Append | Out-Null

function Parada([string]$m) { Write-Host "PARADA: $m" -ForegroundColor Red; Stop-Transcript | Out-Null; exit 3 }

try {
    if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Parada 'hace falta una PowerShell de administrador. No se ha cambiado nada.' }

    . (Join-Path $PSScriptRoot 'GenesisSsd.ps1')
    try { $d = Get-GenesisSsd } catch { Parada "$($_.Exception.Message) No se ha cambiado nada." }
    $juegos = Get-Volume -FileSystemLabel 'Juegos' -ErrorAction SilentlyContinue
    $usadoAntes = if ($juegos) { $juegos.Size - $juegos.SizeRemaining } else { $null }
    Write-Host "Disco comprobado: número $($d.Number), $($d.FriendlyName), GPT $GenesisSsdGuid, 4 particiones con sus PARTUUID."

    $fisico = "\\.\PHYSICALDRIVE$($d.Number)"
    $linux = '/mnt/' + $repo.Substring(0, 1).ToLower() + ($repo.Substring(2) -replace '\\', '/')
    Write-Host "Conectando $fisico a WSL (Windows lo deja fuera de línea mientras tanto)..."
    wsl --mount $fisico --bare
    if ($LASTEXITCODE -ne 0) { Parada "wsl --mount falló ($LASTEXITCODE). Cierre lo que esté usando D: y vuelva a intentarlo. No se ha cambiado nada." }
    $rc = $null
    try {
        wsl -d Ubuntu -u root -- bash "$linux/tools/install/actualizar-ssd.sh" "$linux/hardware/g14-ga403wp/boot/$nombre/actualizacion.log"
        $rc = $LASTEXITCODE
    } finally {
        Write-Host "Desconectando $fisico de WSL..."
        wsl --unmount $fisico
        Start-Sleep -Seconds 5
        if ((Get-Disk -Number $d.Number).IsOffline) { Set-Disk -Number $d.Number -IsOffline $false; Start-Sleep -Seconds 3 }
    }
    Write-Host "Resultado en WSL: $rc"

    $juegos2 = Get-Volume -FileSystemLabel 'Juegos' -ErrorAction SilentlyContinue
    if ($juegos2) {
        $usado = $juegos2.Size - $juegos2.SizeRemaining
        Write-Host ("Juegos: {0}, {1:N1} GB usados (antes {2:N1} GB), estado {3}." -f $juegos2.DriveLetter, ($usado / 1GB), ($usadoAntes / 1GB), $juegos2.HealthStatus)
    } else {
        Write-Host 'AVISO: la partición Juegos no aparece todavía en Windows.' -ForegroundColor Yellow
    }

    if ($rc -eq 0) { Write-Host 'LISTO.' -ForegroundColor Green } else { Write-Host "Terminó con código $rc. Ver actualizacion.log." -ForegroundColor Red }
} finally {
    try { Stop-Transcript | Out-Null } catch {}
    if ([Environment]::UserInteractive) { Read-Host 'Pulse Intro para cerrar' | Out-Null }
}
