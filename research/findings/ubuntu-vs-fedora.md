# Ubuntu 26.04 LTS frente a Fedora 45 como Management OS

Fecha: 2026-12-04. Pregunta del propietario: ¿no sería mejor otra distribución que Ubuntu para el anfitrión? Este informe compara con Fedora, que es la alternativa seria. Las distribuciones «más ligeras» se descartaron en la conversación previa: el consumo de memoria lo dominan las VM y no la distribución, y la mayoría pierde Secure Boot con las claves de fábrica.

> **Decisión del propietario (2026-12-04, D9):** se usa Ubuntu 26.04 LTS y no se compara con Fedora. OS-1 queda cancelado; su diseño se conserva en el anexo por si algún día se reabre la cuestión.

Etiquetas: **[DOC]** documentación o código oficial, **[COM]** prensa o comunidad, **[INF]** inferencia propia sin verificar, **[MED]** medido en el G14. Aquí no hay nada [MED]: la medición es OS-1 (`docs/TEST_PLAN.md` §2.1).

## 1. Respuesta corta

- Lo que de verdad importa para Genesis es el **kernel**, no la distribución:
  - Linux 7.4 trae la protección que impide apagar la RTX en uso y el atributo `dgpu_power_state` (`research/findings/ghelper-asus-linux.md` §5.2 y §5.5);
  - Linux 7.3 trae el bloqueo de PPT sin curva de ventilador.
- **Fedora 45 llegará antes a 7.4**, previsiblemente semanas después de su publicación [INF]. Ubuntu 26.04 sale con 7.0, y su HWE probablemente no tenga 7.4 hasta la versión puntual de agosto de 2027 [INF].
- **Ubuntu 26.04 gana en soporte:** 5 años, frente a unos 13 meses de cada versión de Fedora. Además, es lo que pide el encargo.
- El código de Genesis no depende de la distribución:
  - Rust, libvirt y sysfs;
  - `genesis-hwmgr` no usa `asusctl`.
  
  Cambiar de base es barato **antes** del Hito 2 y caro después.
- **Propuesta:** mantener Ubuntu por defecto (ADR-0002) y decidir con OS-1 en el Hito 1, antes de escribir en el hardware (decisión D9 del propietario). Los criterios están fijados de antemano en `TEST_PLAN.md` §2.1.

## 2. Comparación

| Aspecto | Ubuntu 26.04 LTS | Fedora 45 | Fuente |
|---|---|---|---|
| Kernel al publicarse | 7.0 | 7.2.15 (publicada el 2026-11-03); 7.3 por actualizaciones | [COM] Ubuntu Discourse; Phoronix |
| Linux 7.4 | Previsto hacia el 2026-12-20 (7.4-rc5 publicado). Ubuntu 26.10 lleva 7.3. En 26.04, el HWE de 26.04.2 tomaría el kernel de 26.10 (7.3), y 7.4 o posterior llegaría con 26.04.3 [INF] | Fedora suele pasar sus versiones estables al kernel nuevo unas semanas después de publicarse [INF, práctica habitual] | [COM] Phoronix; [COM, no verificado] tabla de versiones puntuales de ubuntu.fan |
| Soporte del proyecto asus-linux | Sin guía oficial | **Distribución recomendada**; `asusctl` desde COPR `lukenukem/asus-linux` | [COM] asus-linux.org |
| Secure Boot con claves de fábrica | Sí (shim firmado con la CA de terceros de Microsoft) | Sí, igual | [DOC] |
| Módulos fuera del árbol | DKMS + MOK | akmods + MOK | [DOC] Genesis no necesita ninguno en el anfitrión: la RTX va a `vfio-pci`, que está en el árbol [INF] |
| Ventana de soporte | 5 años (más con Ubuntu Pro) | Unos 13 meses por versión: un salto de versión del anfitrión al año, como mínimo | [DOC] ciclos de publicación de las dos |
| Control de acceso obligatorio | AppArmor; libvirt con sVirt sobre AppArmor | SELinux; libvirt con sVirt sobre SELinux, más maduro y estricto | [DOC] |
| Perfiles de energía | power-profiles-daemon | tuned con tuned-ppd (desde Fedora 41) | [DOC, no verificado en esta sesión] propuesta de cambio de Fedora |
| initramfs (atar `vfio-pci` al arranque) | initramfs-tools | dracut | [DOC] |
| Variante inmutable | Ubuntu Core Desktop apunta a 28.04 | Atomic (rpm-ostree) estable; imágenes selladas con bootc en pruebas | [COM] `competitive-and-agents.md` §2.9; Fedora Magazine |
| Memoria del anfitrión | Instalación mínima sin escritorio | Instalación mínima sin escritorio | Diferencia esperada de cientos de MB como mucho, frente a 8–16 GB por VM Windows [INF]. Se mide en OS-1b |
| Consumo en reposo | Sin datos del G14 | Sin datos del G14 | No hay comparaciones publicadas para este modelo. Se mide en OS-1a |

## 3. Qué pesa en cada lado

**A favor de Fedora**
- Kernel más reciente sin salir de los repositorios firmados. Ese kernel tiene las dos barreras de la RTX y el bloqueo de PPT (R21 en `RISKS.md`).
- Es la distribución que usa y prueba la comunidad asus-linux. Los fallos de `asus-armoury` en modelos nuevos suelen detectarse y arreglarse antes ahí [INF].
- SELinux con sVirt aísla mejor los procesos QEMU entre dominios [INF; lo comprueba SEC-2].
- Tiene un camino estable a un anfitrión inmutable (Atomic) que encaja con el Hito 10.

**A favor de Ubuntu**
- El encargo pide partir de Ubuntu LTS. ADR-0002 ya está aceptada para el laboratorio.
- 5 años de soporte. Un anfitrión «casi invisible» que salta de versión cada año es un riesgo de regresiones en la suspensión, VFIO y el MUX, y un trabajo recurrente.
- La protección del kernel 7.4 ya está duplicada en espacio de usuario (`genesis-hwmgr` y la máquina de arrendamiento; ver `GPU_SWITCHING.md`). El kernel antiguo es una barrera menos, no un agujero.
- Las herramientas y la documentación del proyecto ya se escriben para Ubuntu.

**Ninguna de las dos decide**
- **El tamaño del sistema.** Las dos se instalan sin escritorio, y el compositor de Genesis es el mismo en las dos.
- **Los juegos.** Corren en Windows; la distribución del anfitrión solo afecta a VFIO y al kernel.

## 4. Qué cambiaría si gana Fedora

- Se escribe un ADR nuevo que sustituye a ADR-0002 (las ADR no se reescriben). Se actualizan `HARDWARE_COMPATIBILITY.md`, `DEVELOPMENT_GUIDE.md` y la columna «Dónde» de `TEST_PLAN.md`.
- `configs/`: paquetes con dnf en lugar de apt, dracut en lugar de initramfs-tools y perfiles de SELinux en lugar de AppArmor.
- El código no cambia. `genesis-inventory.sh` y `measure-idle.sh` ya leen os-release y funcionan en las dos.
- El plan de imagen del Hito 10 (mkosi y systemd-sysupdate) admite Fedora como base [DOC, ParticleOS].

## 5. Fuentes

- [COM] Ubuntu 26.04 sale con Linux 7.0: https://discourse.ubuntu.com/t/26-04-lts-resolute-raccoon-shipping-with-the-final-7-0-linux-kernel/80838
- [DOC] Anuncio de Ubuntu 26.04 LTS: https://canonical.com/blog/canonical-releases-ubuntu-26-04-lts-resolute-raccoon
- [COM] Ubuntu 26.10 con Linux 7.3: https://www.phoronix.com/news/Ubuntu-26.10-With-Linux-7.3
- [COM, no verificado] Tabla de versiones puntuales y kernels HWE: https://ubuntu.fan/en/docs/ref/changelog/point-releases
- [COM] Fedora 45 publicada: https://www.phoronix.com/news/Fedora-45-Released
- [COM] Calendario de Linux 7.4: https://www.phoronix.com/news/Linux-7.4-rc5-Released
- [COM] Guía de Fedora de asus-linux: https://asus-linux.org/guides/fedora-guide/
- [COM] Instalación de `asusctl`: https://asus-linux.org/guides/asusctl-install/
- [COM] Imágenes selladas de Fedora Atomic en pruebas: https://fedoramagazine.org/sealed-atomic-desktops-test-images/
- [DOC, no verificado en esta sesión] Ciclo de vida de Fedora: https://docs.fedoraproject.org/en-US/releases/lifecycle/
- [DOC, no verificado en esta sesión] Ciclo de publicación de Ubuntu: https://ubuntu.com/about/release-cycle
- [DOC] Protecciones de `dgpu_disable` en 7.4 y bloqueo de PPT en 7.3: `research/findings/ghelper-asus-linux.md` §5.2, §5.5 y §8

## Anexo: experimento OS-1 (cancelado el 2026-12-04, D9)

Copiado de `docs/TEST_PLAN.md` §2.1 tal como estaba al cancelarse. Las rutas relativas se refieren a `docs/`.

ADR-0002 eligió Ubuntu 26.04 para el laboratorio, y el encargo pide partir de Ubuntu LTS. Fedora es la alternativa seria: el proyecto asus-linux la recomienda, y llega antes a los kernels con las protecciones de la dGPU. Contexto y fuentes en `research/findings/ubuntu-vs-fedora.md`. OS-1 decide con datos del G14 si se mantiene Ubuntu. Los umbrales, los eliminatorios y la regla de decisión de esta sección los **confirmó el propietario el 2026-12-04**, antes de medir (regla general de este plan): no se cambian a la vista de los datos.

**Preparación.** Se hace en el entorno USB2 (los dos sistemas en el SSD externo; ver la tabla de abajo):
- Las dos distribuciones se instalan sin escritorio, con sus kernels de serie firmados (sin mainline ni módulos externos) y sin `asusctl` ni `supergfxctl`, porque Genesis los sustituye por `genesis-hwmgr`.
  - Ubuntu 26.04: Server en su variante mínima.
  - Fedora 45: «Minimal Install» de Everything.
- Mismo SSD externo. Se instalan una tras otra o en dos SSD identificados, y nunca en el NVMe interno.
- Se mide en consola (TTY), sin compositor. El coste del compositor se mide después, en PWR-2.
- Mismo estado de la máquina en los dos sistemas:
  - RTX en Eco (`dgpu_disable=1`, el mismo que deja Windows);
  - el mismo valor de brillo;
  - Wi-Fi asociada y sin tráfico;
  - Bluetooth apagado;
  - BIOS sin cambios.
- **Riesgo R23:** el instalador de cada distribución añade una entrada de arranque a la NVRAM y puede ponerla la primera. Algunos, además, ponen el cargador en la primera ESP que encuentran, que sería la del disco interno. Por eso:
  - como destino se elige solo el SSD externo, con su propia ESP;
  - antes de instalar se anota el orden de arranque (`efibootmgr -v`, solo lectura) y se lista la ESP interna desde Windows;
  - después se comprueba que la ESP interna no ha cambiado y que Windows Boot Manager sigue siendo el primero; si no lo es, se restaura con el propietario delante.

| Id | Medida | Cómo | Repeticiones por sistema |
|---|---|---|---|
| OS-1a | Consumo en reposo con batería | `tools/benchmarks/linux/measure-idle.sh`, 30 min con muestras cada 5 s; se descartan los 5 primeros minutos. Solo vale con el cargador desconectado y la RTX fuera del bus, y el script lo comprueba | 3 |
| OS-1b | Memoria del anfitrión tras arrancar | `MemTotal − MemAvailable` a los 5 min del arranque, antes y después de arrancar `libvirtd`/`virtqemud`. El script lo registra en `contexto.json` y en la columna `mem_usada_kib` | 3 arranques |
| OS-1c | Tiempo de arranque | `systemd-analyze` (firmware, cargador, kernel y espacio de usuario). El script lo guarda | 5 |
| OS-1d | Actividad en reposo | Porcentaje de CPU ocupada, interrupciones y cambios de contexto por segundo, de las mismas muestras de OS-1a | Las de OS-1a |
| OS-1e | Suspensión s2idle | Tapa cerrada 10 min. Se hace una muestra suelta (`measure-idle.sh -n`) antes y otra después, y se calcula el drenaje en %/h con `energy_now` y los fallos de `/sys/power/suspend_stats` | 20 |
| OS-1f | Hardware visible | HW-1 (`genesis-inventory.sh`) en cada sistema: claves del perfil presentes o ausentes y grupo IOMMU de la RTX | 1 |
| OS-1g | VFIO | Con autorización de la sesión: atar la RTX a `vfio-pci` desde el arranque con la herramienta de initramfs de cada sistema (initramfs-tools frente a dracut). Comprobar que después sigue llegando a D3cold | 3 arranques |
| OS-1h | Arranque seguro | Secure Boot activado con las claves de fábrica (CA de terceros de Microsoft), sin MOK, y `lockdown` en modo `integrity` o superior. Lo recoge HW-1 | 1 |
| OS-1i | Mantenimiento | Trabajo de mesa, con fuentes:<br>- kernel ≥ 7.4 firmado en los repositorios estables, y en qué fecha;<br>- ventana de soporte;<br>- cadencia de saltos de versión;<br>- actualizaciones atómicas con vuelta atrás;<br>- perfiles sVirt de SELinux o AppArmor para QEMU | — |

Si las dos distribuciones dejan `platform_profile` o EPP distintos por defecto (power-profiles-daemon en Ubuntu, tuned-ppd en Fedora), se mide primero con el valor de serie de cada una. Después se repite OS-1a con los dos alineados mediante su propia herramienta (`powerprofilesctl` y `tuned-adm`); esa segunda pasada necesita autorización de la sesión. El script registra los dos valores, así que la diferencia queda a la vista.

**Eliminatorios** para cualquiera de las dos:
- arrancar con Secure Boot y las claves de fábrica;
- tener las claves del perfil que necesita G5;
- s2idle en ≥ 19 de 20 ciclos sin que se cuelgue el anfitrión;
- `vfio-pci` atado en 3 de 3 arranques.

**Regla de decisión.** Ubuntu se mantiene, porque es lo que pide el encargo y lo que fija ADR-0002, salvo que se cumpla una de estas:
1. Ubuntu falla un eliminatorio y Fedora no.
2. En OS-1a, Fedora consume menos por el mayor de estos dos márgenes: 0,5 W o el 5 %. Además, los rangos de las tres repeticiones no pueden solaparse.
3. En OS-1e, Fedora tiene menos fallos, o drena al menos 0,5 %/h menos.
4. Una clave que G5 necesita solo aparece con el kernel de Fedora.
5. Para cuando el Hito 5 necesite la protección de la dGPU de Linux 7.4 (`GPU_SWITCHING.md`), Fedora tiene un kernel ≥ 7.4 firmado y estable y Ubuntu 26.04 no, ni siquiera con HWE.

La memoria (OS-1b) solo decide si la diferencia es ≥ 500 MiB. El arranque (OS-1c) no decide por sí solo. Si hay empate, gana Ubuntu, porque su soporte es de 5 años frente a unos 13 meses de Fedora y supone menos saltos de versión del anfitrión. Que Fedora gane abre una decisión del propietario (D9 en `PROJECT_STATUS.md`) y un ADR nuevo que sustituya a ADR-0002. OS-1 no cambia la base por sí solo.

`tools/benchmarks/os_compare.py` resume las carpetas de resultados y aplica los puntos 2 y 3 y el umbral de memoria. Los demás puntos se valoran a mano.
