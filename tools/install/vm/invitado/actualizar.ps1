# =============================================================================
# actualizar.ps1 — Actualiza las piezas de Genesis dentro de la VM de Windows.
#
# Va en un CD virtual (etiqueta GENESIS) y lo ejecuta actualizar-invitado.sh por
# el agente de QEMU (como SYSTEM, elevado): ya no hacen falta teclas simuladas.
#
#   1. G-Helper de Genesis: sustituye el ejecutable (para la tarea y la vuelve
#      a lanzar en la sesión del usuario).
#   2. Genesis Red (nuevo): el Wi-Fi del portátil desde Windows; icono en la
#      bandeja al iniciar sesión, sin permisos de administrador.
#
# Registro: C:\Genesis\actualizar.log
# =============================================================================
$ErrorActionPreference = 'Continue'
$S = $PSScriptRoot
New-Item -ItemType Directory -Force 'C:\Genesis' | Out-Null
Start-Transcript -Path 'C:\Genesis\actualizar.log' -Append | Out-Null
$usuario = 'genesis'

function Tarea($nombre, $exe, $nivel) {
    $a = New-ScheduledTaskAction -Execute $exe
    $t = New-ScheduledTaskTrigger -AtLogOn -User $usuario
    $p = New-ScheduledTaskPrincipal -UserId $usuario -LogonType Interactive -RunLevel $nivel
    $s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
    Register-ScheduledTask -TaskName $nombre -Action $a -Trigger $t -Principal $p -Settings $s -Force | Out-Null
}

Write-Host "==== 1. G-Helper de Genesis  [$(Get-Date -Format s)]"
$gh = 'C:\Program Files\Genesis\GHelper'
New-Item -ItemType Directory -Force $gh | Out-Null
Get-Process GHelper -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep 2
Copy-Item "$S\GHelper.exe" "$gh\GHelper.exe" -Force
Tarea 'GHelper' "$gh\GHelper.exe" Highest
Write-Host "GHelper.exe: $((Get-Item "$gh\GHelper.exe").LastWriteTime)"

Write-Host "==== 2. Genesis Red  [$(Get-Date -Format s)]"
$red = 'C:\Program Files\Genesis\GenesisRed'
New-Item -ItemType Directory -Force $red | Out-Null
Get-Process GenesisRed -ErrorAction SilentlyContinue | Stop-Process -Force
Copy-Item "$S\GenesisRed.exe" "$red\GenesisRed.exe" -Force
Tarea 'GenesisRed' "$red\GenesisRed.exe" Limited
Write-Host "GenesisRed.exe instalado y programado al iniciar sesión."

Write-Host "==== 3. Arrancar en la sesión del usuario  [$(Get-Date -Format s)]"
Start-ScheduledTask -TaskName GHelper
Start-ScheduledTask -TaskName GenesisRed
"Project Genesis: actualización terminada $(Get-Date -Format s)" | Set-Content 'C:\Genesis\actualizar-hecho.txt'
Stop-Transcript | Out-Null
