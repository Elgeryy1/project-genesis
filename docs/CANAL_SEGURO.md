# CANAL_SEGURO — qué cruza entre dominios y cómo (Fase 4)

Estado a 2026-12-05. Las etiquetas indican cómo se sabe cada cosa:

- `[MEDIDO]`: probado en el G14.
- `[PRUEBA]`: lo cubre una prueba automática.
- `[DISEÑO]`: escrito, sin probar.

Complementa a `SECURE_BROKER.md`, que es el diseño del broker definitivo. Este
documento describe lo que hay hoy en el código.

## 1. Canales

| Canal | Entre | Transporte | Autenticación | Qué lleva |
|---|---|---|---|---|
| `genesis.sesion/v1` | Agente de Windows ↔ `genesis-lanzador` | vsock 47810, solo CID 3 | Mutua (§2): token por arranque (SMBIOS tipo 11) comparado en tiempo constante; el anfitrión es el CID 2 | Ids de aplicación, rectángulos, eventos de ventana y las descargas que el usuario acepta (§3). **Nada de imágenes, teclas ni portapapeles.** `api/sesion/genesis.sesion-v1.md` |
| `genesis.hw/v1` | G-Helper de Genesis ↔ `genesis-hwmgr` | TCP de laboratorio en loopback (producto: vsock) | Política por dominio (`policy.rs`) | Perfiles, curvas y límites. `api/hardware/` |
| waypipe | VM del navegador → marco del anfitrión | vsock, con un puerto distinto en cada sesión que se pasa por fw_cfg | El anfitrión solo escucha en el puerto de esa sesión | La imagen de la ventana de Chrome, solo hacia el anfitrión. El borde lo pone el anfitrión |
| Agente de QEMU (qga) | Anfitrión → VM del navegador | virtio-serial | Solo el anfitrión tiene el socket (0700) | Cuarentena de descargas (§3) y diagnóstico |

Ninguno escucha en la red: no hay puertos en la LAN ni en Internet.

## 2. Reglas del protocolo de sesión `[PRUEBA]`

- **Transporte: vsock.** Se eligió frente a virtio-serial, red y carpeta compartida:
  - no necesita red entre Windows y el anfitrión;
  - el kernel pone la dirección de cada extremo y una VM no puede hacerse pasar por otra;
  - `viosock` ya lo trae virtio-win.
- **Autenticación mutua.**
  - **El agente ante el anfitrión:** token de 256 bits por arranque. Llega por el SMBIOS, que solo escribe QEMU, y se compara en tiempo constante.
  - **El anfitrión ante el agente:** el agente solo conecta al CID 2. En vsock ese CID es siempre el hipervisor; ninguna VM puede tenerlo.
  - El respaldo por TCP (`10.0.2.2`) no tiene esta garantía. Es solo de laboratorio y lo anota el registro del agente.
- **Mínimo privilegio.**
  - El agente corre como el usuario (tarea «Limited»), no como SYSTEM.
  - El lanzador corre como el usuario del anfitrión, sin root.
  - El lanzador solo lee ficheros dentro de la cuarentena, abiertos con `O_NOFOLLOW`.
- **Versión explícita.** `hello.version` tiene que ser `genesis.sesion/v1`. Cualquier otra versión, o un campo de más, se rechaza (`deny_unknown_fields`).
- **Tramas limitadas.** Longitud u32 seguida de JSON de 1 a 64 KiB. Una trama más larga corta la conexión.
- **El anfitrión decide.**
  - Windows solo puede pedir aplicaciones del catálogo del anfitrión.
  - No elige el dominio, el color, la orden ni la imagen.
  - Los rectángulos se recortan a la pantalla, con un mínimo de 64×64.
- **Límites.** 5 lanzamientos por minuto y 4 ventanas abiertas.
- **Fuzzing.**
  - Rust: 20 000 entradas deterministas. Ninguna entra en pánico ni consigue autenticarse sin el token.
  - .NET: el agente valida lo que le manda el anfitrión. El fuzzing encontró un caso de UTF-8 no válido que daba `DecoderFallbackException`; corregido.
  - Python: 20 000 listados y nombres de descargas hostiles.

## 3. Descargas: cuarentena, antivirus y entrega a Windows `[MEDIDO]` `[PRUEBA]`

Lo que se descarga en Chrome aislado **no va a Windows**. `genesis-navegador`
revisa cada 2 s, por el agente de QEMU, la carpeta `~/Downloads` de la VM. Copia
cada fichero terminado (sin `.crdownload`) a:

```
~/.local/share/genesis/cuarentena/<sesión>/       (0700)
    <nombre saneado>                               (0600, nunca ejecutable)
    manifiesto.jsonl                               (nombre original, bytes, SHA-256, hora, rechazos)
```

- **La VM se trata como hostil.**
  - Las líneas del agente están limitadas a 4 MiB y cada trozo leído a 1 MiB.
  - Si la VM declara un tamaño y luego manda más, se corta.
  - Los nombres con `/`, NUL o caracteres de control se descartan.
  - El resto se sanea: sin punto inicial, sin caracteres de shell ni de control bidireccional, 120 caracteres como mucho y sin pisar otro fichero.
- **Límites.** 2 GiB por fichero, 8 GiB y 200 ficheros por sesión.
- **Al cerrar.**
  - Al cerrar el marco se hace una última revisión antes de apagar la VM.
  - Al cerrar Chrome, la VM espera 3 s antes de apagarse para que el anfitrión recoja lo último.
- **Antivirus.**
  - ClamAV (`clamscan`, paquete de Ubuntu; firmas firmadas por `freshclam`) analiza cada fichero de la cuarentena, por lotes y con `nice`.
  - Cada llamada carga las firmas: 10 s y 1 GB medidos en el G14.
  - Lo infectado se renombra a `.infectado`, se queda sin permisos (modo 000) y **no se ofrece**. Windows solo ve un aviso de «descarga bloqueada».
  - Si ClamAV no está, o el fichero supera sus límites (2000 MB), la descarga se ofrece marcada como «no analizada».
- **Entrega a Windows, solo si el usuario quiere.**
  1. `genesis-lanzador` manda `download_ready` con nombre, tamaño, SHA-256 y resultado del antivirus.
  2. El agente enseña un aviso abajo a la derecha, sin quitar el foco: «Guardar en Descargas» o «Descartar».
  3. Si el usuario acepta, el lanzador manda el fichero en trozos de 45 KiB por el mismo canal. El canal está acotado, así que un fichero grande no llena la memoria.
  4. El agente lo escribe **con los permisos del usuario** en `Descargas\nombre.genesis-parcial`. Comprueba orden, tamaño y SHA-256, y solo entonces lo renombra.
  5. Le pone la **marca de la Web** (`Zone.Identifier`, `ZoneId=3`), para que SmartScreen y Office lo traten como venido de Internet.
- **Por qué no se usa el agente de QEMU de Windows.**
  - Ese agente escribe como SYSTEM.
  - Un programa del usuario podría cambiar `Descargas` por una unión de directorios que apunte a `C:\Windows\System32`. SYSTEM escribiría allí un fichero con un nombre que eligió una web.
  - Escribir con los permisos del usuario no da más privilegios de los que ya tiene.
- **Nombres.** Se sanean dos veces, en el anfitrión y en el agente, con las mismas reglas:
  - sin `<>:"/\|?*` ni caracteres de control;
  - sin punto ni espacio al final;
  - sin nombres de dispositivo (`CON`, `COM1`…);
  - sin pisar un fichero que ya exista.
- **Pendiente** (`docs/autonomo/PENDIENTE.md`):
  - limpieza de la cuarentena;
  - `clamd` para no cargar las firmas en cada análisis.

## 4. Aislamiento medido `[MEDIDO]`

`tools/shell/prueba-e2e.py --descarga --aislamiento`: 22 de 22 en el G14
(2026-12-05). Las comprobaciones de Windows corren en la sesión del usuario: una
tarea programada sin ventana y UI Automation.

| Comprobación | Resultado |
|---|---|
| Pantalla de Windows (`screendump` de QEMU) bajo Chrome aislado | Solo el testigo: el 99 % del área es su fondo. Diferencia con lo que se ve en el anfitrión: 227/255 |
| Teclear en Chrome aislado (`wtype`) y medir `GetLastInputInfo` en Windows | 0 cambios. Control: una tecla con Windows enfocado da 1 |
| Descarga real de Chrome → cuarentena | 1,0–3,0 s, 0600, SHA-256 en el manifiesto |
| «Guardar en Descargas» (pulsado con UI Automation) | Llega con el mismo SHA-256 y `ZoneId=3` |
| EICAR en las descargas de la VM | ClamAV lo para (`Eicar-Test-Signature`), se queda en modo 000 y no entra en Windows |
| Alt+F4 en Windows con descargas pendientes | La última revisión se hace antes de apagar la VM |

No medido: que el **ratón** sobre Chrome no llegue a Windows. `wtype` solo
teclea. Por diseño, el puntero lo recibe el marco de sway que está encima y no
QEMU.

## 5. Qué no cruza nunca

- **Hacia Windows:**
  - ni imágenes de otros dominios (las dibuja el anfitrión encima);
  - ni claves (el token de sesión vale un arranque y solo autentica al agente);
  - ni ficheros sin pasar por la cuarentena y el antivirus y sin que el usuario los acepte.
- **Hacia la VM del navegador:**
  - ni carpetas compartidas;
  - ni portapapeles de SPICE;
  - ni camino al loopback del anfitrión (`--no-map-gw`, medido con 6 puertos).
