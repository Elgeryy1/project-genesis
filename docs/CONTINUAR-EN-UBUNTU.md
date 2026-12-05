# Seguir Project Genesis desde el Ubuntu del disco interno

Traspaso para Claude Code (o para quien siga el trabajo) al pasar de Windows al Ubuntu Desktop
instalado en el disco interno del G14 el 2026-12-05. El estado oficial sigue estando solo en
[`PROJECT_STATUS.md`](PROJECT_STATUS.md); este documento explica el contexto y lo que queda.

## Cómo empezar

1. En Ubuntu, conecta el SanDisk y ejecuta en una terminal:
   `bash /media/$USER/SANDISK/genesis/continuar-en-ubuntu.sh`
   (el mismo script está en `tools/install/ubuntu-interno/`). Instala lo básico, deja el menú
   de arranque y el reloj como deben estar, instala Claude Code, clona este repositorio en
   `~/project-genesis` y copia la memoria de Claude que había en Windows.
2. `cd ~/project-genesis && claude` y escribe: **«Lee docs/CONTINUAR-EN-UBUNTU.md y sigue»**.

## Reglas que siguen en vigor

- No tocar la BIOS, Secure Boot, OpenCore ni el orden de arranque físico del firmware.
- No borrar, redimensionar ni formatear la partición «Juegos» del SSD externo ROG.
- No desactivar protecciones (Secure Boot, firewall, etc.) para que algo funcione.
- No pedir ni manejar contraseñas: las escribe el propietario. No exponer credenciales.
- Nada de borrados permanentes sin enseñar antes la lista y tener un sí explícito.
- Descargas: solo con aprobación (los paquetes de los repositorios de Ubuntu y el instalador
  oficial de Claude Code ya están aprobados para este traspaso).
- El repositorio `Elgeryy1/project-genesis` es público desde el 2026-12-05 (decisión del
  propietario). No subir nada con datos personales, claves ni identificadores del equipo.
- **No lanzar máquinas virtuales anidadas en Windows (QEMU dentro de WSL)**: ver incidencias.
- Explicaciones al propietario: en español de España, cortas y fáciles de entender.

## Cómo ha quedado el disco interno (Fanxiang S660 2TB, NVMe)

| Partición | Tamaño | Qué es |
|---|---|---|
| 1 | 200 MB | ESP compartida: Windows, OpenCore (`EFI/OC`) y ahora `EFI/ubuntu` |
| 2 | 16 MB | Reservada de Microsoft |
| 3 | 1396 GiB | C: (Windows), NTFS, unos 507 GiB libres |
| 5 | 465,7 GiB (500 GB) | Ubuntu Desktop 26.04.1, ext4 |
| 4 | 1 GiB | Recuperación de Windows |

Lo instaló el propietario con el instalador oficial sin modificar, opción «junto a Windows».
Tras reducir C:, Windows la marca como «necesita reparación» (normal después de ntfsresize).

## Incidencias que conviene recordar

- **Primer intento (automático) interrumpido:** el instalador estaba reduciendo C: con
  ntfsresize sin mostrar progreso y se apagó a mano a los ~6 minutos. C: no llegó a cambiar de
  tamaño; Windows reparó la estructura (chkdsk /scan) y quedó sin errores. Lección: cualquier
  operación larga sobre discos tiene que enseñar progreso en pantalla.
- **Cuelgues del portátil:** 8 cuelgues totales de Windows (sin pantallazo azul) entre el 4 y
  el 5 de diciembre, casi siempre con mucho trabajo de disco: VM dentro de WSL, Contig,
  chkdsk. El SSD interno marca 0 % de desgaste y ningún error, pero **90 °C de máximo** y 51 °C
  casi en reposo. Pendiente confirmarlo desde Ubuntu con `nvme smart-log` / `smartctl`
  (temperatura real, apagados inesperados, registro de errores).
- El disco 3 de Windows avisa de identificadores duplicados (es un lector USB sin tarjeta).

## Lo que queda, en orden

1. **Comprobar el arranque:** que el menú de GRUB salga 5 s, con Ubuntu por defecto y
   Windows en la lista (`/etc/default/grub`, `update-grub`), y que en el firmware sigan
   Windows Boot Manager y OpenCore (`efibootmgr -v`, solo lectura). El script ya ajusta GRUB.
2. **Reloj:** Ubuntu en hora local del RTC (`timedatectl set-local-rtc 1`), como Windows, sin
   tocar Windows. El script ya lo hace.
3. **Salud del SSD:** `sudo nvme smart-log /dev/nvme0n1` y `sudo smartctl -a /dev/nvme0n1`.
   Si la temperatura real llega a 85-90 °C con carga, proponer soluciones (perfil de ventilador,
   disipador) antes de trabajos pesados.
4. **Reparación de C:** que Windows pase su comprobación de disco en el siguiente arranque y
   quede «correcto» (desde Windows: `chkdsk C: /scan` o el aviso del propio sistema).
5. **NVIDIA:** `ubuntu-drivers` para la RTX 5070 Laptop. Con Secure Boot pide inscribir una
   clave MOK: la contraseña y la pantalla azul de MOK las hace el propietario.
6. **Control del portátil:** `asusctl` y `supergfxctl` (asus-linux) para perfiles, ventilador
   y modo de gráficos; comprobar qué funciona en el GA403WP.
7. **Entorno de desarrollo** para este repositorio: Rust (rustup), .NET 8 SDK, ShellCheck,
   Python 3. Comprobar con `cargo test` en `services/`, `dotnet test` en `clients/` y la CI.
8. **Actualizar** `PROJECT_STATUS.md`, `CHANGELOG.md` y la hoja de ruta con lo anterior.

## Otras cosas abiertas (no urgentes)

- Hacer público el repositorio cuando el propietario lo revise. `PROJECT_STATUS.md` menciona
  la Wi-Fi del instituto y el NAS: revisar antes.
- Solicitud a Claude for Open Source: hay un borrador local (`solicitud-claude-oss.md`, fuera
  de git) en `C:\Project_Genesis` de Windows; el propietario lo completa y lo envía.
- Investigación de una distribución propia muy ligera para el anfitrión (D10, hito 12).
- Las herramientas de la instalación automática (reducción de C: con progreso en pantalla,
  pruebas en VM) están en `tools/install/interno/` de Windows, fuera de git.
