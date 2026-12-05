# =============================================================================
# setup.ps1 — Preparación de Windows dentro de la VM de Project Genesis.
#
# Va en un CD virtual (etiqueta GENESIS) con los instaladores; invitado.sh la
# lanza una vez, elevada, con go.cmd desde «Ejecutar» (el disco de Windows está
# cifrado con BitLocker y no se puede preparar desde fuera).
#
#   0. Quita BitLocker del disco de la VM (decisión del propietario del
#      2026-12-04: la clave de recuperación no está guardada en ningún sitio y el
#      SSD del anfitrión no va cifrado; si cambiara el TPM virtual, Windows
#      quedaría bloqueado).
#   1. Controladores virtio (virtio-win-gt-x64.msi): disco, red, pantalla,
#      balón de memoria, vsock; y el agente de QEMU. Sin agente de SPICE.
#   2. Servicio de Looking Glass B8-rc1 (para ver la RTX en el panel).
#   3. G-Helper de Genesis: el de siempre, pero sus órdenes de hardware van al
#      anfitrión Ubuntu (genesis-hwmgr) en vez de al firmware. Arranca al iniciar
#      sesión, como el oficial.
#   4. Apaga la VM para que el instalador sepa que ha terminado.
#
# Registro: C:\Genesis\setup.log
# =============================================================================
$ErrorActionPreference = 'Continue'
$S = $PSScriptRoot
# Sin permisos de administrador no se instala nada: cada instalador pediría su
# propio aviso de UAC por detrás y se quedaría esperando (G14, 2026-12-05).
$yo = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $yo.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'ERROR: setup.ps1 necesita permisos de administrador (aviso de UAC).'
    Start-Sleep -Seconds 30
    exit 1
}
New-Item -ItemType Directory -Force 'C:\Genesis' | Out-Null
Start-Transcript -Path 'C:\Genesis\setup.log' -Append | Out-Null
function Paso($t) { Write-Host "`n==== $t  [$(Get-Date -Format s)]" }

Paso '0. BitLocker'
$bl = Get-BitLockerVolume -MountPoint C: -ErrorAction SilentlyContinue
if ($bl -and $bl.VolumeStatus -ne 'FullyDecrypted') {
    Write-Host "C: estaba $($bl.VolumeStatus) ($($bl.EncryptionPercentage) %): se descifra."
    Disable-BitLocker -MountPoint C: | Out-Null
} else { Write-Host 'C: sin cifrar.' }
reg add 'HKLM\SYSTEM\CurrentControlSet\Control\BitLocker' /v PreventDeviceEncryption /t REG_DWORD /d 1 /f | Out-Null

Paso '1. Controladores virtio y agentes'
# Los controladores de virtio-win van firmados por Microsoft (WHCP): no hace falta
# añadir ningún editor de confianza.
# MSI sueltos en vez de virtio-win-guest-tools.exe: el paquete completo se quedó
# colgado más de 45 min con /quiet en el G14 (2026-12-05) y además instala el
# agente de SPICE, un canal paralelo que la arquitectura quita. Cada instalador
# tiene un límite de 10 minutos.
function Instalar-Msi($rel) {
    $f = Join-Path $S $rel
    if (-not (Test-Path $f)) { Write-Host "AVISO: falta $rel"; return }
    $n = Split-Path $f -Leaf
    $p = Start-Process msiexec.exe -ArgumentList '/i', "`"$f`"", '/qn', '/norestart', '/l*v', "C:\Genesis\$n.log" -PassThru
    if (-not $p.WaitForExit(600000)) { $p.Kill(); Write-Host "AVISO: $n no terminó en 10 minutos" }
    else { Write-Host "${n}: código $($p.ExitCode)" }
}
Instalar-Msi 'virtio-win-gt-x64.msi'
Instalar-Msi 'guest-agent\qemu-ga-x86_64.msi'
# Por si algún dispositivo no lo cubre el instalador: todos los .inf de Windows 11 x64.
Get-ChildItem "$S\virtio" -Recurse -Filter *.inf -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\w11\\amd64\\' } |
    ForEach-Object { pnputil /add-driver $_.FullName /install | Out-Null }
Get-Service QEMU-GA, VirtioSocketWSP -ErrorAction SilentlyContinue | Format-Table Name, Status | Out-String | Write-Host

Paso '2. Looking Glass (servicio de Windows)'
$lg = Join-Path $S 'looking-glass-host-setup.exe'
if (Test-Path $lg) {
    $p = Start-Process $lg -ArgumentList '/S' -Wait -PassThru
    Write-Host "looking-glass-host-setup: código $($p.ExitCode)"
}

Paso '3. G-Helper de Genesis'
$dst = 'C:\Program Files\Genesis\GHelper'
New-Item -ItemType Directory -Force $dst, 'C:\ProgramData\Genesis' | Out-Null
Copy-Item "$S\GHelper.exe" $dst -Force
# Laboratorio: G-Helper habla con 127.0.0.1:47800 en Windows y el reenvío de
# Windows lo lleva al anfitrión (10.0.2.2:47800, el 127.0.0.1 de Ubuntu).
'{ "transport": "tcp-lab", "port": 47800 }' | Set-Content -Encoding ascii 'C:\ProgramData\Genesis\ghelper.json'
netsh interface portproxy delete v4tov4 listenaddress=127.0.0.1 listenport=47800 2>$null | Out-Null
netsh interface portproxy add v4tov4 listenaddress=127.0.0.1 listenport=47800 connectaddress=10.0.2.2 connectport=47800
Set-Service iphlpsvc -StartupType Automatic; Start-Service iphlpsvc
# Tarea al iniciar sesión, elevada, como la que crea G-Helper (nombre «GHelper»).
$accion = New-ScheduledTaskAction -Execute "$dst\GHelper.exe"
$disparo = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$quien = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest
$ajustes = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
Register-ScheduledTask -TaskName 'GHelper' -Action $accion -Trigger $disparo -Principal $quien -Settings $ajustes -Force | Out-Null
Write-Host "G-Helper de Genesis instalado y programado al iniciar sesión."

Paso '4. Fin'
"Project Genesis: preparación terminada $(Get-Date -Format s)" | Set-Content 'C:\Genesis\setup-hecho.txt'
Stop-Transcript | Out-Null
shutdown /s /t 15 /c "Project Genesis: preparación terminada"
