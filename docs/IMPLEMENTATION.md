# IMPLEMENTATION — plan de implementación por paquetes de trabajo

Cómo se construye Genesis: qué se hace en cada paquete, con qué entradas, qué produce y cuándo se considera terminado. **Cuándo** se hace cada cosa y qué puerta hay que pasar para seguir está en `MASTER_ROADMAP.md`; los experimentos y umbrales, en `TEST_PLAN.md`; el estado de cada paquete y requisito, solo en `PROJECT_STATUS.md`. Este documento no fija fechas.

Sigue ADR-0009: la **línea S** (servicios portables) se desarrolla sin el G14 y sirve para cualquier peldaño de la escalera de retirada; la **línea H** (hardware) necesita el G14 y avanza solo pasando puertas. La columna «G14 con Ubuntu» indica si el paquete exige arrancar Ubuntu en el portátil desde el SSD externo (`MASTER_ROADMAP.md` §3).

Reglas comunes a todos los paquetes:

- Un paquete está terminado cuando cumple su criterio **y** sus pruebas automáticas pasan en la integración continua. Documentarlo no lo termina.
- Rust estable para los servicios del anfitrión, C# para Windows y Python solo para herramientas (ADR-0003). Sin dependencias nuevas sin motivo escrito.
- Nada debilita el aislamiento (ADR-0007). Ninguna escritura en el hardware fuera de una sesión autorizada.
- Si un paquete cambia una decisión, primero va el ADR.

## 1. Punto de partida (2026-12-04)

Lo que ya existe y se ha comprobado al redactar este documento (detalles y órdenes en `DEVELOPMENT_GUIDE.md`):

| Pieza | Ruta | Comprobación |
|---|---|---|
| Lógica de `genesis-common`, `genesis-hwmgr`, `genesis-core` y `genesis-broker` | `../services/` | `cargo test --workspace`: 83 pruebas pasan; clippy y rustfmt sin avisos |
| Servidor de laboratorio de `genesis-hwmgr` (TCP en bucle local, backend simulado) | `../services/genesis-hwmgr/src/bin/` | Arrancado y usado con `../tools/hwmgr-client/hwclient.py` |
| Cliente C# de `genesis.hw/v1` y traductor DSTS/DEVS para el backend de G-Helper | `../clients/ghelper-backend/` | `dotnet test`: 117 pruebas pasan |
| Esquema de la API | `../api/hardware/genesis.hw.v1.schema.json` | — |
| Perfil de hardware del GA403WP | `../configs/hardware/ga403wp.json` | Lo comprueba `genesis-hwmgr` al arrancar |
| Inventario de Windows | `../tools/diagnostics/windows/Get-GenesisInventory.ps1` | Ejecutado; resultado en `../hardware/g14-ga403wp/inventory/2026-12-04-windows/` |
| Inventario de Linux (solo lectura) | `../tools/diagnostics/linux/genesis-inventory.sh` | Su prueba sobre un sysfs falso pasa en Git Bash; no se ha ejecutado en el G14 |
| Integración continua | `../.github/workflows/ci.yml` | Definida; el repositorio aún no está bajo git |

## 2. Línea S: servicios portables

| Paquete | Entradas | Salidas | Terminado cuando | G14 con Ubuntu | Hito |
|---|---|---|---|---|---|
| **S0 Repositorio e integración continua** | Árbol actual; `ci.yml` | Repositorio git; CI en verde | Los tres trabajos de `ci.yml` pasan. En local pasan todos sus pasos salvo `shellcheck`, que no está instalado | No | 0 |
| **S1 Herramientas de medición** | `PERFORMANCE.md` §3 y §8; `BENCHMARKS.md` §1–§2 | `tools/benchmarks/windows/Measure-GenesisBattery.ps1` (WMI `DischargeRate` cada 5 s, carpeta de resultado con `meta.json`); `tools/benchmarks/frametime.py` (CSV de PresentMon → `summary.json` con FPS medio, 1 % y 0,1 % low según la definición M, p99 y regla de cola); pruebas en `tools/benchmarks/tests` | Las pruebas comprueban las fórmulas con series sintéticas de resultado conocido; la columna de PresentMon queda fijada y documentada; un ensayo en seco genera una carpeta válida | No (BASE se ejecuta en Windows nativo: paquete H0) | 0 |
| **S2 Inventario de Linux** | `../research/findings/ghelper-asus-linux.md` §5 y §8; perfil del GA403WP | `genesis-inventory.sh` y su prueba sobre sysfs falso | Ya existe y su prueba pasa; falta `shellcheck` sin avisos en CI. Su uso real es H1 | No | 1 |
| **S3 `genesis-hwmgr` de producción** | `HARDWARE_API.md`; servidor de laboratorio actual | Escucha por socket Unix con `SO_PEERCRED` (contrato C2) en lugar de TCP; unidad systemd con `ReadWritePaths` limitados y sin capacidades; fuzzing de entradas (SEC-3); eventos de teclas Fn (API v1.1) | Pruebas de autorización por dominio sobre el socket; 24 h de fuzzing sin pánicos ni escrituras fuera de rango (SEC-3); el backend sysfs sigue exigiendo `--allow-hardware-writes` | No para el código; sí para validarlo (H2) | 2, 9 |
| **S4 `genesis-broker`** | ADR-0005; `SECURE_BROKER.md` | Servicio que escucha virtio-vsock, asigna la identidad por CID y token de arranque, valida tramas acotadas, enruta a `genesis-hwmgr` (C2), `genesisd` (C3) y Vault (C7) y audita en JSON por línea | Pruebas de suplantación con dos VM de laboratorio en cualquier equipo con KVM (anticipo de SEC-2); fuzzing (SEC-3) | No (KVM en cualquier Linux) | 6, 7 |
| **S5 `genesisd`** | `DOMAIN_MANAGER.md`; `genesis-core` (admisión, topología, arrendamiento de GPU, diario) | Integración con libvirt (C4); plantillas de los perfiles «Personal» y «Juego»; transacciones con diario y conciliación tras un corte | Las transiciones de perfil se ejecutan contra una VM de laboratorio sin GPU; un corte a mitad de transición se concilia al reiniciar; las invariantes de arrendamiento siguen pasando | No (la RTX real entra en H3) | 6 |
| **S6 Vault** | `../research/findings/competitive-and-agents.md` §3; ADR-0005 | Dominio Vault con agente SSH sin exportar claves (TPM o FIDO2), firma de Git por el agente, política por operación y confirmación en el anfitrión | Un dominio firma un commit sin recibir la clave; una petición fuera de política se rechaza y queda auditada | No | 7 |
| **S7 Dominio AI** | `competitive-and-agents.md` §2.13 y §4; ADR del VMM (pendiente) | MicroVM por tarea o proyecto; proxy de salida con lista en otra VM; credenciales inyectadas fuera del alcance del agente; revisión antes de integrar cambios | Un agente no alcanza destinos fuera de la lista ni lee credenciales en claro; su VM se destruye al terminar | No | 7 |
| **S8 Dominio Disposable** | Patrón de desechables (`COMPETITIVE_ANALYSIS.md` §2.6) | Imagen verificada; arranque por fichero; destrucción sin rastro en disco | Un fichero dudoso se abre en una VM nueva y nada persiste tras cerrarla | No | 7 |
| **S9 Agente de Windows** | Contratos C1 y C8; `SECURE_BROKER.md` | Servicio y aplicación de sesión en C#: cliente del broker, lanzador, ventanas testigo, notificaciones, tubería con nombre para el fork de G-Helper | Pruebas contra un broker de laboratorio; el servicio funciona sin derechos de administrador | No (VM Windows de laboratorio en cualquier equipo) | 8 |
| **S10 Fork de G-Helper** | ADR-0006; `../research/findings/ghelper-asus-linux.md` §4 y §8; `Genesis.HardwareClient` | Fork en el commit fijado con una costura `IAcpiTransport` en `AsusACPI`; `GenesisTransport` con tabla cerrada `devId → operación`; TestACPI y `ScanRange` desactivados; `DynamicBoost15()` corregido para GA403WP | Las 117 pruebas del cliente pasan; el fork compila con ambos backends; ningún `DEVS` sale en crudo | No para el código; sí para G5 (H6) | 9 |
| **S11 Imagen y actualizaciones** | ADR-0002; `competitive-and-agents.md` §2.9; ADR de la herramienta de imagen (pendiente) | Imagen del anfitrión sellada (UKI, dm-verity) con A/B (systemd-sysupdate o RAUC); recuperación | En una VM con OVMF y swtpm: una actualización fallida vuelve sola a la versión anterior | No para el prototipo; sí para Secure Boot en el equipo (H7) | 10 |
| **S12 Distribución instalable** | Paquetes anteriores terminados y puertas superadas | ISO, instalador, diagnóstico y perfil de compatibilidad | Instalación limpia en un disco de laboratorio identificado | Sí, en disco externo | 12 |

## 3. Línea H: el G14

Todos los paquetes H usan el SSD externo identificado con el propietario y nunca escriben en el NVMe interno (`DEVELOPMENT_GUIDE.md` §8). Cada sesión necesita su autorización.

| Paquete | Entradas | Salidas | Terminado cuando | G14 con Ubuntu | Hito |
|---|---|---|---|---|---|
| **H0 Líneas base nativas** | S1; lista de 6 títulos elegida por el propietario (`PERFORMANCE.md` §4) | Resultados de BASE-1…5 en `../benchmarks/results/` | Cada BASE con sus repeticiones y `meta.json` completo | **No**: Windows nativo actual, solo medición | 0 |
| **H1 Auditoría desde Linux** | S2; Ubuntu 26.04 en el SSD externo | Inventario archivado; HW-1, GPU-0 (grupo IOMMU de la RTX) y SEC-1 | Cada ruta del perfil marcada presente o ausente; respuesta a GPU-0. Si la RTX no está sola en su grupo sin ACS override: arquitectura F | Sí | 1 |
| **H2 Hardware desde Ubuntu** | H1; S3 con backend sysfs | Perfil `ga403wp.json` ajustado; HW-2…6, GPU-3, PWR-1, PWR-2 | Valores escritos y leídos coinciden con el vigilante térmico activo; Eco saca la RTX del bus con su consumo medido | Sí, con escrituras autorizadas | 2 |
| **H3 VM y VFIO** | H2; S5; licencia para la VM de laboratorio | VM Windows con la RTX por VFIO; GPU-2, GPU-7, GPU-8, E5, E6, GPU-6 | GPU-2 respondido (decide la escalera); GPU-7 comparable con BASE-2 | Sí | 3 |
| **H4 Windows visible** | H3; `genesis-shell` en la 890M | Arranque directo a Windows, pantalla completa, entrada, audio; GPU-5 (Looking Glass) y STAB-5 | EXP-1 en laboratorio; STAB-5 20/20 | Sí | 4 |
| **H5 GPU y energía** | H3, H4; S3 | PWR-3…5, GPU-4, STAB-1…4, E-UX1 | Las puertas G2, G3 y G4 tienen respuesta medida y, si alguna falla, el ADR de la escalera está escrito | Sí | 5 |
| **H6 Integración** | S4, S6–S10; H5 superado | SEC-2 y SEC-4 en el equipo; G5 con el fork | G1 completa; G5 con cada función obligatoria funcionando o con alternativa documentada | Sí | 7, 8, 9 |
| **H7 Endurecimiento en el equipo** | S11 | Secure Boot con claves propias, cifrado con recuperación probada, actualización A/B real | Recuperación probada antes de cifrar (SEC-R8); revisión independiente | Sí, con autorización expresa para claves y cifrado | 10 |
| **H8 Uso real** | Todo lo anterior | Registro de incidencias en `PROJECT_STATUS.md` | STAB-6: una semana sin pérdida de datos | Sí | 11 |

## 4. Correspondencia con los hitos 0–12

| Hito (§22) | Paquetes |
|---|---|
| 0 Consolidación | S0, S1, H0 |
| 1 Auditoría del G14 | S2, H1 |
| 2 Gestión de hardware | S3, H2 |
| 3 Virtualización gráfica | H3 (con S5) |
| 4 Windows visible | H4 |
| 5 GPU y energía | H5 |
| 6 Orquestador | S4, S5 |
| 7 Compartimentación | S6, S7, S8, H6 |
| 8 Integración Windows | S9, H6 |
| 9 G-Helper integrado | S3 (eventos), S10, H6 |
| 10 Endurecimiento | S11, H7 |
| 11 Uso real | H8 |
| 12 Distribución instalable | S12 |

## 5. Dependencias críticas

- **S1 → H0 → H3/H5.** Sin herramientas de medición no hay líneas base, y sin líneas base ninguna puerta de rendimiento o autonomía se puede evaluar.
- **H1 (GPU-0) → todo H3 en adelante.** Es la primera puerta eliminatoria.
- **H3 (GPU-2) → fase 2 y E-UX1.** Decide si la RTX se reutiliza sin reiniciar el portátil.
- **H5 (PWR-3) → ADR-0008.** Si Windows sin GPU no cumple G4, cambia quién es dueño del panel con batería.
- **ADR-0010 (licencias) → S10 y S12.** Hasta decidir la licencia del proyecto no se publica el fork ni la ISO.
- La línea S no depende de la H (ADR-0009): si H falla en G1 o G3, S1–S11 siguen valiendo para la arquitectura F.
