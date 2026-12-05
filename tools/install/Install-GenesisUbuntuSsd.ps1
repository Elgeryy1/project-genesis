# =============================================================================
# Install-GenesisUbuntuSsd.ps1 — Instala Ubuntu Server 26.04 mínimo en las
# particiones 3 y 4 del SSD externo ROG ESD-S1CL desde Windows, con WSL2.
#
# 1. Comprueba la identidad del disco (modelo, USB, GUID de la tabla GPT y de
#    cada partición, tamaños) y que no es el disco de arranque.
# 2. Lo conecta entero a WSL con «wsl --mount --bare»: Windows lo deja fuera de
#    línea mientras dura la instalación, así que nadie más escribe en él.
# 3. Ejecuta tools/install/install-ubuntu-ssd.sh dentro de la distribución
#    Ubuntu de WSL (formatea solo las particiones 3 y 4, instala y prueba el
#    arranque en QEMU con Secure Boot sin escribir en el disco).
# 4. Lo desconecta de WSL y comprueba que vuelve «Juegos» (D:).
# 5. Toma la foto del arranque de después y la compara con la de antes: orden
#    de arranque del firmware y ficheros de la ESP interna.
#
# No toca la NVRAM, el NVMe interno, la BIOS ni Secure Boot. Necesita una
# PowerShell de administrador. Registro en hardware/g14-ga403wp/boot/2026-12-04-instalacion/.
# =============================================================================
$ErrorActionPreference = 'Stop'
$repo = 'C:\Project_Genesis'
$out = Join-Path $repo 'hardware\g14-ga403wp\boot\2026-12-04-instalacion'
$antes = Join-Path $repo 'hardware\g14-ga403wp\boot\2026-12-04-antes-de-instalar'
New-Item -ItemType Directory -Force $out | Out-Null
Start-Transcript -Path (Join-Path $out 'windows.log') -Append | Out-Null

function Parada([string]$m) { Write-Host "PARADA: $m" -ForegroundColor Red; Stop-Transcript | Out-Null; exit 3 }

try {
    if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Parada 'hace falta una PowerShell de administrador. No se ha cambiado nada.' }

    # --- 1. Identidad del disco ------------------------------------------------
    . (Join-Path $PSScriptRoot 'GenesisSsd.ps1')
    $guidDisco = $GenesisSsdGuid
    try { $d = Get-GenesisSsd } catch { Parada $_.Exception.Message }
    $juegos = Get-Volume -FileSystemLabel 'Juegos' -ErrorAction SilentlyContinue
    $usadoAntes = if ($juegos) { $juegos.Size - $juegos.SizeRemaining } else { $null }
    Write-Host "Disco comprobado: número $($d.Number), $($d.FriendlyName), GPT $guidDisco, 4 particiones con sus PARTUUID."

    # --- 2 y 3. WSL --------------------------------------------------------------
    $fisico = "\\.\PHYSICALDRIVE$($d.Number)"
    Write-Host "Conectando $fisico a WSL (Windows lo deja fuera de línea mientras tanto)..."
    wsl --mount $fisico --bare
    if ($LASTEXITCODE -ne 0) { Parada "wsl --mount falló ($LASTEXITCODE). Cierre lo que esté usando D: y vuelva a intentarlo. No se ha cambiado nada." }
    $rc = $null
    try {
        $logLinux = '/mnt/c/Project_Genesis/hardware/g14-ga403wp/boot/2026-12-04-instalacion/instalacion.log'
        wsl -d Ubuntu -u root -- bash /mnt/c/Project_Genesis/tools/install/install-ubuntu-ssd.sh $logLinux
        $rc = $LASTEXITCODE
    } finally {
        Write-Host "Desconectando $fisico de WSL..."
        wsl --unmount $fisico
        Start-Sleep -Seconds 5
        $d2 = Get-Disk -Number $d.Number
        if ($d2.IsOffline) { Set-Disk -Number $d.Number -IsOffline $false; Start-Sleep -Seconds 3 }
    }
    Write-Host "Resultado del instalador en WSL: $rc"

    # --- 4. «Juegos» ---------------------------------------------------------------
    $juegos2 = Get-Volume -FileSystemLabel 'Juegos' -ErrorAction SilentlyContinue
    if ($juegos2) {
        $usado = $juegos2.Size - $juegos2.SizeRemaining
        Write-Host ("Juegos: {0}, {1:N1} GB usados (antes {2:N1} GB), estado {3}." -f $juegos2.DriveLetter, ($usado / 1GB), ($usadoAntes / 1GB), $juegos2.HealthStatus)
    } else {
        Write-Host 'AVISO: la partición Juegos no aparece todavía en Windows.' -ForegroundColor Yellow
    }

    # --- 5. Arranque y ESP interna ---------------------------------------------------
    bcdedit /enum firmware | Out-File (Join-Path $out 'bcdedit-firmware-despues.txt') -Encoding utf8
    $esp = Get-Partition -DiskNumber (Get-Disk | Where-Object IsBoot).Number | Where-Object GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
    $raiz = @($esp.AccessPaths | Where-Object { $_ -like '\\?\Volume*' })[0]
    $listaDespues = Get-ChildItem -LiteralPath $raiz -Recurse -Force -File | ForEach-Object {
        $h = try { (Get-FileHash -LiteralPath $_.FullName -ErrorAction Stop).Hash } catch { '' }
        [pscustomobject]@{ Ruta = $_.FullName.Substring($raiz.Length); Bytes = $_.Length; SHA256 = $h }
    }
    $listaDespues | Export-Csv (Join-Path $out 'esp-interna-despues.csv') -NoTypeInformation -Encoding utf8
    $a = Import-Csv (Join-Path $antes 'esp-interna.csv') | Where-Object { $_.Ruta -notmatch '\\(BCD(\.LOG.*)?|BOOTSTAT\.DAT)$' }
    $b = Import-Csv (Join-Path $out 'esp-interna-despues.csv') | Where-Object { $_.Ruta -notmatch '\\(BCD(\.LOG.*)?|BOOTSTAT\.DAT)$' }
    $dif = Compare-Object $a $b -Property Ruta, Bytes, SHA256
    if ($dif) { Write-Host 'AVISO: la ESP interna ha cambiado:' -ForegroundColor Yellow; $dif | Format-Table -AutoSize | Out-String | Write-Host }
    else { Write-Host "ESP interna sin cambios ($(@($b).Count) ficheros comparados, sin contar BCD ni BOOTSTAT.DAT, que Windows reescribe al arrancar)." }
    $ordenAntes = (Get-Content (Join-Path $antes 'bcdedit-firmware.txt') -Raw) -replace '\s+', ' '
    $ordenDespues = (Get-Content (Join-Path $out 'bcdedit-firmware-despues.txt') -Raw) -replace '\s+', ' '
    if ($ordenAntes -eq $ordenDespues) { Write-Host 'Entradas y orden de arranque del firmware sin cambios.' }
    else { Write-Host 'AVISO: las entradas de arranque del firmware han cambiado; ver bcdedit-firmware-despues.txt.' -ForegroundColor Yellow }

    if ($rc -eq 0) { Write-Host 'TERMINADO correctamente.' -ForegroundColor Green } else { Write-Host "El instalador terminó con código $rc. Ver instalacion.log." -ForegroundColor Red }
} finally {
    try { Stop-Transcript | Out-Null } catch {}
}
