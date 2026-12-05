# genesis.sesion/v1 — agente de Windows ↔ genesis-lanzador

Canal entre el agente de sesión de Windows (`clients/genesis-agente`) y el
lanzador del anfitrión (`services/genesis-lanzador`). Lo usan los accesos de
Inicio de las aplicaciones aisladas («Chrome (aislado)») y las ventanas testigo.

**Principio:** el anfitrión decide y dibuja; Windows solo pide. Por este canal
no pasan imágenes, teclas ni contenido del portapapeles. Pasan identificadores,
rectángulos, eventos de ventana y, solo si el usuario las acepta, las descargas
que han superado la cuarentena y el antivirus del anfitrión (`docs/CANAL_SEGURO.md` §3).

## Transporte

| | |
|---|---|
| Producto | virtio-vsock. El anfitrión escucha en el puerto **47810** y solo acepta el **CID 3** (la VM de Windows) |
| Laboratorio | TCP en loopback (`genesis-lanzador --tcp 127.0.0.1:47810`); desde la VM se ve como 10.0.2.2 |
| Trama | u32 big-endian con la longitud, seguido de JSON UTF-8 de 1 a 65 536 bytes (`genesis-common`) |

En Windows, `viosocklib` (virtio-win) solo admite **E/S síncrona**. `ConnectAsync`
falla con `ProtocolNotSupported` y la E/S solapada de `NetworkStream` también
falla [MEDIDO 2026-12-05]. El agente usa `Socket.Connect` y `SocketSyncStream`
(`Genesis.HardwareClient.Transport`).

## Autenticación

- `genesis-windows` genera un **token por arranque**: 32 bytes aleatorios en 64
  caracteres hexadecimales en minúscula.
- Al anfitrión le llega en `$XDG_RUNTIME_DIR/genesis/token`, con permisos 0600.
- A la VM le llega en el **SMBIOS tipo 11** (`genesis-token:<hex>`), que se pasa
  por fichero (`path=`) para que no aparezca en la línea de órdenes.
- El agente lo lee con `GetSystemFirmwareTable('RSMB')`.
- El primer mensaje tiene que ser `hello` con el token correcto, que se compara
  en tiempo constante. Si no, el anfitrión responde `unauthorized` y cierra.
- El token se borra cuando QEMU termina.

## Mensajes del agente (`DelAgente`)

| type | Campos | Qué hace |
|---|---|---|
| `hello` | `version` = `genesis.sesion/v1`, `token`, `screen` {w,h} | Saludo. La pantalla de Windows se usa para traducir coordenadas |
| `launch_app` | `app_id` (`^[a-z0-9][a-z0-9-]{0,31}$`) | Pide abrir una aplicación **del catálogo del anfitrión** |
| `window_event` | `id`, `event` ∈ raise, minimize, restore, close, covered, uncovered | Se ha activado, minimizado, restaurado o cerrado el testigo en Windows. `covered`: otra ventana de Windows lo tapa (la de delante lo pisa, o cualquiera tapa ≥ 10 %) y el anfitrión esconde el marco. `uncovered`: el marco vuelve a su sitio sin quitar el foco a Windows |
| `window_moved` | `id`, `rect` {x,y,w,h} | Nueva área de cliente del testigo, en píxeles de Windows. El anfitrión la recorta a la pantalla, la rechaza si queda por debajo de 64×64 y lleva allí el marco |
| `download_decision` | `id`, `accept` (bool) | El usuario ha pulsado «Guardar en Descargas» o «Descartar» (o ha cerrado el aviso) |
| `ping` | — | Responde `pong` |

Los campos de más hacen que se rechace el mensaje (`deny_unknown_fields`).

## Mensajes del anfitrión (`AlAgente`)

| type | Campos |
|---|---|
| `welcome` | `version`, `apps` [{`app_id`, `name`, `domain`, `color` #rrggbb}] |
| `window_opened` | `id`, `app_id`, `name`, `domain`, `color`, `rect` (dónde está el marco, en píxeles de Windows) |
| `window_closed` | `id` |
| `download_ready` | `id`, `name` (ya válido en Windows), `size` (≤ 2 GiB), `sha256` (64 hex), `scan` ∈ clean, unscanned |
| `download_blocked` | `name`, `threat` (firma del antivirus): no se ofrece |
| `download_chunk` | `id`, `offset`, `data` (base64, ≤ 45 KiB decodificados): en orden y solo tras `download_decision` con `accept: true` |
| `download_end` | `id`: el agente comprueba tamaño y SHA-256 antes de dejar el fichero |
| `download_aborted` | `id`: el agente borra lo recibido |
| `error` | `code` ∈ bad_request, unauthorized, unknown_app, unknown_window, rate_limited, too_many_windows, launch_failed, unknown_download; `message` |
| `pong` | — |

El agente valida todo lo que recibe: colores, identificadores, nombres sin
caracteres de control y rectángulos dentro de ±16384.

## Límites

- 5 lanzamientos por minuto.
- 4 ventanas abiertas a la vez.
- 32 descargas ofrecidas sin respuesta; al llegar a ese número, caduca la más vieja.
- El catálogo solo lo define el anfitrión. Windows no puede añadir aplicaciones
  ni elegir dominio, color u orden.

## Pruebas

- Rust: `cargo test -p genesis-lanzador`. Incluye un fuzz determinista de 20 000
  entradas y una prueba de integración por TCP con un navegador falso.
- .NET: `dotnet test clients/genesis-agente/tests/Genesis.SessionClient.Tests`.
- De extremo a extremo en el G14: `tools/shell/prueba-e2e.py --descarga --aislamiento` (22 de 22).
