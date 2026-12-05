# PRODUCT_REQUIREMENTS — requisitos con identificador

Definición y criterio de aceptación de cada requisito. El **estado** de cada uno no está aquí: está solo en `PROJECT_STATUS.md` (una sola fuente). Los experimentos citados están definidos en `TEST_PLAN.md`.

Origen: el encargo del propietario (`../research/inputs/00-encargo-original.md`, citado como §n). Un requisito solo cambia con un ADR.

Prioridad: **N** = innegociable (§2), **A** = alta, **M** = media.

## 1. Experiencia (§2.1, §2.4, §7)

| Id | Requisito | Prio. | Aceptación |
|---|---|---|---|
| EXP-1 | Al encender, se llega a Windows 11 sin pasos intermedios visibles | N | Del encendido al inicio de sesión de Windows sin menús ni textos de Linux; tiempo ≤ nativo + 15 s |
| EXP-2 | Linux prácticamente invisible | N | En una semana de uso (STAB-6) el usuario no necesita ninguna herramienta de Linux |
| EXP-3 | El usuario gestiona aplicaciones, no VM | N | Abrir una aplicación de Work, un fichero dudoso o un juego no exige elegir VM; el sistema lo resuelve por política |
| EXP-4 | Ventanas de otros dominios integradas en el escritorio de Windows (barra de tareas, Alt+Tab, minimizar y cerrar) | A | Ventana testigo en Windows por cada ventana externa; foco y estado sincronizados |
| EXP-5 | Notificaciones de todos los dominios | A | Llegan sin perder el origen; las de dominios sensibles no pasan por Windows |
| EXP-6 | Varios monitores, Bluetooth, USB, cámara, micrófono, brillo y volumen | A | STAB-2 y STAB-4; dispositivos USB asignados con regla visible |
| EXP-7 | Juego a pantalla completa | N | GPU-5 o GPU-6 superado |
| EXP-8 | Reiniciar y apagar desde Windows | A | STAB-5; apagar Windows apaga el equipo si no hay otros dominios con trabajo |
| EXP-9 | Indicadores de confianza que Windows no puede falsificar y secuencia de atención segura (SAK) | N | Bordes por dominio dibujados por el anfitrión; SAK interceptada antes de cualquier invitado |
| EXP-10 | Confirmaciones solo al cruzar fronteras importantes | A | En STAB-6, ≤ 3 confirmaciones al día en uso normal |
| EXP-11 | Accesibilidad, DPI, HDR, VRR y frecuencias altas | M | Escalado coherente entre dominios; HDR y VRR donde la vía de pantalla lo permita (GPU-5, GPU-6) |

## 2. Seguridad (§2.2, §11)

| Id | Requisito | Prio. | Aceptación |
|---|---|---|---|
| SEC-R1 | El compromiso de un dominio no compromete a los demás | N | G1; pruebas SEC-2 y SEC-4 |
| SEC-R2 | Las decisiones críticas se toman fuera de los invitados | N | Toda política vive en el anfitrión; revisión de código de broker, hwmgr y genesisd |
| SEC-R3 | La bóveda usa credenciales sin entregarlas | N | Firma SSH/Git desde Vault con claves no exportables (TPM o FIDO2) |
| SEC-R4 | Agentes de IA con permisos mínimos por proyecto, credenciales temporales, red limitada, registro y revocación | N | MicroVM por tarea; proxy de salida con lista; revisión antes de integrar cambios |
| SEC-R5 | Dominios desechables reconstruibles desde imágenes verificadas | A | Imagen firmada; destrucción sin rastros en disco |
| SEC-R6 | Work no comparte credenciales con Personal ni con Gaming | N | Sin almacenamiento compartido; portapapeles y ficheros por el broker |
| SEC-R7 | No se debilita el aislamiento para ganar compatibilidad o rendimiento | N | ADR-0007: sin ACS override, interrupciones inseguras ni ocultación del hipervisor |
| SEC-R8 | Arranque verificado y medido; cifrado con recuperación verificada | N | Secure Boot activo; cifrado solo tras probar la recuperación |
| SEC-R9 | Actualizaciones firmadas con vuelta atrás (A/B) | A | Hito 10 |
| SEC-R10 | Registro de auditoría de toda acción que cruza una frontera | A | Registros JSON por línea; sellados en el diario del anfitrión |

## 3. Rendimiento (§2.3, §17)

| Id | Requisito | Prio. | Aceptación |
|---|---|---|---|
| PERF-1 | Rendimiento gráfico cercano al nativo; objetivo aspiracional 95 % | N | G2 (mínimo 85 % de FPS medios y 80 % de 1 % low) |
| PERF-2 | Latencia de entrada y audio mínima | A | ≤ BASE-5 + 1 fotograma |
| PERF-3 | CPU, almacenamiento y compilación cercanos al nativo | A | ≥ 90 % de BASE-3 |
| PERF-4 | Tiempos de transición acotados | A | E-UX1 |

## 4. Energía y autonomía (§2.5, §18)

| Id | Requisito | Prio. | Aceptación |
|---|---|---|---|
| PWR-R1 | La RTX físicamente apagada cuando no se necesita | N | Eco = `dgpu_disable=1` con consumo medido (GPU-3) |
| PWR-R2 | Autonomía relativa al sistema nativo, medida | N | G4 |
| PWR-R3 | Consumo atribuido por componente: Management OS, compositor, Windows, cada dominio y la GPU | A | PWR-1…5 publicados en `BENCHMARKS.md` |

## 5. G-Helper (§8)

Funciones obligatorias (§8.2). La columna «GA403WP» distingue lo que el modelo soporta en nativo según `../research/findings/ghelper-asus-linux.md` §2 y §5.5.

| Id | Función | GA403WP | Vía en Genesis | Prio. |
|---|---|---|---|---|
| GH-1 | Silent, Balanced, Turbo | Sí | `SetPowerProfile` → `platform_profile` | N |
| GH-2 | Perfiles personalizados | Sí | `custom1`/`custom2` con curvas y límites propios | N |
| GH-3 | Eco | Sí (saca la RTX del bus) [MED] | `RequestGpuTransition{eco}`, sin arrendamiento | N |
| GH-4 | Standard | Sí | `RequestGpuTransition{standard}` | N |
| GH-5 | Ultimate | Sí, con reinicio | Perfil de arranque Consola (ADR-0012) | N |
| GH-6 | Optimized | Sí (genérico) | Coordinador con histéresis | N |
| GH-7 | Cambio automático de perfil con el cargador | Sí (genérico) | `SetAutoPolicy` | N |
| GH-8 | Activar y desactivar físicamente la RTX | Sí | `dgpu_disable` solo desde el coordinador | N |
| GH-9 | Control individual de ventiladores | Sí, 3 ventiladores [DOC] | `SetFanCurve` por ventilador | N |
| GH-10 | Curvas de ventilación | Sí | Validadas contra la cota del perfil | N |
| GH-11 | RPM | Sí | `GetFanTelemetry` | N |
| GH-12 | Temperaturas | Sí | `GetTemperatures` (CPU en el anfitrión; GPU desde quien tenga su controlador) | N |
| GH-13 | Consumo real | Sí | `GetPowerConsumption` (descarga de batería; APU por RAPL cuando haya lectura) | N |
| GH-14 | Potencia de CPU | Sí | Límites SPL, sPPT y fPPT | N |
| GH-15 | Potencia de GPU | Parcial: Dynamic Boost 15 W (G-Helper usa 25 por error); TGP solo vía armoury sin entrada para WP | `nv_dynamic_boost_w`, `nv_temp_target_c`; sin Dynamic Boost dentro de una VM | N |
| GH-16 | Límites de potencia | Sí, con curva activa (`requires_fan_curve`) | `SetPowerLimits` con condición previa | N |
| GH-17 | Límite de carga | Solo 60/80/100 | `SetChargeLimit` | N |
| GH-18 | Estado de batería | Sí | `GetBatteryStatus` | N |
| GH-19 | Iluminación del teclado | Brillo sí; efectos sin entrada en asusctl | `SetKeyboardBacklight` (brillo) | N |
| GH-20 | Frecuencia de actualización | 60/120 Hz OLED | La aplica el compositor del anfitrión (`SetDisplayMode`) | N |
| GH-21 | Teclas de función | Llegan por asus-nb-wmi al anfitrión [INF, HW-4] | Eventos del anfitrión reenviados al fork (API v1.1, diseñada) | N |
| GH-22 | Configuración persistente | Sí | Ajustes del servicio, validados al cargarse | N |
| GH-23 | Fork con dos backends (nativo y virtualizado), mantenible frente a upstream | — | ADR-0006; transporte enchufable en `AsusACPI` | N |
| GH-24 | Servicio de hardware con API formal (esquemas, versión, límites, autenticación, autorización, registro, errores, idempotencia, abuso, estados transitorios, recuperación) | — | `HARDWARE_API.md` + `genesis-hwmgr` | N |
| GH-25 | G-Helper sin root ni acceso arbitrario a ACPI, WMI, EC, sysfs o comandos | — | Solo operaciones tipadas; sin canal genérico | N |

## 6. Estabilidad (§2.6, §19)

| Id | Requisito | Prio. | Aceptación |
|---|---|---|---|
| STAB-R1 | Tapa y suspensión fiables | N | G3 |
| STAB-R2 | Monitores externos | A | STAB-2 |
| STAB-R3 | Reiniciar Windows sin reiniciar el equipo | A | STAB-5 |
| STAB-R4 | Recuperar Wi-Fi, Bluetooth y GPU tras suspender | A | STAB-4, GPU-4 |
| STAB-R5 | Hibernación cuando sea compatible | M | Por investigar |

## 7. Dominios (§6)

| Id | Requisito | Prio. | Aceptación |
|---|---|---|---|
| DOM-1 | Personal: Windows 11 real con el escritorio habitual | N | EXP-1 |
| DOM-2 | Gaming: DirectX, Vulkan, RTX, Steam, Xbox y Epic | N | GPU-7; lanzadores probados |
| DOM-3 | Separación Personal/Gaming | A | Fase 2 de ADR-0004 |
| DOM-4 | Work: desarrollo y documentación empresarial, aislado | N | SEC-R6 |
| DOM-5 | AI: microVM por proyecto con capacidades explícitas | N | SEC-R4 |
| DOM-6 | Disposable: ejecutables y documentos no confiables | N | SEC-R5 |
| DOM-7 | Vault: firma sin exportar claves | N | SEC-R3 |

## 8. Operación y producto (§13, §14, §20, §22)

| Id | Requisito | Prio. | Aceptación |
|---|---|---|---|
| OPS-1 | Copias de seguridad al NAS | A | Restauración probada |
| OPS-2 | Recuperación ante una actualización o un arranque fallidos | N | Vuelta a la versión anterior sin intervención técnica |
| OPS-3 | Diagnóstico y compatibilidad de hardware | A | Herramientas de inventario y perfil de hardware por modelo |
| OPS-4 | Distribución instalable (ISO) | M | Hito 12. **No** se empieza por aquí |
| OPS-5 | Añadir otros portátiles sin cambiar código | M | Un perfil JSON nuevo en `configs/hardware/` |
