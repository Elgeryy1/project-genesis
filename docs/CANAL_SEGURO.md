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
| `genesis.sesion/v1` | Agente de Windows ↔ `genesis-lanzador` | vsock 47810, solo CID 3 | Token por arranque (SMBIOS tipo 11) comparado en tiempo constante | Ids de aplicación, rectángulos y eventos de ventana. **Nada de imágenes, teclas, portapapeles ni ficheros.** `api/sesion/genesis.sesion-v1.md` |
| `genesis.hw/v1` | G-Helper de Genesis ↔ `genesis-hwmgr` | TCP de laboratorio en loopback (producto: vsock) | Política por dominio (`policy.rs`) | Perfiles, curvas y límites. `api/hardware/` |
| waypipe | VM del navegador → marco del anfitrión | vsock, con un puerto distinto en cada sesión que se pasa por fw_cfg | El anfitrión solo escucha en el puerto de esa sesión | La imagen de la ventana de Chrome, solo hacia el anfitrión. El borde lo pone el anfitrión |
| Agente de QEMU (qga) | Anfitrión → VM del navegador | virtio-serial | Solo el anfitrión tiene el socket (0700) | Cuarentena de descargas (§3) y diagnóstico |

Ninguno escucha en la red: no hay puertos en la LAN ni en Internet.

## 2. Reglas del protocolo de sesión `[PRUEBA]`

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

## 3. Cuarentena de descargas `[MEDIDO]` `[PRUEBA]`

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
- **Pendiente** (`docs/autonomo/PENDIENTE.md`):
  - análisis antivirus;
  - entregar a Windows, por un canal propio, solo lo que el usuario apruebe;
  - aviso en Windows de que hay una descarga nueva.

## 4. Qué no cruza nunca

- **Hacia Windows:**
  - ni imágenes de otros dominios (las dibuja el anfitrión encima);
  - ni claves (el token de sesión vale un arranque y solo autentica al agente);
  - ni ficheros sin pasar por la cuarentena.
- **Hacia la VM del navegador:**
  - ni carpetas compartidas;
  - ni portapapeles de SPICE;
  - ni camino al loopback del anfitrión (`--no-map-gw`, medido con 6 puertos).
