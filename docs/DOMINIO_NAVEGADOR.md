# DOMINIO_NAVEGADOR — Google Chrome aislado (Fase 1, prototipo)

Primera rebanada vertical de la idea de `WINDOWS_INTEGRATION.md` §4: una aplicación que corre en otra VM y se ve en la pantalla que compone el anfitrión, con un borde de color que pone el anfitrión y que la VM no puede falsificar. No contiene estados de requisito (ver `PROJECT_STATUS.md`).

## 1. Qué hace

```
 Escritorio del anfitrión (hoy GNOME; mañana genesis-shell)
 ┌────────────────────────────────────────────────┐
 │  ┌══ marco del dominio (sway anidado) ═══════┐ │
 │  ║ ┌──────────────────────────────────────┐  ║ │ ← borde naranja: lo dibuja
 │  ║ │ Google Chrome (dentro de la VM)           │  ║ │   el anfitrión
 │  ║ └──────────────────────────────────────┘  ║ │
 │  └═══════════════════════════════════════════┘ │
 └────────────────────────────────────────────────┘
        ▲ waypipe por vsock (puerto de la sesión)
 ┌──────┴───────────────────────────┐
 │ VM desechable: Debian 13         │  disco = capa temporal sobre la plantilla
 │ waypipe server -- google-chrome │  red   = passt (lanzado por QEMU), --no-map-gw
 └──────────────────────────────────┘
```

| Pieza | Dónde | Qué hace |
|---|---|---|
| `tools/dominios/navegador/plantilla.sh` | Anfitrión, una vez | Imagen oficial de Debian 13 genericcloud (SHA512 comprobado) + cloud-init (`user-data.yaml`): Google Chrome, waypipe, agente de QEMU; queda de solo lectura |
| `tools/dominios/navegador/genesis_navegador.py` (`genesis-navegador`) | Anfitrión, por sesión | Disco temporal, marco sway con el color, QEMU sin pantalla con red passt; al cerrar, destruye la sesión |
| `tools/dominios/navegador/demo.py` | Anfitrión | Demostración y prueba de punta a punta: abre una sesión, comprueba marco, red y aislamiento, la cierra y comprueba la limpieza |
| `genesis-navegador.service` | VM | Lee el puerto de fw_cfg, abre Google Chrome con waypipe hacia el CID 2 (anfitrión), apaga la VM al cerrarse Chrome |

## 2. Decisiones de seguridad

- **El color lo pone el anfitrión.** Cada sesión tiene su propio puerto vsock, y el marco sólo escucha en ese puerto: una ventana que llega por él es de ese dominio. La VM no elige ni el color ni el marco. El color se valida (`#rrggbb`) antes de escribirse en la configuración de sway.
- **Sin camino al anfitrión.** La red usa passt con `--no-map-gw`: la VM sale a Internet pero no puede llegar al 127.0.0.1 del anfitrión (donde escuchan `genesis-hwmgr` y `genesis-netd`). La red de usuario de QEMU (10.0.2.2 → 127.0.0.1 del anfitrión) está prohibida en las pruebas. Nada entra desde fuera (`tcp-ports=none`, `udp-ports=none`).
- **DNS de la red, no del anfitrión.** La VM pregunta directamente al servidor DNS que `systemd-resolved` usa aguas arriba (`/run/systemd/resolve/resolv.conf`); no se le abre el resolvedor del anfitrión (127.0.0.53).
- **passt lo lanza QEMU** (`-netdev passt`, QEMU ≥ 10.1): sin socket en disco y passt muere con la VM. Con un passt aparte, el perfil de AppArmor de Ubuntu no le deja crear el socket fuera de `/tmp`, en `/tmp` no acepta la conexión («Failed to add fd to epoll») y no se le pueden mandar señales para pararlo (medido el 2026-12-05).
- **Pantalla sin mostrar.** `-display none` con `bochs-display`, la tarjeta más pequeña de QEMU: con `-vga none` el núcleo de Debian se reinicia nada más salir de GRUB (medido). Nadie muestra esa salida.
- **Sin canales paralelos.** Sin SPICE, sin carpetas compartidas, sin USB, sin pantalla. Lo único que sale de la VM es el protocolo Wayland por waypipe hacia su marco.
- **Desechable.** La plantilla es de solo lectura (`chmod 444` y backing file); cada sesión escribe en una capa propia que se borra al terminar, pase lo que pase (bloque `finally`).

## 3. Límites conocidos del prototipo

- ~~Todavía no se ve dentro de Windows.~~ Hecho en la Fase 3: se abre desde Inicio de Windows (§6).
- **El marco es un sway anidado**, una ventana más del escritorio de GNOME. En la Fase 2 el marco lo dibuja `genesis-shell`, que compone la imagen de Windows y las ventanas de los dominios.
- **La VM puede llegar a la red local** (passt no filtra destinos). Pendiente: espacio de nombres de red propio con nftables, sin tocar el cortafuegos del anfitrión.
- **Portapapeles.** waypipe reenvía el protocolo completo, también `wl_data_device`; el portapapeles queda dentro del sway anidado. Hay que comprobar que no llega al de GNOME.
- **Descargas.** Se quedan en la VM y se pierden al cerrar. La cuarentena hacia Windows es la Fase 4.
- **Prototipo en Python** (herramienta); la versión de producto irá en Rust como el resto de servicios del anfitrión (ADR-0003).

## 4. Resultados

Prueba de punta a punta con `demo.py` en el G14 (Ubuntu 26.04, GNOME, QEMU 10.2.1), 2026-12-05:

| Comprobación | Resultado |
|---|---|
| Chromium arranca dentro de la VM (Fase 1; desde la Fase 3 es Google Chrome) | [MEDIDO] OK |
| La ventana llega al marco con borde de 6 px del color del dominio (árbol de sway) | [MEDIDO] OK |
| DNS e Internet (HTTPS 200) desde la VM | [MEDIDO] OK |
| Puertos de loopback del anfitrión (6) inalcanzables por la puerta de enlace y por 10.0.2.2 | [MEDIDO] OK |
| Al cerrar el marco: VM apagada, disco temporal y carpeta de la sesión borrados, sin waypipe huérfano | [MEDIDO] OK |
| El router de la LAN es alcanzable desde la VM | [MEDIDO] limitación conocida (§3) |
| Portapapeles aislado del de GNOME | [NO PROBADO] |

## 5. Uso

```sh
tools/dominios/navegador/plantilla.sh            # una vez (unos minutos)
tools/dominios/navegador/genesis-navegador       # abre una sesión
tools/dominios/navegador/genesis-navegador --dry-run
tools/dominios/navegador/demo.py                 # prueba de punta a punta (sesión real)
python3 -I -m unittest discover -s tools/dominios/navegador/tests
```

## 6. Dentro de Windows (Fase 3, 2026-12-05)

- **Google Chrome**, no Chromium.
  - Sale del repositorio oficial de Google. `plantilla.sh` descarga la clave de firma de `dl.google.com` y comprueba la huella publicada (`EB4C 1BFD 4F04 2F6D DDCC EC91 7721 F63B D38B 4796`) antes de usarla.
  - La plantilla no se publica: se genera en cada equipo.
  - Para tener las actualizaciones de seguridad de Chrome hay que rehacer la plantilla (`plantilla.sh --rehacer`).
- `genesis-navegador --shell [--oculto]`:
  - El marco flota sobre Windows dentro de `genesis-shell`.
  - El marco se arranca en dos pasos (`sh -c 'read; exec sway'`). Así su PID ya existe y la regla de `genesis-shell` queda puesta antes de que aparezca la ventana.
  - `--oculto` lo deja en el scratchpad: es la sesión de reserva de `genesis-lanzador`.
- Lo abre `genesis-lanzador` cuando Windows lo pide desde Inicio. Ver `docs/WINDOWS_INTEGRATION.md` §11.1.

## 7. Descargas en cuarentena (Fase 4, 2026-12-05)

- Lo que se descarga en Chrome aislado se copia, por el agente de QEMU, a `~/.local/share/genesis/cuarentena/<sesión>/`. La carpeta es 0700 y los ficheros 0600, con un manifiesto SHA-256. **No pasa a Windows.**
- La VM se trata como hostil: tamaños y nombres limitados y saneados, sin carpetas compartidas. Detalle en `CANAL_SEGURO.md` §3.
- ClamAV analiza cada descarga. Si está limpia, Windows enseña un aviso, «Guardar en Descargas» o «Descartar», y la descarga solo pasa si el usuario la acepta. Lo infectado se queda en la cuarentena.
- `[MEDIDO]` `prueba-e2e.py --descarga --aislamiento`: 22 de 22.
  - GNU hello 2.12 llega a la cuarentena en 1–3 s.
  - Tras pulsar «Guardar», está en Descargas de Windows con el mismo SHA-256 y la marca de la Web.
  - EICAR se bloquea.
- `genesis-navegador --sin-descargas` desactiva la recogida y `--cuarentena DIR` cambia la carpeta.
