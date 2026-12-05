# STORAGE — discos, cifrado, instantáneas, copias y saneado

Documento de diseño del almacenamiento de los dominios (encargo §13). Lo ejecutan `genesisd` (Image Manager dentro del Domain Manager) y `genesis-update` (ARCHITECTURE §7). No hay código de almacenamiento en `services/`: todo este documento es diseño.

No contiene estados de requisito (ver `PROJECT_STATUS.md`). Etiquetas de evidencia: `../research/CONSOLIDATION.md`.

## 1. Propósito

- Que cada dominio tenga su propio disco y ningún otro dominio pueda leerlo (encargo §13: «no compartas directamente el almacenamiento personal con todos los dominios»).
- Que los dominios desechables arranquen siempre desde una imagen verificada y no dejen rastro (SEC-R5).
- Que un invitado comprometido no pueda borrar las copias de seguridad (encargo §13).
- Que el cifrado no se active hasta tener una recuperación probada (encargo §24, SEC-R8).

## 2. Responsabilidades y límites

| Hace | No hace |
|---|---|
| Crear, adjuntar y retirar los discos de cada dominio | Montar el disco de un invitado en el anfitrión para leer ficheros (salvo restauración explícita, §6.3) |
| Verificar imágenes base antes de usarlas | Compartir carpetas entre dominios (sin virtio-fs compartido) |
| Instantáneas y copias al NAS desde el anfitrión | Dar a un invitado credenciales del NAS (encargo §12) |
| Saneado de ficheros que suben de confianza, en un Disposable | Sanear dentro del anfitrión: el anfitrión no interpreta ficheros de invitados |
| Cifrado de los volúmenes en reposo, cuando la recuperación esté probada | Tocar el NVMe interno sin autorización (encargo §24; `TEST_PLAN.md` §9) |

## 3. Punto de partida medido

| Hecho | Valor | Evidencia |
|---|---|---|
| Disco interno | NVMe de 2 TB, GPT; Windows lo ocupa entero (855 GB libres) | **[MED]** `CONSOLIDATION.md` §2 |
| Cifrado actual | BitLocker **desactivado** en C: | **[MED]** |
| Laboratorio | Ubuntu en un SSD externo identificado; el interno no se toca | `TEST_PLAN.md` §9 |

Consecuencia: todo lo que sigue se prueba primero en el SSD externo. Cómo se pasa al disco interno (convertir el Windows actual en VM, particionar, o un disco nuevo) es una decisión del propietario (§10, cuestión 1).

## 4. Un disco por dominio

### 4.1 Formatos

| Opción | Ventajas | Inconvenientes | Evidencia |
|---|---|---|---|
| RAW sobre volumen LVM fino | Rendimiento cercano al dispositivo; instantáneas baratas del volumen | El volumen fino puede llenarse si se sobreasigna | **[DOC]** https://man7.org/linux/man-pages/man7/lvmthin.7.html |
| QCOW2 | Capas (fichero base + capa de escritura), instantáneas internas o externas, cifrado LUKS propio | Algo más de sobrecarga | **[DOC]** https://www.qemu.org/docs/master/system/images.html |
| RAW en fichero sobre ext4/XFS | Simple | Instantáneas solo copiando | **[DOC]** misma URL |
| Btrfs | Instantáneas y sumas de verificación | La copia en escritura fragmenta las imágenes de VM; `nodatacow` quita las sumas de verificación **[DOC]** https://btrfs.readthedocs.io/en/latest/Administration.html | — |

Decisión de diseño **[INF]**, a confirmar con medidas:

| Dominio | Formato | Motivo |
|---|---|---|
| Windows (ambos perfiles, mismo disco) | RAW sobre volumen LVM fino | Rendimiento (PERF-3) e instantáneas del volumen |
| Work | RAW sobre volumen LVM fino | Igual |
| Vault | RAW sobre volumen LVM fino, cifrado aparte | Aislamiento de claves |
| AI | QCOW2: base de solo lectura verificada + capa de escritura efímera; el proyecto en un volumen aparte | Desechable; el proyecto sobrevive a la VM |
| Disposable | QCOW2: base verificada + capa efímera | Desechable |

Controlador: virtio-blk por rendimiento; virtio-scsi donde haga falta TRIM o muchos discos **[DOC]** https://www.qemu.org/docs/master/system/devices/virtio-scsi.html. En Windows, `viostor` y `vioscsi` de virtio-win **[DOC]** https://github.com/virtio-win/kvm-guest-drivers-windows.

### 4.2 Reglas

- Un dominio nunca recibe el volumen de otro. Las plantillas no tienen `<filesystem>` compartido (`DOMAIN_MANAGER.md` §4.1).
- El volumen fino **no se sobreasigna** por encima del espacio físico: un volumen fino lleno detiene la escritura de todos los dominios a la vez **[DOC]** lvmthin(7). `genesisd` lo vigila y avisa antes del 80 % **[INF]**.
- Bloqueo de discos con `virtlockd` para que dos VM no abran el mismo volumen (`DOMAIN_MANAGER.md` §4.3, P-1).

## 5. Imágenes base verificadas y desechables

| Paso | Detalle |
|---|---|
| Construcción | Imágenes base de Disposable (Linux y, si se decide, Windows) y de AI construidas de forma reproducible, firmadas por el proceso de actualización (`RECOVERY.md` §2) |
| Verificación | Antes de cada uso: firma de la imagen o dm-verity sobre ella **[DOC]** https://docs.kernel.org/admin-guide/device-mapper/verity.html. Una imagen que no verifica no se usa |
| Uso | La base se abre en solo lectura; las escrituras van a una capa QCOW2 nueva por instancia |
| Destrucción | Al parar: se borra la capa. Si el volumen que la contiene está cifrado con una clave efímera generada al arrancar la instancia, borrar la clave basta para que lo escrito sea ilegible **[INF]** |

«Destrucción sin rastros en disco» (SEC-R5) depende de esa clave efímera: en un SSD, borrar un fichero no garantiza que los bloques desaparezcan **[INF]**.

Una imagen base de Windows para Disposable necesita licencia propia **[INF]**; hasta resolverlo, Disposable es Linux.

## 6. Instantáneas

### 6.1 Cuándo

| Momento | Dominio | Tipo |
|---|---|---|
| Antes de cada actualización de Windows o de Work (si el agente avisa de que va a actualizar) | Windows, Work | Instantánea del volumen |
| Antes de cada restauración | El restaurado | Instantánea del volumen (para poder deshacer la restauración) |
| Diaria, con cargador | Windows, Work, Vault | Instantánea del volumen; se conservan las últimas 7 **[INF]** |
| Antes de cambiar de perfil del Windows | Ninguna | No hace falta: el disco no cambia |

### 6.2 Coherencia

- Con la VM parada: coherente.
- Con la VM en marcha: coherente frente a caídas, salvo que el agente de QEMU congele los sistemas de ficheros (`guest-fsfreeze-freeze`, que en Windows usa VSS) **[DOC]** https://www.qemu.org/docs/master/interop/qemu-ga-ref.html. El agente de QEMU es un canal más con el invitado; su respuesta no se cree, solo se usa para mejorar la coherencia.

### 6.3 Restaurar

Restaurar un volumen entero desde una instantánea o desde el NAS lo hace el anfitrión con la VM parada (`RECOVERY.md` §7). Recuperar ficheros sueltos de una instantánea («recuperar archivos permitidos», encargo §11.3) se hace arrancando la instantánea en un Disposable sin red y sacando los ficheros por el broker, nunca montándola en el anfitrión **[INF]**.

## 7. Saneado de ficheros

Cuando el broker decide `SanitizeThenDeliver` (`SECURE_BROKER.md` §7), el fichero se procesa en un Disposable **sin red** creado para ese fichero y destruido al terminar. El anfitrión solo mueve bytes.

| Tipo | Saneado | Coste para el usuario | Referencia |
|---|---|---|---|
| PDF | Renderizar cada página a píxeles y reconstruir un PDF | Se pierde el texto seleccionable salvo OCR; tamaño mayor | Qubes PDF converter **[DOC]** https://github.com/QubesOS/qubes-app-linux-pdf-converter; Dangerzone **[DOC]** https://github.com/freedomofpress/dangerzone |
| Documentos de Office | Convertir a PDF saneado como el anterior | Ya no es editable | Dangerzone **[DOC]** |
| Imágenes | Decodificar y volver a codificar; quitar metadatos | Pérdida mínima | Qubes img-converter **[DOC]** https://github.com/QubesOS/qubes-app-linux-img-converter |
| Texto plano y código | Validar UTF-8 y quitar caracteres de control y bidireccionales | Ninguno | **[INF]** |
| Archivos comprimidos | Extraer en el Disposable con límites de tamaño y número, sanear cada miembro | Lento con muchos ficheros | **[INF]** |
| Ejecutables, instaladores, scripts | **No se pueden sanear** | Solo se entregan a Disposable, o al destino con confirmación explícita y advertencia | **[INF]** |

Entregar el original sin sanear es posible, pero exige una confirmación aparte en el anfitrión y el fichero llega marcado como no confiable en el destino (en Windows, con la marca de origen de Internet) **[DOC]** https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-fscc/6e3f7352-d11c-4d76-8c39-2516a9df36e8.

## 8. Cifrado

### 8.1 Diseño

| Qué | Cómo | Evidencia |
|---|---|---|
| Volúmenes de dominios | LUKS2 en el anfitrión, uno por dominio o un contenedor común con volúmenes finos dentro | **[DOC]** https://gitlab.com/cryptsetup/cryptsetup |
| Desbloqueo | TPM2 con política de PCR (solo abre si arrancó la imagen esperada) + PIN opcional | **[DOC]** https://www.freedesktop.org/software/systemd/man/latest/systemd-cryptenroll.html |
| Clave de recuperación | Obligatoria, generada al cifrar y guardada fuera del equipo por el propietario | **[INF]** |
| Estado del vTPM (swtpm) | Dentro de un volumen cifrado; libvirt admite además cifrarlo con un secreto **[DOC]** https://libvirt.org/formatdomain.html#tpm-device | — |
| BitLocker en el Windows invitado | Opcional, con el vTPM. No sustituye al LUKS del anfitrión | **[INF]** |
| Vault | Volumen propio; las claves de uso viven además en el TPM o en FIDO2 | `SECURE_BROKER.md` §10 |
| Perfil Consola nativo (ADR-0012) | BitLocker propio; no monta los volúmenes de Linux | ADR-0012 |
| TRIM a través de LUKS | Desactivado por defecto: activarlo revela qué bloques están en uso **[DOC]** https://man7.org/linux/man-pages/man8/cryptsetup.8.html (`--allow-discards`). Se decide al medir el rendimiento | — |

### 8.2 Condición para activarlo (SEC-R8, encargo §24)

**No se cifra ningún volumen con datos hasta completar estos pasos en el SSD de laboratorio:**

1. Cifrar un volumen de prueba con TPM2 + clave de recuperación.
2. Abrirlo con la clave de recuperación sin el TPM (simulando un cambio de PCR por actualización de firmware).
3. Actualizar el kernel o el UKI y comprobar que la política de PCR se renueva o que la recuperación funciona.
4. Restaurar el volumen desde la copia del NAS en otro disco (§9.4).
5. Registrar el procedimiento y que el propietario guarde la clave de recuperación.

Hoy BitLocker está desactivado en el Windows nativo **[MED]**: un robo del portátil expone el disco. Activarlo en el Windows nativo es decisión del propietario y está fuera del alcance de este documento.

## 9. Copias de seguridad al NAS

### 9.1 Principios

- Las hace **el anfitrión**. Ningún invitado tiene credenciales del NAS ni ruta de red hacia él (encargo §12; `NETWORKING.md`).
- Un invitado comprometido no puede borrar copias porque no llega al NAS. Un anfitrión comprometido tampoco debería poder: las credenciales del anfitrión son de **solo añadir** (§9.2).
- Las copias van cifradas antes de salir del portátil.

### 9.2 Herramienta y modo

| Pieza | Propuesta | Evidencia |
|---|---|---|
| Programa | restic: cifrado, deduplicación por bloques | **[DOC]** https://restic.readthedocs.io/ |
| Servidor en el NAS | `rest-server` en modo `--append-only`: el cliente puede añadir pero no borrar | **[DOC]** https://github.com/restic/rest-server |
| Segunda barrera | Instantáneas del propio NAS, gestionadas solo desde el NAS | **[PREV]** funciones de instantáneas de QNAP; sin verificar en el TS-464 |
| Purga | La poda de copias antiguas la hace un proceso en el NAS con otras credenciales, nunca el portátil | **[INF]** |
| Clave de cifrado de las copias | En el anfitrión, más una copia fuera de línea en poder del propietario. Sin ella, las copias no sirven | **[INF]** |
| Transporte | LAN o Tailscale de administración del anfitrión (`NETWORKING.md` §7) | — |

### 9.3 Qué se copia

| Dominio | Qué | Cómo | Frecuencia propuesta |
|---|---|---|---|
| Windows | Volumen entero | Instantánea del volumen → lectura de la instantánea → restic | Diaria con cargador |
| Work | Volumen entero | Igual | Diaria |
| Vault | Volumen cifrado tal cual | Igual | Semanal y tras cada cambio de política |
| AI | Solo los volúmenes de proyecto | Igual | Al terminar cada tarea |
| Disposable | Nada | — | — |
| Management OS | Configuración (`/etc` gestionada, diario, auditoría), no la imagen: la imagen se reconstruye | Ficheros | Diaria |

Copiar el volumen entero de Windows por bloques evita dar al invitado acceso al NAS, pero es más pesado que copiar ficheros. La deduplicación de restic sobre imágenes de disco no se ha medido en este equipo **[INF]**.

**Límite de la bóveda:** las claves no exportables (TPM, FIDO2) **no** están en ninguna copia, por diseño. Si se pierde el TPM o la llave, hay que volver a generar las claves y registrarlas en los servicios. Por eso se recomienda una segunda llave FIDO2 de respaldo guardada aparte **[INF]**.

### 9.4 Prueba de restauración

Una copia que no se ha restaurado no cuenta (OPS-1: «restauración probada»). Procedimiento mínimo: restaurar el volumen de Work en el SSD de laboratorio, arrancarlo en una VM sin red y comprobar que abre. Repetir tras cualquier cambio de herramienta o de clave.

## 10. Riesgos y cuestiones abiertas

**Riesgos**

| Riesgo | Efecto | Mitigación |
|---|---|---|
| Volumen fino lleno | Todos los dominios se quedan sin escritura | Sin sobreasignación; aviso al 80 % |
| Perder la clave de recuperación o la de las copias | Datos o copias irrecuperables | Procedimiento de §8.2; copia fuera de línea |
| Actualización de firmware cambia los PCR | El volumen no abre solo | Clave de recuperación; renovar la política al actualizar |
| Saneado demasiado agresivo | El usuario pide siempre el original y el saneado pierde sentido | Medir en STAB-6 cuántas veces se pide el original |
| Copia por bloques del Windows demasiado lenta por Wi-Fi | Copias que no terminan | Solo con cargador; medir |

**Cuestiones abiertas**

1. **Cómo llega Windows a ser una VM.** El Windows actual es nativo, ocupa todo el NVMe, es una Insider Preview con módulos de AtlasOS y tiene la licencia minorista **[MED]**. Opciones: convertir esa instalación en imagen de VM; instalar un Windows limpio en la VM y mover los datos; o un disco nuevo. Afecta a la licencia, a la línea base de rendimiento y al particionado del disco interno, que necesita autorización. Decide el propietario.
2. **¿Un LUKS por dominio o uno común?** Uno por dominio permite claves distintas (por ejemplo, Vault con PIN aparte) a costa de más gestión.
3. **TRIM a través de LUKS:** rendimiento frente a revelar el uso de bloques.
4. **Disposable con Windows:** licencia de la imagen base.

## 11. Experimentos que lo validan

`TEST_PLAN.md` no tiene ningún experimento de almacenamiento. Se propone añadir:

| Propuesta | Pregunta |
|---|---|
| STO-1 | Rendimiento de RAW sobre LVM fino frente a QCOW2 con virtio-blk y virtio-scsi, comparado con BASE-3 (DiskSpd) |
| STO-2 | Procedimiento de §8.2 completo, con un cambio de PCR provocado |
| STO-3 | Restauración de §9.4 desde el NAS, con tiempo medido |
| STO-4 | Destrucción de un Disposable: comprobar que la capa no es legible tras borrar la clave efímera |
| STO-5 | Un invitado con administrador intenta llegar al NAS (debe fallar por red, ver `NETWORKING.md`) |

Relacionados que ya existen: BASE-3 y PERF-3 (rendimiento de disco), STAB-6 (sin pérdidas de datos en una semana).

## 12. Requisitos que cubre (`PRODUCT_REQUIREMENTS.md`)

SEC-R5, SEC-R6, SEC-R8, OPS-1, OPS-2 (parte de datos), DOM-4, DOM-6, DOM-7, PERF-3 (disco).
