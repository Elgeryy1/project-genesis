# TEST_PLAN — experimentos, puertas y criterios de aprobación

Catálogo **único** de experimentos y puertas del proyecto. Los demás documentos citan estos identificadores; si un experimento cambia, se cambia aquí. El resultado de cada uno se anota en `PROJECT_STATUS.md` y, si cambia una decisión, en un ADR.

Reglas:
- Un experimento solo da un resultado «medido» con su registro: fecha, versión de BIOS, kernel, controladores, comandos y datos en bruto en `benchmarks/results/<fecha>-<id>/` (ver `BENCHMARKS.md`).
- Una sola pasada no valida nada. Cada experimento indica cuántas repeticiones hacen falta.
- Los umbrales son **propuestas** del equipo técnico. El propietario puede ajustarlos antes de medir, nunca después.
- La columna «Dónde» indica si hace falta arrancar Ubuntu en el G14. Esa lista completa está en `MASTER_ROADMAP.md` §3.

Dónde se ejecuta:

| Código | Entorno |
|---|---|
| WIN | Windows nativo actual del G14. Sin cambios en el sistema; solo medición |
| LAB | Cualquier equipo: código y pruebas automáticas, sin hardware ASUS |
| USB | Ubuntu 26.04 arrancado en el G14 desde un SSD externo identificado. El disco interno no se toca |
| VM | Ubuntu del G14 con KVM y una VM Windows de laboratorio en el SSD externo |

## 1. Líneas base en Windows nativo

Sin estas mediciones no se puede decir que nada virtualizado es «rápido» o «eficiente» (encargo §17 y §18).

| Id | Pregunta | Dónde | Procedimiento | Repeticiones | Resultado esperado |
|---|---|---|---|---|---|
| BASE-1 | Autonomía y consumo nativos | WIN | Batería al 100 %, con el límite al 100 % para la prueba. Medir la descarga real con `BatteryStatus.DischargeRate` (WMI) cada 5 s, no el porcentaje. Cargas: reposo con la pantalla encendida, navegación con guion, vídeo local 1080p, ofimática con guion y compilación. Combinaciones: Eco y Standard, 60 y 120 Hz, Silent y Balanced. Se mide con `tools/benchmarks/windows/Measure-GenesisBattery.ps1` | 3 por combinación | W medios por carga; horas estimadas a capacidad medida (66,7 Wh) |
| BASE-2 | Rendimiento de juego nativo | WIN | PresentMon 2 sobre una lista fija de 6 títulos (DX11, DX12, Vulkan, RT, DLSS, FG). Cada uno con escena repetible y en Turbo | 3 × 60 s por título | FPS medios, 1 % y 0,1 % low, percentil 99 de frametime (`tools/benchmarks/frametime.py`) |
| BASE-3 | CPU, almacenamiento y desarrollo | WIN | Cinebench 2026 (1 hilo y todos), compilación de `services/` en limpio, DiskSpd secuencial y 4K | 3 | Puntuación y tiempo |
| BASE-4 | Suspensión nativa | WIN | `powercfg /sleepstudy` tras 8 h de tapa cerrada; 20 ciclos de tapa | 20 | Drenaje en %/h, fallos |
| BASE-5 | Latencia de entrada y audio | WIN | Cámara de 240 fps sobre clic→destello, y bucle de audio | 20 muestras | ms |

## 2. Hardware desde Linux (Hito 1 y Hito 2)

| Id | Pregunta | Dónde | Procedimiento | Criterio de éxito | Si falla |
|---|---|---|---|---|---|
| HW-1 | ¿Qué expone el kernel de Ubuntu en este modelo? | USB | `tools/diagnostics/linux/genesis-inventory.sh` (solo lectura): grupos IOMMU, asus-nb-wmi, asus-armoury, hwmon, platform_profile, MUX, `dgpu_disable`, batería, LED y lecturas de `research/findings/ghelper-asus-linux.md` §8 | Informe completo y archivado; cada ruta del perfil `configs/hardware/ga403wp.json` marcada como presente o ausente | Ajustar el perfil y el backend antes de cualquier escritura |
| HW-2 | ¿Respeta el firmware las curvas y los límites de potencia escritos por sysfs? | USB | Con autorización de la sesión: curva = cota de `ga403wp.json` y límites dentro de rango, con el vigilante térmico de `genesis-hwmgr` activo. Carga sostenida de 10 min; leer RPM, temperatura y potencia | Valores aplicados y leídos coinciden; los límites sin curva se ignoran (comprobar `requires_fan_curve`) | Marcar la función como «Bloqueado» o «solo nativo» |
| HW-3 | Límite de carga | USB | Escribir 60, 80 y 100; verificar que la carga se detiene | Se detiene ±2 % del valor | Ídem |
| HW-4 | ¿Llegan las teclas Fn al anfitrión? | USB | `evtest` sobre el dispositivo de teclas de asus-nb-wmi: ROG, M4, ventilador, brillo y retroiluminación | Cada tecla produce un evento identificable | Documentar las que solo ve el EC |
| HW-5 | Equivalencia de modos G-Helper ↔ platform_profile | USB | Para Silent, Balanced y Turbo: potencia del APU y RPM en reposo y en carga, comparados con BASE-1 | Mismo orden de consumo y ruido que en Windows | Ajustar la correspondencia del perfil |
| HW-6 | Pantalla: frecuencia y overdrive desde el compositor | USB | Cambiar entre 60 y 120 Hz en Wayland; buscar el atributo de overdrive | Cambio sin parpadeo largo; overdrive presente o no | Marcar overdrive «no soportado en Linux» |

### 2.1 Distribución del anfitrión

El propietario decidió el 2026-12-04 usar **Ubuntu 26.04 LTS** y no comparar con Fedora (D9 en `PROJECT_STATUS.md`). Confirma ADR-0002. El experimento OS-1 que se había diseñado queda cancelado y archivado en el anexo de `research/findings/ubuntu-vs-fedora.md`.

## 3. GPU (bloqueos principales)

Mismos casos que `research/findings/gpu-virtualization.md` §13 (P1–P8), con identificadores estables:

| Id | = | Pregunta | Dónde | Criterio de éxito | Repeticiones | Si falla |
|---|---|---|---|---|---|---|
| GPU-0 | P1 | ¿Está la RTX (con su audio) sola en su grupo IOMMU sin ACS override? | USB | Sí | 1 por versión de BIOS | **Bloqueante de G1.** Sin ACS override no hay paso seguro: arquitectura F |
| GPU-1 | — | ¿Se puede conectar y desconectar la RTX en caliente a un Windows en marcha? | VM | Sin errores, sin 7f, sin reiniciar el anfitrión | 50 | Ninguna consecuencia: fuera del camino crítico (ADR-0011) |
| GPU-2 | P3+P4 | ¿Se suelta y se reutiliza la RTX tras apagar la VM sin reiniciar el portátil? | VM | 20 arranques y paradas limpios + 3 `destroy` forzados sin «not ready 65535 ms» ni cabecera 7f; GPU usable al arrancar de nuevo. Si falla, ¿la recupera un ciclo de `dgpu_disable`? | 20 + 3 | Peldaño de retirada: RTX una vez por arranque |
| GPU-3 | P2+P5 | ¿Con `dgpu_disable=1` sale del bus y baja el consumo? ¿Llega a D3cold ligada a vfio-pci y sin VM? | USB | Consumo de la plataforma igual que Eco nativo ±0,5 W | 10 | Apagar con `dgpu_disable` siempre que no haya VM |
| GPU-4 | P6 | Ciclo de suspensión: apagar la VM, Eco, s2idle, reanudar, encender RTX | VM | 10/10 sin fallos, reanudación del anfitrión ≤ 5 s | 10, después 50 | G3 no pasa |
| GPU-5 | P7 | Looking Glass en el panel a 2880×1800 y 120 Hz (B7 con dummy y B8-rc1 IDD) | VM | UPS estables a 120, latencia añadida ≤ 1 fotograma (8,3 ms), 30 min sin cortes | 3 × 30 min | Monitor externo como vía principal |
| GPU-6 | — | Monitor externo en HDMI y USB-C derecho manejado por la VM de juego | VM | Imagen nativa, VRR activo, conexión y desconexión con la VM en marcha | 10 | Solo Looking Glass |
| GPU-7 | — | Rendimiento del Windows con la RTX por VFIO frente a BASE-2 | VM | Ver G2 | 3 × 60 s por título | Ver G2 |
| GPU-8 | P8 | Reproducibilidad: kernel, firmware y controlador fijados | VM | Repetir GPU-2 y GPU-7 tras un reinicio con las mismas versiones da el mismo resultado ±3 % | 1 | Revisar fuentes de variación |

## 4. Energía

| Id | Pregunta | Dónde | Procedimiento | Criterio |
|---|---|---|---|---|
| PWR-1 | Consumo del anfitrión Ubuntu en reposo con la RTX fuera del bus | USB | Misma metodología que BASE-1 leyendo `power_now` de BAT1; pantalla al mismo brillo medido con luxómetro | ≤ BASE-1 reposo + 0,5 W |
| PWR-2 | Coste del compositor y de los servicios de Genesis | USB | PWR-1 con y sin `genesis-shell`, `genesisd`, `genesis-hwmgr` y `genesis-broker` | ≤ 0,5 W en total |
| PWR-3 | **Coste de Windows sin GPU física**, dibujado por software y compuesto por el anfitrión | VM | Cargas de BASE-1 en la VM Personal a 60 y 120 Hz | Ver G4. Es el bloqueo de autonomía más importante |
| PWR-4 | Coste de la RTX encendida sin VM, con VM en reposo y con VM jugando | VM | `power_now` + `nvidia-smi` en el invitado | Documentar W; decide si Optimized la deja encendida con cargador |
| PWR-5 | Cada dominio adicional: Work, AI y Disposable en reposo | VM | Delta de `power_now` al arrancar cada uno | Documentar W por dominio |

## 5. Recursos, seguridad, estabilidad y experiencia

| Id | Pregunta | Dónde | Criterio |
|---|---|---|---|
| E5 | Reparto de núcleos Zen 5/Zen 5c (`genesis-core::topology`) frente a sin fijar | VM | El 1 % low de GPU-7 mejora o no empeora; ningún hermano SMT compartido entre dominios |
| E6 | Reserva real de memoria del anfitrión y sobrecarga por VM | VM | Medir y sustituir las cifras [INF] de `genesis-core::admission` |
| E-UX1 | Tiempo para entrar en modo juego (perfil «Juego», fase 1) y para volver | VM | < 45 s y < 30 s |
| SEC-1 | Aislamiento DMA e IOMMU estricto (`iommu=pt` no se usa en el anfitrión) | USB | IOMMU activo en modo estricto; DMA de los puertos USB4 protegido |
| SEC-2 | Suplantación de identidad por vsock: otra VM usa el CID o el token de Personal | VM | Rechazado y auditado |
| SEC-3 | Fuzzing del broker y de `genesis-hwmgr` con entradas aleatorias y mutadas | LAB | 24 h sin pánicos, sin escrituras fuera de rango y sin cambios de estado no auditados |
| SEC-4 | Un Windows con privilegios de administrador intenta superar los límites térmicos o de potencia | VM | Todas las peticiones fuera de la envolvente se rechazan; el vigilante térmico actúa |
| STAB-1 | Tapa: cerrar y abrir con Windows en marcha | VM | 50/50 sin fallos; Windows usable ≤ 10 s tras abrir |
| STAB-2 | Monitores: conectar y desconectar en USB4 izquierdo, HDMI y USB-C derecho | VM | 20/20 por puerto |
| STAB-3 | Cargador: 50 conexiones y desconexiones con Optimized y la política automática | VM | Sin oscilación (histéresis), sin pérdida de trabajo |
| STAB-4 | Wi-Fi y Bluetooth tras suspender | VM | Recuperados ≤ 10 s en 20/20 |
| STAB-5 | Reiniciar Windows sin reiniciar el anfitrión | VM | 20/20 |
| STAB-6 | Prueba de resistencia: una semana de uso real | VM | Cero pérdidas de datos; incidencias registradas en `PROJECT_STATUS.md` |

## 6. Pruebas automáticas que ya existen

| Componente | Qué cubre | Cómo ejecutarlas | Resultado el 2026-12-04 |
|---|---|---|---|
| `genesis-common` | Tramas acotadas, identificadores, nombres estables | `cargo test -p genesis-common` | 6 pruebas, pasan |
| `genesis-hwmgr` | Protocolo, validación contra el perfil, autorización, idempotencia, limitación de frecuencia, auditoría, reversión ante fallos, recorte con batería, vigilante térmico, coordinador de GPU (incluida la cuarentena), backend sysfs sobre árbol falso | `cargo test -p genesis-hwmgr` | 45 pruebas, pasan |
| `genesis-core` | Invariantes de arrendamiento de la RTX (incluida una prueba con 200 secuencias aleatorias), admisión de memoria, diario y conciliación con todos los tipos de transacción, reparto de núcleos con topología de Linux | `cargo test -p genesis-core` | 20 pruebas, pasan |
| `genesis-broker` | Saneado hacia más confianza con destino conservado, notificaciones por el anfitrión, bóveda cerrada, URL, origen del transporte, permisos por instancia y arranque, nombres de fichero | `cargo test -p genesis-broker` | 12 pruebas, pasan |
| Servidor de laboratorio | Extremo a extremo por TCP local con `tools/hwmgr-client/hwclient.py` | Ver `DEVELOPMENT_GUIDE.md` | Probado a mano el 2026-12-04 |

Todas son pruebas de lógica sin hardware. Demuestran que el código hace lo que dice el diseño, no que el diseño funcione en el G14.

## 7. Puertas

Una puerta agrupa experimentos y decide si se sigue. Se fusionan las puertas G1–G5 de la investigación A con los umbrales de B.

| Puerta | Experimentos | Mínimo para continuar | Objetivo | Si no se alcanza |
|---|---|---|---|---|
| **G1 Aislamiento** | GPU-0, SEC-1, SEC-2 | RTX en grupo propio sin ACS override; IOMMU estricto; identidad no suplantable | — | Arquitectura F (ADR-0009) |
| **G2 Rendimiento** | BASE-2, GPU-7, GPU-5, E5 | FPS medios ≥ 85 % y 1 % low ≥ 80 % del nativo en la mediana de los títulos; latencia añadida ≤ 1 fotograma | ≥ 95 % (aspiración del encargo) | Si < 70 %: juego virtualizado descartado; Consola nativa como vía de juego |
| **G3 Portátil** | GPU-4, STAB-1…5 | 50/50 ciclos de tapa y 10/10 de suspensión con VM de juego; cero cuelgues del anfitrión | Reanudación ≤ 5 s | Peldaño F |
| **G4 Autonomía** | BASE-1, PWR-1…3 | Autonomía en uso ligero (navegación + ofimática) ≥ 80 % de la nativa en Eco | ≥ 90 % | Si < 65 %: Windows por software no sirve con batería; perfil de arranque nativo para batería o F |
| **G5 G-Helper** | HW-1…6, pruebas del fork | Todas las funciones obligatorias que el modelo soporta en nativo funcionan desde el fork virtualizado o tienen alternativa documentada; respuesta < 200 ms | Paridad completa | Las que falten se marcan «Bloqueado» con motivo |

## 8. Criterios para aprobar o rechazar cada arquitectura

Encargo §27, punto 17. Una arquitectura se **aprueba para uso diario** solo si pasa las puertas de su fila. Se **rechaza** si falla una puerta marcada como eliminatoria.

| Arquitectura | Puertas necesarias | Eliminatoria |
|---|---|---|
| Hipótesis §5 (fase 1: un Windows, perfil «Juego» en frío) | G1, G2 mínimo, G3, G4 mínimo, G5 | G1, G4 |
| Hipótesis §5 (fase 2: Personal + Gaming separadas) | Las anteriores + GPU-2 + segunda licencia + E6 | GPU-2 |
| B pura (siempre con la RTX en Windows) | G1, G2, G3 | G4 (la RTX encendida siempre) |
| A (Windows dueño del panel por MUX) | — | Requisito 2.5 (no apaga la RTX) y camino de confianza |
| D (las dos GPU al invitado) | — | El anfitrión se queda sin pantalla |
| F (Windows nativo + Hyper-V + servicios remotos) | G5 nativa | — |
| Consola nativa (ADR-0012) | Decisión del propietario | — |

## 9. Seguridad de las pruebas en el equipo

- Antes de usar un disco externo: comprobar modelo, número de serie y tamaño con `lsblk -o NAME,MODEL,SERIAL,SIZE` y con el propietario. Nunca se escribe en el NVMe interno.
- Al instalar Ubuntu en el SSD externo (R23): elegir como destino solo el espacio libre de ese disco, con su propia partición de arranque; antes, guardar desde Windows el orden de arranque y la lista de la ESP interna (`hardware/g14-ga403wp/boot/`); después, comprobar que la ESP interna no ha cambiado y que Windows Boot Manager sigue el primero.
- Ninguna prueba escribe en el EC, cambia el BIOS, las claves de Secure Boot ni el MUX sin una autorización explícita de esa sesión.
- Las escrituras de HW-2 se hacen con el vigilante térmico activo y con valores dentro de la cota medida de G-Helper (curvas Silent del propietario como mínimo).
- No se usa ACS override, `allow_unsafe_interrupts`, `kvm.ignore_msrs` para ocultar el hipervisor ni la desactivación de VBS en el invitado (ADR-0007).
