# SECURITY — arquitectura de seguridad

Controles que responden a `THREAT_MODEL.md` (encargo §11). Para informar de una vulnerabilidad, ver `../SECURITY.md` en la raíz. Estado de cada control: `PROJECT_STATUS.md`.

## 1. Cadena de arranque

| Control | Diseño | Notas |
|---|---|---|
| Arranque verificado | Secure Boot con las claves de fábrica + shim firmado de Ubuntu. Más adelante, UKI firmada propia | Secure Boot está activo [MED]. **No se cambian las claves de Secure Boot sin autorización** (encargo §24) |
| Arranque medido | PCR del fTPM; desbloqueo de LUKS2 ligado a los PCR 7 y 11 con PIN | Lo hace systemd-cryptenroll [DOC]. Se diseña en el Hito 10 |
| Cifrado del anfitrión | LUKS2 con TPM + PIN; clave de recuperación fuera del equipo | **Solo tras verificar la recuperación** en el SSD externo de laboratorio |
| Cifrado de invitados | BitLocker en Windows con vTPM (swtpm, estado cifrado en el anfitrión); LUKS2 en los Linux | El estado de swtpm se guarda en el volumen cifrado del anfitrión |
| Imagen del anfitrión | Raíz A/B de solo lectura (systemd-sysupdate) a medio plazo; laboratorio con Ubuntu clásico mínimo (ADR-0002) | Hito 10 |

## 2. Aislamiento

| Control | Diseño |
|---|---|
| IOMMU estricto | AMD-Vi activo y en modo estricto en el anfitrión. Sin `iommu=pt` |
| Protección DMA | USB4 y Thunderbolt bajo IOMMU; dispositivos externos retenidos por el anfitrión hasta que se asignan |
| Sin atajos | Sin ACS override, sin `allow_unsafe_interrupts` y sin ocultar el hipervisor (ADR-0007) |
| QEMU | Un proceso por VM, usuario sin privilegios, seccomp de QEMU (`-sandbox on`), perfil AppArmor de libvirt (sVirt) |
| CPU | Hermanos SMT nunca repartidos entre dominios; núcleos fijados por dominio (`topology.rs`) |
| GPU | Reinicio y verificación entre arrendamientos; cuarentena si falla; nunca `reset_method` vacío (`GPU_SWITCHING.md`) |
| Red | Un puente o red por dominio, nftables en el anfitrión y denegación por defecto entre dominios (`NETWORKING.md`) |
| Almacenamiento | Un disco por dominio; sin carpetas compartidas; ficheros solo por el broker (`STORAGE.md`) |

## 3. Servicios del anfitrión

| Servicio | Privilegio | Endurecimiento systemd previsto |
|---|---|---|
| `genesis-broker` | Sin privilegios | `DynamicUser`, `ProtectSystem=strict`, `PrivateTmp`, sin capacidades, `RestrictAddressFamilies=AF_VSOCK AF_UNIX`, `SystemCallFilter=@system-service` |
| `genesis-hwmgr` | Escritura solo en la lista cerrada de sysfs | Usuario propio; `ReadWritePaths` limitado a los atributos del perfil; sin capacidades; `RestrictAddressFamilies=AF_UNIX` |
| `genesisd` | Acceso a libvirt | Usuario en el grupo de libvirt; sin root |
| `genesis-shell` | Sesión del anfitrión | Sin red |

Principios del código, todos implementados en los prototipos:
- Denegar por defecto (`policy.rs`, `genesis-broker`).
- Identidad desde el transporte, nunca desde el mensaje.
- Tramas acotadas.
- Esquemas cerrados (`deny_unknown_fields`).
- Idempotencia con detección de conflictos.
- Limitación de frecuencia.
- Auditoría de cada escritura y denegación.
- Ninguna operación genérica ni ruta arbitraria.

## 4. Camino de confianza

- El compositor del anfitrión dibuja un **borde por dominio** y las ventanas de Work y Vault. Windows nunca recibe sus píxeles ni su teclado.
- **SAK:** el anfitrión intercepta una combinación antes de reenviar la entrada a cualquier invitado y abre el centro de seguridad a pantalla completa. La combinación exacta está por definir en el Hito 1 (HW-4).
- Toda confirmación importante la dibuja el anfitrión: firmar desde Vault, fichero hacia más confianza, entregar un USB, arrendar la RTX.

## 5. Secretos

- Vault sin red. Claves SSH en el TPM (ssh-tpm-agent) o llaves FIDO2 `sk-`; nunca se exportan.
- Los dominios piden **operaciones**, no secretos: «firma este commit», «firma este reto SSH para este host».
- Tokens de vida corta para AI, con alcance por proyecto y revocación inmediata.
- El proxy de salida de AI enmascara los tokens: el agente usa un marcador y el proxy pone el token real (`research/findings/competitive-and-agents.md`).

## 6. Actualizaciones y cadena de suministro

- Imágenes y paquetes firmados; verificación antes de activar; A/B con vuelta atrás automática si el arranque falla.
- SBOM por compilación (`../sbom/README.md`); dependencias de Rust fijadas en `Cargo.lock`; auditoría con `cargo audit` y `cargo deny` en CI (pendiente de activar).
- Las plantillas de Disposable y AI se reconstruyen desde imágenes con hash conocido.

## 7. Respuesta y recuperación

Encargo §11.3. Desde el centro de seguridad del anfitrión, sin depender de Windows:
- aislar un dominio (pausarlo y cortar su red);
- revocar sus permisos en el broker;
- conservar sus registros;
- restaurar una instantánea o imagen;
- recuperar ficheros permitidos hacia otro dominio a través del saneado;
- reconstruir un desechable.

Detalle en `RECOVERY.md`.

## 8. Lo que no está hecho

Ningún control de este documento está desplegado en el G14. Las piezas con prototipo y pruebas de lógica son la política del broker, la API acotada de hardware, la identidad en el sobre y la máquina de arrendamiento de la GPU. El resto es diseño. Ver `PROJECT_STATUS.md`.
