# USER_EXPERIENCE — lo que el usuario ve y toca

Documento de diseño de la experiencia de usuario (encargo §2.1, §2.4, §7, §11.2). Especifica el contrato **C6** (`genesisd` ↔ `genesis-shell`). La integración con Windows en detalle está en `WINDOWS_INTEGRATION.md`; los flujos entre dominios, en `SECURE_BROKER.md`.

No contiene estados de requisito (ver `PROJECT_STATUS.md`). Etiquetas de evidencia: `../research/CONSOLIDATION.md`. Ningún tiempo de este documento está medido salvo que lo diga.

## 1. Principios

1. **El usuario gestiona aplicaciones, no máquinas** (encargo §2.4). Abrir algo nunca exige elegir una VM.
2. **Silencio por defecto, verdad cuando importa** (encargo §7). Solo se pregunta al cruzar una frontera importante; cuando algo cuesta (un reinicio, una pérdida de rendimiento), se dice antes.
3. **Lo que decide la seguridad lo dibuja el anfitrión.** Ninguna confirmación de seguridad aparece dentro de Windows (ARCHITECTURE §6).
4. **Linux invisible** (EXP-2): el usuario no ve textos ni menús de Linux en el uso normal.

## 2. Encender y llegar a Windows (EXP-1)

| Paso | Qué ve el usuario | Qué pasa debajo |
|---|---|---|
| Encender | Logotipo del fabricante | UEFI, Secure Boot |
| Arranque del anfitrión | Pantalla neutra, sin texto | Management OS; desbloqueo de volúmenes por TPM sin preguntar (`STORAGE.md` §8). Si el TPM no abre (por ejemplo tras actualizar el firmware), el anfitrión pide la clave de recuperación en una pantalla propia: es la única pantalla del anfitrión que puede aparecer al arrancar |
| Windows | Arranque e inicio de sesión de Windows a pantalla completa | `genesisd` arranca el Windows en el perfil «Personal» |

Objetivo: del encendido al inicio de sesión ≤ nativo + 15 s (EXP-1). No medido.

## 3. Flujos del ejemplo del encargo §7

### 3.1 Navegar y abrir VS Code (asignado a Work)

| Momento | Qué ve el usuario | Debajo |
|---|---|---|
| Navega en Windows | Windows normal | Perfil «Personal» |
| Abre «VS Code (Work)» desde el menú Inicio | Un aviso breve del anfitrión: «Abriendo Work…» | `LaunchApp` → broker → `genesisd`: admisión, arranque de Work si estaba parado (`DOMAIN_MANAGER.md`) |
| Aparece VS Code | Una ventana con el **borde de Work** dibujado por el anfitrión; su icono en la barra de tareas de Windows | Ventana por waypipe compuesta por `genesis-shell`; ventana testigo en Windows (`WINDOWS_INTEGRATION.md` §4) |
| Alt+Tab, minimizar, cerrar | Como cualquier ventana | Sincronización de testigos |

Sin confirmaciones: no cruza ningún dato. Si Work estaba parado, el tiempo de arranque es el de una VM Linux; si estaba guardado a disco, el de restaurarla. Ninguno está medido; se propone UX-2 (§11).

Si el usuario abre con VS Code un fichero de Windows, el fichero sube de confianza (Personal → Work): se sanea y aparece **una** confirmación del anfitrión (`SECURE_BROKER.md` §7.2).

### 3.2 Abrir un fichero dudoso (Disposable)

| Momento | Qué ve el usuario | Debajo |
|---|---|---|
| Doble clic en un fichero descargado | Un aviso breve del anfitrión: «Abriendo en un entorno desechable» | El fichero tiene la marca de Internet; el agente lo envía a Disposable (`WINDOWS_INTEGRATION.md` §7) |
| Se abre el visor | Ventana con el **borde de Disposable** | Disposable sin red, creado desde una imagen verificada (`STORAGE.md` §5) |
| Lo cierra | Nada | El Disposable se destruye |
| Quiere guardarlo «de verdad» | Botón «Guardar una copia segura en Windows» y **una** confirmación del anfitrión | Disposable → Personal es hacia arriba: saneado (`STORAGE.md` §7) |

Enlaces: desde Personal o Gaming se abren en un Disposable sin confirmar. Desde Work, AI o Vault se confirman, porque la URL podría llevar datos. Ficheros: mandar uno a un Disposable siempre se confirma mientras el broker no sepa si ese Disposable tiene red (`SECURE_BROKER.md` §7.3, punto 2).

### 3.3 Iniciar un juego (perfil «Juego» en frío)

**En la fase 1, entrar en modo juego reinicia Windows.** No el portátil: Windows. Es la consecuencia de asignar la RTX solo en frío (ADR-0011) con un único Windows (ADR-0004). No se oculta: se avisa antes y se muestra el progreso.

| Momento | Qué ve el usuario | Debajo |
|---|---|---|
| Abre un juego | Capa del anfitrión: «Para jugar con la tarjeta gráfica, Windows se reiniciará en modo juego. Las aplicaciones abiertas se cerrarán y las que lo admitan se volverán a abrir. [Continuar] [Cancelar]» | Primera vez: pregunta. Después, opción «No volver a preguntar» (no es una frontera de seguridad: es un aviso de coste) |
| Continúa | Progreso del anfitrión: «Cerrando Windows… Encendiendo la tarjeta gráfica… Iniciando Windows en modo juego…» | Transacción de `DOMAIN_MANAGER.md` §6.1; RTX encendida en paralelo |
| Windows vuelve | Windows, con las aplicaciones que se reabren solas y el juego arrancando | `shutdown /g` + perfil «Juego» (`WINDOWS_INTEGRATION.md` §8.1) |
| Juega | En el panel por Looking Glass; o en un monitor externo por HDMI o USB-C derecho | GPU-5 / GPU-6 |
| Sale del modo juego | Igual, en sentido inverso | Vuelta al perfil «Personal»; RTX apagada si su reinicio va bien |

Objetivo: entrar en menos de 45 s y volver en menos de 30 s (E-UX1). **No medido.**

Casos que el usuario debe conocer:

| Caso | Mensaje |
|---|---|
| Juego con anti-trampas que bloquea las VM (Vanguard, FACEIT, EA Javelin) **[PREV]** `../research/findings/gpu-virtualization.md` §9 | «Este juego no funciona en un Windows virtualizado. Solo se puede jugar en el arranque Consola.» El arranque Consola está pendiente de decisión del propietario (ADR-0012) |
| RTX en cuarentena | «La tarjeta gráfica necesita reiniciar el portátil para volver a usarse. Windows sigue funcionando sin ella.» (`RECOVERY.md` §4) |
| Con batería | Aviso de consumo antes de continuar; no se bloquea |
| No hay memoria (`not_admitted`) | Qué dominio habría que pausar o guardar, con un botón para hacerlo |
| Monitor externo en Eco | «El HDMI y el USB-C derecho dependen de la tarjeta gráfica dedicada, que ahora está apagada. Usa el USB-C izquierdo.» (ARCHITECTURE §5) |

En la fase 2 (segunda licencia y GPU-2 superado), el juego irá a una VM Gaming aparte y Windows Personal seguirá abierto (ARCHITECTURE §5).

## 4. Rendimiento y pantalla: lo que se promete y lo que no

| Aspecto | Panel interno | Monitor externo |
|---|---|---|
| 120 Hz | Escritorio: el compositor del anfitrión (HW-6). Juego: Looking Glass a 120 si GPU-5 lo confirma | Según el monitor |
| VRR / G-Sync | **No** en el panel a través de Looking Glass: no aparece en las notas de ninguna versión publicada **[INF]** | Sí, nativo, en HDMI y USB-C derecho manejados por el perfil «Juego» **[COM/INF]** (GPU-6) |
| HDR | Solo con Looking Glass B8, todavía candidata **[DOC]**; en Linux necesita gestión de color en Wayland | Nativo del Windows con la RTX **[INF]** |
| Dynamic Boost | No en la VM: TGP base de 75 W en lugar de 90 W **[INF]** | Igual |

## 5. Indicadores que Windows no puede falsificar (EXP-9)

### 5.1 Qué se dibuja y por qué es fiable

El anfitrión compone la pantalla: la imagen de Windows es una entrada más del compositor y Windows nunca recibe la imagen final (ADR-0008). Por tanto, lo que el anfitrión dibuja **encima** de Windows no lo puede leer ni imitar Windows desde dentro de su propia imagen… salvo copiándolo a ciegas. De ahí las tres capas:

| Indicador | Qué es | Contra qué protege |
|---|---|---|
| **Borde de dominio** | Toda ventana que no es de Windows lleva un borde con el color y el nombre de su dominio, dibujado por el anfitrión (como los bordes de color de Qubes **[PREV]**) | Confundir una ventana de Disposable con una de Work |
| **Franja de foco** | Una franja fina reservada en el borde superior de la pantalla, siempre del anfitrión, con el color del dominio que tiene el teclado. Ningún invitado puede dibujar en ella **[INF]** | Que Windows pinte dentro de su imagen un «borde de Work» falso: la franja dirá «Personal» |
| **Imagen de seguridad** | Una imagen o frase que el usuario elige en la configuración inicial y que solo aparece en las superficies del anfitrión (confirmaciones, Centro de seguridad) **[INF]** | Una confirmación falsa dibujada por Windows: no puede mostrar la imagen porque nunca la ha visto |

La franja se oculta en juego a pantalla completa; la SAK sigue disponible. Que la franja quite unos píxeles al escritorio de Windows es un coste que hay que valorar con el propietario.

Límite: si el usuario no mira los indicadores, no le protegen. Por eso la regla que se enseña es una sola: **«Si dudas, pulsa la tecla de seguridad.»**

### 5.2 Tecla de atención segura (SAK)

| Aspecto | Diseño |
|---|---|
| Qué hace | El anfitrión la intercepta **antes** de reenviar la entrada a cualquier invitado y abre el Centro de seguridad a pantalla completa, con la imagen de seguridad |
| Por qué funciona | El anfitrión es dueño del teclado (ADR-0008): Windows solo recibe lo que el anfitrión le reenvía |
| Tecla candidata | Una tecla que llegue al anfitrión por ACPI/WMI y no exista para Windows en el modelo virtualizado, por ejemplo la tecla ROG (ARCHITECTURE §6). Hay que comprobar en HW-4 qué teclas llegan por `asus-nb-wmi` **[INF]** |
| Ctrl+Alt+Supr | Sigue siendo de Windows (su propia secuencia segura). No sirve como SAK de Genesis |
| Teclados externos | Nunca se asignan a un invitado por USB: toda la entrada pasa por el anfitrión. Si se asignara uno, la SAK no funcionaría desde él **[INF]** |
| En el Centro de seguridad | Qué dominio tenía el foco, qué dominios corren, estado de la RTX, confirmaciones pendientes y acciones: reiniciar Windows, aislar un dominio (`RECOVERY.md` §6), apagar |
| Arranque Consola nativo | No hay SAK ni indicadores: el anfitrión no está (ARCHITECTURE §6; ADR-0012) |

## 6. Confirmaciones mínimas (EXP-10)

Objetivo: ≤ 3 confirmaciones al día en uso normal, medido en STAB-6.

| Situación | ¿Pregunta? | Por qué |
|---|---|---|
| Abrir una aplicación de otro dominio | No | No cruza datos |
| Abrir un fichero dudoso en Disposable sin red | No | No saca nada |
| Copiar texto entre dominios con el atajo del anfitrión | No hay diálogo: el atajo **es** la confirmación (`SECURE_BROKER.md` §11) | Intención capturada por el anfitrión |
| Arrastrar un fichero a otro dominio | Una vez, en el anfitrión | Cruza datos |
| Fichero de Work a Windows (hacia abajo) | Sí, salvo permiso «recordar» vigente | Posible fuga |
| Fichero de Windows a Work (hacia arriba) | Sí, salvo permiso; siempre se sanea | Posible ataque |
| Firmar con la bóveda | Según la política (`SECURE_BROKER.md` §10.3); con FIDO2, el toque | Uso de credenciales |
| Entregar un USB a un dominio | Sí | Dispositivo físico |
| Entrar en modo juego | Aviso la primera vez; luego opcional | Coste (reinicio), no frontera |
| Texto hacia un agente de AI | Sí, con vista previa | Inyección de instrucciones |

Herramientas para no molestar: permisos «recordar» con caducidad (`Grants`, que nunca convierten un «no» en «sí» ni evitan el saneado), atajos del anfitrión como intención, y valores por defecto que no necesitan preguntar.

## 7. Notificaciones (EXP-5)

- Las de Windows Personal: nativas de Windows.
- Las de cualquier otro dominio: en una esquina, dibujadas por el anfitrión, con la etiqueta del dominio. Windows no las ve (D2, `SECURE_BROKER.md` §8).
- Solo texto, con límite de tamaño y de frecuencia; sin botones que pidan datos.

## 8. Contrato C6 — `genesisd` ↔ `genesis-shell`

Transporte: socket Unix local; `genesis-shell` comprueba con `SO_PEERCRED` que el otro extremo es `genesisd` y al revés **[DOC]** https://man7.org/linux/man-pages/man7/unix.7.html. Trama de `genesis-common`. Sobre `{v: "genesis.shell/v1", id, op, params}` con campos desconocidos rechazados.

| Mensaje | Dirección | Contenido | Respuesta |
|---|---|---|---|
| `ShowConfirmation` | `genesisd` → shell | `kind`, dominio origen y destino, texto del anfitrión, datos declarados por el invitado (marcados y truncados), caducidad | `ConfirmationResult{accepted, remember_until?}` |
| `ShowProgress` | `genesisd` → shell | `tx`, paso, texto, si se puede cancelar | `Cancel{tx}` opcional |
| `ShowNotice` | `genesisd` → shell | Aviso del anfitrión (modo juego, cuarentena, memoria) | Acción elegida |
| `ShowNotification` | `genesisd` → shell | Dominio, título, cuerpo | — |
| `MapWindow` / `UnmapWindow` / `RaiseWindow` | `genesisd` → shell | Ventana de un dominio y su testigo | — |
| `FocusChanged` | shell → `genesisd` | Dominio y ventana con el teclado | — |
| `SakPressed` | shell → `genesisd` | — | Estado para el Centro de seguridad |
| `UserAction` | shell → `genesisd` | Acción del Centro de seguridad (reiniciar Windows, aislar, apagar) | `{tx}` |
| `GlobalClipboard` | shell → `genesisd` | Atajo de copia o pegado global con origen y destino | — |

Las respuestas de confirmación solo puede producirlas `genesis-shell` con entrada física del usuario: ningún mensaje de C1 o C3 se traduce en un `ConfirmationResult`.

## 9. Modelo de fallos visto por el usuario

| Fallo | Qué ve |
|---|---|
| Windows colgado | SAK → «Windows no responde» con opciones (`RECOVERY.md` §5) |
| Un dominio no arranca | Aviso del anfitrión con el motivo y qué hacer |
| `genesis-shell` cae | Pantalla del anfitrión en negro unos segundos y vuelve; las VM siguen. Las confirmaciones pendientes se anulan (nunca se dan por aceptadas) |
| El agente de Windows cae | Las ventanas de otros dominios siguen visibles; sus iconos de la barra de tareas vuelven al reconectar |
| Modo juego falla | Vuelta automática al perfil «Personal» con el motivo |

## 10. Qué está implementado y qué es diseño

Nada de la experiencia está implementado: no existen `genesis-shell`, ni el agente de Windows, ni `genesisd`. Lo que existe y fija comportamientos visibles:

| Comportamiento | Dónde |
|---|---|
| Qué flujos piden confirmación y cuáles se sanean | `services/genesis-broker/src/lib.rs` (`decide`) |
| Notificaciones fuera de Windows (D2) | `services/genesis-broker/src/lib.rs` (`Surface::HostOverlay`) |
| No reasignar la RTX en cuarentena; no suspender con ella | `services/genesis-core/src/gpu_lease.rs` |
| Denegación por falta de memoria con cifra | `services/genesis-core/src/admission.rs` (`Admission::Deny{short_by_mib}`) |

## 11. Riesgos y cuestiones abiertas

**Riesgos**

| Riesgo | Efecto |
|---|---|
| El reinicio de Windows al jugar se percibe como fricción grande | El usuario vuelve a Windows nativo (arquitectura F). Es el riesgo de experiencia más claro de la fase 1 |
| Demasiadas confirmaciones | Se aceptan sin leer y pierden valor |
| Indicadores que el usuario no mira | Protección teórica |
| Rendimiento del escritorio de Windows dibujado por software (PWR-3) | Escritorio lento o batería corta |

**Cuestiones abiertas**

1. **Tecla SAK concreta**, a decidir tras HW-4.
2. **Franja de foco:** ¿siempre visible o solo cuando hay ventanas de otros dominios? Quita píxeles al escritorio.
3. **Borde en las ventanas de Windows:** no se propone (Windows es la base), pero habría que confirmarlo con el propietario.
4. **Configuración inicial** (imagen de seguridad, qué aplicaciones van a qué dominio): hay que diseñarla sin enseñar Linux.

## 12. Experimentos que lo validan (`TEST_PLAN.md`)

| Experimento | Qué valida aquí |
|---|---|
| E-UX1 | Tiempos de §3.3 |
| STAB-6 | Confirmaciones al día (EXP-10); que no hace falta ninguna herramienta de Linux (EXP-2) |
| GPU-5, GPU-6 | Calidad del juego en el panel y en el monitor externo |
| STAB-1, STAB-2 | Tapa y monitores |
| PWR-3 | Escritorio de Windows por software |

Se propone añadir:

| Propuesta | Pregunta |
|---|---|
| UX-1 | Suplantación: desde Windows con administrador se dibuja una confirmación y un borde de Work falsos. ¿Los delatan la franja de foco y la imagen de seguridad? ¿La SAK siempre abre el Centro de seguridad? |
| UX-2 | Tiempo para abrir VS Code en Work: con Work parado, guardado a disco y en marcha |

## 13. Requisitos que cubre (`PRODUCT_REQUIREMENTS.md`)

EXP-1, EXP-2, EXP-3, EXP-4, EXP-5, EXP-6, EXP-7, EXP-8, EXP-9, EXP-10, EXP-11, PERF-4, DOM-6.
