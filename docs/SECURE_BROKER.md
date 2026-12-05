# SECURE_BROKER — comunicación mediada entre dominios

Documento de diseño de `genesis-broker` (ARCHITECTURE §7). Especifica los contratos **C1** (agente de Windows y agentes de los demás invitados ↔ broker) y **C7** (dominio ↔ Vault, mediado por el broker), y describe cómo el broker usa C2 (`HARDWARE_API.md`) y C3 (`DOMAIN_MANAGER.md`). Decisión de base: ADR-0005.

No contiene estados de requisito (ver `PROJECT_STATUS.md`). Etiquetas de evidencia: `../research/CONSOLIDATION.md`.

## 1. Propósito

Ser el **único** punto por el que un invitado pide algo al anfitrión o a otro dominio (encargo §11.1): identificar al solicitante sin creer lo que dice, validar, aplicar la política, limitar, registrar y enrutar. Denegar por defecto.

## 2. Responsabilidades y límites

| Hace | No hace |
|---|---|
| Escuchar en vsock y atribuir cada conexión a un `Principal` a partir del CID y del token de arranque | Creer ningún campo de identidad que venga en un mensaje |
| Validar tramas, sobres y parámetros tipados | Ejecutar órdenes de shell, rutas arbitrarias o llamadas genéricas (ACPI, WMI, sysfs) |
| Decidir flujos entre dominios: ficheros, portapapeles, enlaces, notificaciones (`genesis-broker::decide`) | Dibujar confirmaciones: las dibuja `genesis-shell` (C6), pedidas a través de `genesisd` (C3) |
| Enrutar operaciones de hardware a `genesis-hwmgr` (C2) adjuntando el dominio verificado | Validar rangos de hardware: lo hace `genesis-hwmgr`, que vuelve a validarlo todo |
| Mediar las operaciones de la bóveda (C7) | Ver ni guardar claves de la bóveda |
| Auditar cada decisión | Inspeccionar el contenido de los ficheros: eso es el saneado en un Disposable (`STORAGE.md` §7) |

Corre sin privilegios (ARCHITECTURE §7): no necesita más que escuchar en vsock y hablar con sockets Unix locales.

## 3. Transporte y trama

| Aspecto | Valor | Dónde |
|---|---|---|
| Transporte con los invitados | virtio-vsock; el broker escucha en el anfitrión (CID 2) en un puerto fijo (propuesto: 7000) | ADR-0005; **[DOC]** https://man7.org/linux/man-pages/man7/vsock.7.html |
| Controlador en Windows | `viosock` de virtio-win, publicado como vista previa | **[DOC, vía investigación A]** ADR-0005. Sin pruebas propias |
| Respaldo | Puerto serie virtio si `viosock` falla | ADR-0005 |
| Trama | Longitud `u32` big-endian + JSON UTF-8 | `genesis-common`: `read_frame`, `write_frame` |
| Tamaño máximo | 64 KiB (`MAX_FRAME`); una trama mayor se rechaza **sin leer el cuerpo** y se cierra la conexión | `read_frame` → `FrameError::TooLarge` |
| Trama vacía | Error (`FrameError::Empty`) | `read_frame`, `write_frame` |
| Identificador de operación | 1–64 caracteres `[A-Za-z0-9_-]` | `genesis_common::valid_op_id` |
| Datos grandes (ficheros) | **No** van en tramas de control: canal de datos aparte (§9) | ADR-0005, consecuencias |

Endurecimiento del JSON (ADR-0005, riesgos):

- `serde` con tipos estrictos y `deny_unknown_fields` en el sobre y en cada tipo de parámetros. Es el patrón de `genesis-hwmgr/src/protocol.rs` (`RequestEnvelope`).
- Claves duplicadas: la deserialización derivada de `serde` rechaza un campo repetido en una estructura **[DOC]** https://serde.rs/ (comportamiento de `#[derive(Deserialize)]`). Hay que cubrirlo con una prueba, porque si algún tipo usa un mapa genérico la protección desaparece **[INF]**.
- Profundidad: `serde_json` limita la recursión por defecto **[DOC]** https://docs.rs/serde_json; además los esquemas no tienen estructuras anidadas más allá de dos niveles.
- Números: enteros con tipo y rango; nada de números de coma flotante en identificadores.

## 4. Identidad: CID asignado por el anfitrión + token por arranque

### 4.1 Cómo se establece

1. Al definir la VM, `genesisd` fija su CID (`<vsock><cid auto='no' address='N'/>`) **[DOC]** https://libvirt.org/formatdomain.html#vsock y genera un token aleatorio de 256 bits para **ese arranque**.
2. El token se entrega al invitado en la definición transitoria del arranque, como cadena OEM de SMBIOS (`<sysinfo type='smbios'><oemStrings>`, con prefijo de aplicación como recomienda libvirt) **[DOC]** https://libvirt.org/formatdomain.html#smbios-system-information.
3. `genesisd` registra en el broker (C3) la entrada `CID → (Principal{domain, instance, boot_id}, token)`.
4. Cuando el invitado conecta, el broker obtiene el CID del par **del propio socket** (`sockaddr_vm.svm_cid` en `accept`) **[DOC]** man 7 vsock. El invitado no elige su CID de origen: lo fija el transporte del anfitrión **[DOC/INF]**.
5. La primera trama debe ser `Hello{token, agent_version}` en menos de 5 s **[INF]**. El broker compara el token en tiempo constante con el de ese CID. Si no coincide: cierre, auditoría y, tras 3 intentos, aviso en el Centro de seguridad.
6. A partir de ahí, **toda** petición de esa conexión se atribuye al `Principal` registrado. Ningún mensaje lleva un campo de dominio que el broker crea.

Al parar la VM, `genesisd` retira la entrada **antes** de que el CID pueda reasignarse. Como el token cambia en cada arranque, una conexión o un mensaje de un arranque anterior no se acepta aunque el CID coincida (`Principal::boot_id` en `genesis-common`).

### 4.2 Qué garantiza y qué no

| Garantiza | No garantiza |
|---|---|
| Que la petición viene de la VM con ese CID | **Qué proceso** dentro de la VM la hizo. Cualquier proceso del invitado puede leer las cadenas SMBIOS **[INF]** y abrir vsock. El principal de seguridad es el **dominio**, no el agente |
| Que no viene de un arranque anterior | Que el invitado no esté comprometido |
| Que otra VM no puede hacerse pasar por esta | Nada sobre el contenido: por eso cada petición se valida igual venga de quien venga |

El token no es un secreto frente al propio invitado; es un ligado de la sesión al arranque. Por eso la política nunca depende de que «el agente sea el auténtico».

### 4.3 Comunicación entre invitados

Los invitados solo hablan con el anfitrión. vhost-vsock no enruta de un invitado a otro sin un componente adicional en el anfitrión (waypipe lo documenta como «sibling VM» a través de un dispositivo aparte) **[DOC]** https://man.archlinux.org/man/waypipe.1.en. El diseño no instala ese componente. SEC-2 debe comprobarlo.

## 5. Sobre y operaciones de C1

Sobre de petición: `{v: "genesis.broker/v1", id, op, params}`. Respuesta: `{v, id, ok: {...}}` o `{v, id, error: {code, message}}`.

| Operación | Dominios que pueden pedirla | Destino interno |
|---|---|---|
| `Hello` | Todos | Broker |
| `Heartbeat` | Todos | `genesisd` (C3) |
| `LaunchApp{app_id, file?}` | Personal, Work | `genesisd` (C3); el fichero, si lo hay, pasa antes por `FileOffer` |
| `RequestGameMode{enter\|exit}` | Personal | `genesisd` (C3) |
| `RequestHostPower{...}` | Personal | `genesisd` (C3) |
| `FileOffer{to, name, bytes, sha256}` | Personal, Work, Gaming, AI, Disposable | Política (`decide`) + canal de datos (§9) |
| `ClipboardOffer{bytes}` / `ClipboardFetch` | Personal, Work, Gaming, AI, Disposable | Política (§7) |
| `OpenUrl{url, target?}` | Todos menos Vault | Política |
| `Notify{title, body}` | Todos menos Vault | Política → superficie (§8) |
| `WindowEvent{...}` | Personal (ventanas testigo) | `genesisd` → `genesis-shell` (`WINDOWS_INTEGRATION.md` §4) |
| `Hw{op, params}` | Según `genesis-hwmgr/src/policy.rs` (`allowed`) | `genesis-hwmgr` (C2), con el dominio adjunto |
| `Vault{op, params}` | Según la política de la bóveda (§10.3) | Vault (C7) |

Cualquier otra operación: `forbidden`. No existe una operación genérica.

### 5.1 Orden de proceso de cada petición

Mismo orden que `genesis-hwmgr` (`service.rs`), ampliado:

1. Trama (tamaño, no vacía).
2. Sobre y versión.
3. Identificador (`valid_op_id`).
4. Operación y parámetros tipados.
5. Identidad: el `Principal` sale de la conexión (§4).
6. Autorización por dominio y operación. Denegar por defecto.
7. Idempotencia: mismo `id` y mismos parámetros → misma respuesta; parámetros distintos → `conflict`.
8. Limitación de frecuencia por dominio y clase de operación (cubo de fichas, como `genesis-hwmgr/src/limits.rs`).
9. Política de flujo (`decide`).
10. Confirmación, si la política la pide (§6).
11. Ejecución o enrutado.
12. Auditoría.

### 5.2 Errores

`invalid`, `forbidden`, `unauthenticated` (sin `Hello` válido), `rate_limited`, `conflict`, `denied` (la política dice no; incluye el motivo de `Decision::Deny`), `declined` (el usuario dijo no), `timeout`, `unavailable` (destino caído), `internal`. El texto es en español y nunca incluye datos de otro dominio.

### 5.3 Límites de frecuencia propuestos

Parten de los de `genesis-hwmgr` (`default_rate`) y están sin medir **[INF]**:

| Clase | Ráfaga | Ritmo sostenido |
|---|---|---|
| Lectura y latido | 40 | 20/s |
| Flujos entre dominios (fichero, portapapeles, enlace) | 10 | 1/s |
| Notificaciones | 5 | 1 cada 10 s por dominio |
| Bóveda | 4 | Según la política de cada operación |
| Transiciones (modo juego, energía) | 2 | 1 cada 15 s |

## 6. Confirmaciones

Cuando `decide` devuelve `Confirm` o `SanitizeThenDeliver{confirm: Some(..)}`, el broker pide la confirmación a `genesisd` (C3), que la envía a `genesis-shell` (C6). `genesis-shell` la dibuja en una superficie del anfitrión que ningún invitado puede tapar ni imitar, con el nombre y el color del dominio de origen y de destino (ARCHITECTURE §6; `USER_EXPERIENCE.md` §5). El invitado solo recibe `ok` o `declined`.

- El texto de la confirmación lo compone el anfitrión. Lo que venga del invitado (nombre de fichero, resumen) se muestra **marcado como dato del dominio solicitante**, saneado y truncado.
- Una confirmación caduca (propuesta: 60 s) y no se puede responder por teclado reenviado a un invitado: el anfitrión es dueño de la entrada (ADR-0008).
- Los permisos «recordar» (`Grants`) solo eximen de confirmar, con caducidad. **Nunca** convierten un `Deny` en permitido ni se saltan el saneado (prueba `downward_flows_need_confirmation_and_grants_only_skip_it`).

## 7. Política de flujos (`genesis-broker`)

Implementada en `services/genesis-broker/src/lib.rs`, función `decide(req, grants, now_ms)`. Niveles de confianza (`trust`):

| Dominio | Nivel |
|---|---|
| Disposable | 0 |
| AI | 1 |
| Gaming | 1 |
| Personal | 2 |
| Work | 3 |
| Vault | 4 |
| Management | 5 |

### 7.1 Defectos del prototipo A corregidos

| Defecto | Qué hacía A | Qué hace `decide` | Prueba |
|---|---|---|---|
| **D1** | Un fichero hacia más confianza se saneaba y **perdía su destino** | `SanitizeThenDeliver{deliver_to}` conserva el destino final | `upward_files_are_sanitized_and_keep_their_destination` |
| **D2** | Las notificaciones de Work se mostraban **a través de Windows** | Todo lo que no es Personal va a `Surface::HostOverlay` | `notifications_from_other_domains_bypass_windows` |
| **D3** | Agentes y Windows con la misma confianza; copiar a un agente solo pedía confirmación | Todo fichero hacia AI se sanea (`*to == Domain::Ai`) | `files_to_agents_are_sanitized_even_from_windows` |

### 7.2 Tabla de decisiones

| Flujo | Regla | Resultado |
|---|---|---|
| Fichero, mismo dominio | — | `Deny` (no hace falta el broker) |
| Fichero desde o hacia Vault o Management | La bóveda y el anfitrión solo admiten operaciones tipadas | `Deny` |
| Fichero > 4 GiB (`MAX_FILE_BYTES`) | — | `Deny` |
| Fichero con nombre vacío, `..`, `/`, `\` o NUL | — | `Deny` |
| Fichero hacia más confianza, o hacia AI | D1, D3 | `SanitizeThenDeliver` + confirmación salvo permiso vigente |
| Fichero hacia Disposable | — | `Allow` (ver cuestión abierta 2) |
| Fichero hacia menos o igual confianza | Posible fuga | `Confirm` salvo permiso vigente |
| Portapapeles, mismo dominio | — | `Allow` |
| Portapapeles desde o hacia Vault | — | `Deny` |
| Portapapeles > 1 MiB (`MAX_CLIPBOARD_BYTES`) | — | `Deny` |
| Portapapeles entre dominios | Secreto hacia abajo o inyección hacia un agente | `Confirm` salvo permiso vigente |
| Enlace que no es `http(s)://`, > 8 192 caracteres o con caracteres de control | — | `Deny` |
| Enlace hacia Vault o Management | — | `Deny` |
| Enlace hacia el mismo dominio o hacia Disposable | Los enlaces de fuera se abren en un navegador desechable | `Allow` |
| Enlace hacia otro dominio | — | `Confirm` salvo permiso vigente |
| Notificación de Personal | — | `PersonalShell` |
| Notificación de cualquier otro dominio | D2 | `HostOverlay` |

### 7.3 Problemas encontrados al revisar el código

**Estado el 2026-12-04:** los puntos 1, 2, 3, 4 y 6 están corregidos en `genesis-broker` y tienen pruebas. El 5 queda para cuando las notificaciones lleven contenido. Se conserva la descripción original de cada problema:

1. **El origen va dentro de la petición.** `Request::{FileTransfer, ClipboardText, OpenUrl, Notification}` llevan un campo `from` y derivan `Deserialize`. Si el servidor deserializara la petición del invitado directamente en `Request`, el invitado elegiría su origen. Regla: el tipo de cable (`params` de C1) **no tiene** `from`; el servidor construye `Request` con `from = principal.domain`. Conviene quitar `Deserialize` de `Request` o separar el tipo de cable para que el error no sea posible. **Corregido:** `Request` ya no tiene `from` y rechaza campos desconocidos (`deny_unknown_fields`); `decide(from: &Principal, …)` recibe el origen del transporte (prueba `origin_cannot_be_forged_in_the_message`).
2. **Ficheros y enlaces hacia Disposable sin confirmar.** Si el Disposable tiene Internet, un Work o un AI comprometido puede sacar datos por él saltándose su propia lista de destinos (`NETWORKING.md`): basta con un fichero o con un enlace de 8 KiB con los datos en la URL. Propuesta: `Allow` sin confirmar solo si el Disposable de destino **no tiene red**; si la tiene, `Confirm`. Hace falta que `decide` conozca la red del destino. **Corregido de forma más estricta:** como `decide` todavía no conoce la red del destino, un fichero hacia cualquier Disposable se confirma. Un enlace hacia Disposable desde Work, AI o Vault también se confirma; desde Personal o Gaming se abre directamente (`files_to_disposable_need_confirmation`, `urls`).
3. **Permisos por dominio, no por instancia.** `Grants` usa `(Domain, Domain, FlowKind)`. Un permiso concedido a un agente AI vale para todos los agentes AI. Propuesta: clave con `Principal.instance`. **Corregido:** la clave es dominio, instancia y `boot_id` del origen; un desechable nuevo o reiniciado no hereda permisos. Además existe `Grants::revoke_domain` para el Centro de seguridad (`grants_are_bound_to_instance_and_boot`).
4. **Validación de nombres de fichero incompleta.** Falta: longitud máxima (propuesta 255 bytes UTF-8), caracteres de control, nombres reservados de Windows (`CON`, `NUL`, `COM1`…), punto o espacio final, y caracteres de control bidireccional de Unicode (por ejemplo U+202E), que permiten disfrazar la extensión **[INF]**. **Corregido** en `valid_file_name`, que además rechaza `:` (flujos alternativos de NTFS) y los comodines de Windows (`bad_names_and_sizes`).
5. **Notificaciones sin límites.** `Notification{from}` no lleva contenido ni tamaño. Al ampliarlo: texto plano, título ≤ 64 y cuerpo ≤ 256 caracteres, sin enlaces activos, con el dominio de origen dibujado por el anfitrión. Una notificación de un dominio de confianza baja en la capa del anfitrión puede usarse para engañar («introduce tu contraseña») **[INF]**.
6. **Comentario y código de D2 difieren.** El comentario dice «más sensibles que Personal»; el código envía a la capa del anfitrión **todo** lo que no sea Personal, también Disposable, AI y Gaming. Es más conservador y se toma como la regla vigente. **Corregido el comentario.**

## 8. Notificaciones

- Personal: las muestra Windows de forma nativa; no pasan por el broker.
- Resto: `Notify` → broker → `genesisd` → `genesis-shell`, que las muestra en la capa del anfitrión con el dominio de origen. Windows no ve ni su contenido ni su existencia (D2).
- Fase 1: el perfil «Juego» es Personal (`DOMAIN_MANAGER.md` §4.4), así que sus notificaciones siguen siendo de Windows.

## 9. Ficheros y arrastrar y soltar mediante intermediario

### 9.1 Canal de datos

ADR-0005 deja los ficheros fuera de las tramas de control. Diseño **[INF]**:

1. `FileOffer{to, name, bytes, sha256}` por C1. El broker decide con `decide`.
2. Si procede, el broker abre un segundo puerto vsock de un solo uso, ligado a ese `id` y a esa conexión, y acepta exactamente `bytes` bytes. Comprueba el SHA-256 al final.
3. El fichero se escribe en una zona de paso del anfitrión, sin ejecutar ni interpretar nada.
4. Según la decisión: entrega directa en la carpeta de entrada del destino, o saneado en un Disposable sin red (`STORAGE.md` §7) y entrega del resultado al destino conservado (D1).
5. La zona de paso se borra al terminar.

El destino recibe el fichero en una carpeta de entrada propia («Recibidos de Personal», por ejemplo), nunca en una ruta que elija el origen.

### 9.2 Arrastrar y soltar

El encargo §7 pide arrastrar y soltar mediante un intermediario. Los dos sentidos no son simétricos:

| Sentido | Cómo | Política |
|---|---|---|
| Windows → ventana de otro dominio (por ejemplo, Explorador → VS Code en Work) | La ventana testigo de Windows está registrada como destino de soltar (`RegisterDragDrop`) **[DOC]** https://learn.microsoft.com/en-us/windows/win32/api/ole2/nf-ole2-registerdragdrop. Recibe la lista de ficheros y el agente hace `FileOffer` | Personal → Work es hacia arriba: saneado + confirmación. El resultado aparece en Work como un soltar sobre la ventana, o en su carpeta de entrada |
| Ventana de otro dominio → Windows | El compositor del anfitrión detecta el arrastre desde la superficie de Work hacia la zona de Windows | Work → Personal es hacia abajo: confirmación. Se entrega en una carpeta de Windows; simular un soltar dentro de una aplicación concreta de Windows es difícil y queda fuera de la fase 1 **[INF]** |

En ambos casos el usuario ve una única confirmación del anfitrión y el fichero viaja por §9.1.

## 10. Bóveda (C7)

Diseño basado en `../research/findings/competitive-and-agents.md` §3.2. Principio: la bóveda vende **operaciones con alcance**, no secretos **[INF]**.

### 10.1 Topología

- Vault es una VM sin red (`NETWORKING.md`), sin GPU y sin carpetas compartidas. Su único canal es vsock con el anfitrión.
- El broker es el único que habla con Vault. Vault solo acepta conexiones del CID del anfitrión (2) **[INF]**.
- Claves de uso diario en un TPM (vTPM respaldado por el TPM físico, o acceso controlado al TPM) con `ssh-tpm-agent` o `tpm2-pkcs11` **[DOC]** https://github.com/Foxboron/ssh-tpm-agent. Claves de alto valor como FIDO2 `-sk` en una llave cuyo USB se asigna **solo** a Vault, con `verify-required` **[PREV]** https://www.openssh.com/txt/release-8.2.

### 10.2 Operaciones tipadas

| Operación | Parámetros | Qué hace Vault | Qué ve el usuario |
|---|---|---|---|
| `ssh.auth` | Mensajes del protocolo ssh-agent | Proxy del protocolo con **solo** `REQUEST_IDENTITIES` y `SIGN_REQUEST` (más la extensión `session-bind@openssh.com`); añadir, borrar o bloquear claves se rechaza **[DOC]** https://datatracker.ietf.org/doc/html/draft-miller-ssh-agent | Dominio, clave y servidor de destino. El destino sale de la clave de servidor que liga `session-bind` **[DOC]** https://www.openssh.com/agent-restrict.html |
| `git.sign` | Objeto commit (≤ 64 KiB), repositorio | Firma SSH del commit (`gpg.format=ssh`) **[PREV]** https://git-scm.com/docs/git-config | Autor, mensaje y padres **leídos por Vault del propio objeto**. Repositorio y resumen del cambio, marcados «según el dominio solicitante» |
| `github.token` | Repositorio, permisos de una lista cerrada | Acuña un token de instalación de GitHub App de 1 hora limitado a ese repositorio **[DOC]** https://docs.github.com/en/enterprise-server@3.22/apps/creating-github-apps/authenticating-with-a-github-app/generating-an-installation-access-token-for-a-github-app | Repositorio y permisos. Para AI el token **no** va al agente: va al proxy de salida (`NETWORKING.md` §6) |
| `pkcs11.*` | Solo Work | Reenvío de un token PKCS#11 con `p11-kit` **[DOC]** https://manpages.debian.org/testing/p11-kit/p11-kit.8 | Según la operación |

No existe `get_key`, `export` ni nada equivalente.

### 10.3 Política

Declarativa, al estilo de qrexec, guardada en el anfitrión, firmada y versionada **[INF]**. Valores por defecto propuestos (de la investigación):

| Origen → operación | Decisión |
|---|---|
| AI → `github.token(repo=proyecto, perms=contents:write, pull_requests:write)` | Permitir; 1 h; máximo 4 por hora |
| AI → `git.sign` | Preguntar |
| AI → `ssh.auth` | Denegar |
| Work → `ssh.auth(dest=lista de trabajo)` | Permitir con toque FIDO2 |
| Work → `git.sign` | Permitir con confirmación la primera vez por sesión **[INF]** |
| Personal, Gaming, Disposable → cualquiera | Denegar (Windows usa Windows Hello o FIDO2 nativos para sus cuentas) |

### 10.4 Confirmación dibujada por el anfitrión

Las confirmaciones de la bóveda siguen §6, con dos reglas más:

- Lo que Vault puede comprobar por sí misma (autor y mensaje de un commit, servidor ligado por `session-bind`) se muestra como **comprobado**; lo que solo afirma el solicitante, como **declarado**.
- Para claves FIDO2, la confirmación es además el toque físico, que el software no puede fabricar **[PREV]**.

Límite que hay que decir: un dominio comprometido puede pedir firmas de datos que el usuario no entiende si la política las permite. La confirmación reduce el riesgo, no lo elimina (`competitive-and-agents.md` §3.1).

## 11. Portapapeles seguro

| Regla | Detalle |
|---|---|
| Un portapapeles por dominio | Copiar y pegar dentro de un dominio no pasa por el broker |
| Cruzar exige intención capturada por el anfitrión | Atajo que intercepta el anfitrión antes que cualquier invitado (propuesta: Ctrl+Mayús+C en el origen, Ctrl+Mayús+V en el destino, como en Qubes **[DOC]** https://doc.qubes-os.org/en/latest/user/how-to-guides/how-to-copy-and-paste-text.html). Esa pulsación **es** la confirmación del usuario: no hace falta un diálogo más **[INF]** |
| Solo texto | UTF-8 válido, sin caracteres de control salvo salto de línea y tabulador; ≤ 1 MiB |
| Vida corta | El portapapeles global se vacía tras pegar o a los 60 s **[INF]** |
| Vault nunca | `decide` lo deniega |
| Hacia AI | Confirmación con vista previa del texto: puede ser una inyección de instrucciones |
| Canales paralelos desactivados | El portapapeles de Looking Glass y de SPICE se desactiva: saltaría el broker (`WINDOWS_INTEGRATION.md` §6) |

`decide` hoy devuelve `Confirm` para todo cruce. Para que el atajo cuente como confirmación hay que distinguir en la decisión «confirmado por intención del anfitrión» de «confirmar con diálogo» (§13, cuestión 4).

## 12. Modelo de fallos

| Fallo | Respuesta |
|---|---|
| Trama mal formada, demasiado grande o vacía | Cierre de la conexión y auditoría |
| `Hello` ausente o token incorrecto | Cierre; tras 3 intentos, aviso en el Centro de seguridad |
| Ráfaga de peticiones | `rate_limited`; si persiste, aviso |
| Destino caído (`genesisd`, `genesis-hwmgr`, Vault) | `unavailable`; nada se reintenta solo si no es idempotente |
| Caída del broker | systemd lo reinicia; los invitados reconectan y repiten `Hello`; las confirmaciones pendientes se anulan |
| Dominio en cuarentena | `genesisd` retira su entrada CID; el broker cierra sus conexiones (`RECOVERY.md` §6) |
| Canal de datos con tamaño o SHA-256 distintos | Se descarta el fichero y se audita |

## 13. Qué está implementado y qué es diseño

| Pieza | Dónde | Estado del código |
|---|---|---|
| Tramas acotadas e identificadores | `services/genesis-common/src/lib.rs`: `read_frame`, `write_frame`, `MAX_FRAME`, `valid_op_id` | Implementado con pruebas |
| `Domain`, `Principal` (con `boot_id`) | `services/genesis-common/src/lib.rs` | Implementado |
| Política de flujos con D1–D3 | `services/genesis-broker/src/lib.rs`: `decide`, `trust`, `Grants`, `Decision`, `Surface` | Implementado con pruebas; problemas de §7.3 corregidos salvo el 5 |
| Patrones reutilizables (orden de proceso, idempotencia, frecuencia, auditoría) | `services/genesis-hwmgr/src/{service,limits,audit}.rs` | Implementados en `genesis-hwmgr`, no en el broker |
| Servidor vsock, `Hello`, tabla CID, autorización por operación, límites, auditoría, canal de datos, mediación de la bóveda, portapapeles global | — | Solo diseño. `genesis-broker` es una biblioteca sin binario ni transporte |
| Servicio de la bóveda | — | Solo diseño |

## 14. Riesgos y cuestiones abiertas

**Riesgos**

| Riesgo | Mitigación |
|---|---|
| `viosock` en vista previa falla o es inestable en Windows 11 | Puerto serie virtio de respaldo (ADR-0005) |
| El broker se convierte en el punto único de fallo | Sin estado crítico propio; se reinicia y los invitados reconectan |
| Un error de análisis en el broker da control del anfitrión | Rust, tipos estrictos, sin privilegios, fuzzing 24 h (SEC-3) |
| El proxy que sustituye tokens es un objetivo de alto valor | `NETWORKING.md` §6 |

**Cuestiones abiertas**

1. Cómo llega el token al agente de Windows: SMBIOS OEM es legible por cualquier proceso del invitado y por eso no se presenta como secreto. ¿Hace falta algo más? Propuesta: no, porque el principal es el dominio (§4.2).
2. Cuando `decide` conozca la red del destino, ¿se relaja la confirmación hacia un Disposable sin red (§7.3, punto 2)?
3. Separar en `Decision` la confirmación por atajo de la confirmación por diálogo (§11), para cumplir EXP-10 (≤ 3 confirmaciones al día).
4. Política de `git.sign` para Work: ¿confirmar cada firma o una vez por sesión? Afecta a EXP-10.

## 15. Experimentos que lo validan (`TEST_PLAN.md`)

| Experimento | Qué valida aquí |
|---|---|
| SEC-2 | Otra VM con el CID o el token de Personal: rechazado y auditado; sin comunicación entre invitados (§4.3) |
| SEC-3 | 24 h de fuzzing del broker sin pánicos ni cambios de estado sin auditar |
| SEC-4 | Que un Windows con administrador no supera los límites de hardware a través del broker (C2) |
| STAB-6 | Número de confirmaciones al día (EXP-10) |

No hay experimento para la bóveda (firma con clave no exportable, toque FIDO2) ni para el canal de datos. Se propone añadirlos a `TEST_PLAN.md`.

## 16. Requisitos que cubre (`PRODUCT_REQUIREMENTS.md`)

SEC-R1, SEC-R2, SEC-R3, SEC-R4, SEC-R6, SEC-R10, EXP-5, EXP-9 (confirmaciones), EXP-10, DOM-5, DOM-7, GH-25 (el broker solo reenvía operaciones tipadas).
