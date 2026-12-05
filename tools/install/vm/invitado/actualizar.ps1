# =============================================================================
# actualizar.ps1 — Actualiza las piezas de Genesis dentro de la VM de Windows.
#
# Va en un CD virtual (etiqueta GENESIS) y lo ejecuta actualizar-invitado.sh por
# el agente de QEMU (como SYSTEM, elevado): ya no hacen falta teclas simuladas.
#
#   1. G-Helper de Genesis: sustituye el ejecutable (para la tarea y la vuelve
#      a lanzar en la sesión del usuario).
#   2. Genesis Red: el Wi-Fi del portátil desde Windows; icono en la bandeja
#      al iniciar sesión, sin permisos de administrador.
#   3. Agente de sesión (GenesisAgente): accesos de Inicio de las aplicaciones
#      aisladas («Chrome (aislado)») y ventanas testigo; sin administrador.
#
# Cada pieza solo se instala si su ejecutable viene en el CD.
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

function Pieza($n, $nombre, $carpeta, $nivel) {
    if (-not (Test-Path "$S\$nombre.exe")) { Write-Host "==== $n. ${nombre}: no viene en el CD, se deja como está"; return }
    Write-Host "==== $n. $nombre  [$(Get-Date -Format s)]"
    $d = "C:\Program Files\Genesis\$carpeta"
    New-Item -ItemType Directory -Force $d | Out-Null
    Get-Process $nombre -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep 2
    Copy-Item "$S\$nombre.exe" "$d\$nombre.exe" -Force
    Tarea $nombre "$d\$nombre.exe" $nivel
    Write-Host "${nombre}.exe: $((Get-Item "$d\$nombre.exe").LastWriteTime), tarea al iniciar sesión ($nivel)"
    Start-ScheduledTask -TaskName $nombre
}

Pieza 1 'GHelper' 'GHelper' Highest
Pieza 2 'GenesisRed' 'GenesisRed' Limited
Pieza 3 'GenesisAgente' 'Agente' Limited
"Project Genesis: actualización terminada $(Get-Date -Format s)" | Set-Content 'C:\Genesis\actualizar-hecho.txt'
Stop-Transcript | Out-Null
