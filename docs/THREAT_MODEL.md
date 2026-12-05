# THREAT_MODEL — modelo de amenazas

Supuesto base (encargo §11): **cualquier dominio de usuario puede estar comprometido por completo, incluso con privilegios de administrador o en el kernel.** El objetivo no es que nada se comprometa, sino que el compromiso de un dominio no se extienda a los demás ni al anfitrión, y que el usuario pueda recuperarse.

Los controles se describen en `SECURITY.md`; aquí se razona qué protegen.

## 1. Activos

| Activo | Dónde vive | Valor |
|---|---|---|
| Claves SSH, GPG y de firma; tokens de infraestructura | Vault | Crítico: dan acceso a servidores, repositorios y clientes |
| Código y datos de trabajo, credenciales de trabajo | Work | Alto |
| Datos personales, sesiones del navegador, correo | Personal | Alto |
| Cuentas de juego, partidas | Gaming (o perfil «Juego») | Medio |
| Proyectos en los que trabaja un agente | AI (una microVM por tarea, con el proyecto montado) | Alto en ese proyecto; nulo fuera |
| Integridad del anfitrión: imagen, políticas, registros | Management OS | Crítico: es la raíz de todo lo anterior |
| Integridad física: temperaturas, batería, firmware | Hardware | Alto: daños irreversibles |

## 2. Atacantes

| Id | Atacante | Capacidad supuesta |
|---|---|---|
| T1 | Malware en Personal o en Gaming: infostealer, ransomware, controlador malicioso, mod o trampa | Administrador o kernel de ese Windows; tráfico libre por el canal del agente y de G-Helper |
| T2 | Documento o ejecutable hostil abierto en Disposable | Kernel de Disposable |
| T3 | Agente de IA manipulado (inyección de instrucciones, dependencia comprometida) | Todo lo de su microVM; habla con el broker y con su proxy de salida |
| T4 | Red hostil: Wi-Fi pública, LAN comprometida | Tráfico de red de cualquier dominio |
| T5 | Dispositivo USB o Thunderbolt malicioso | DMA y HID, mientras se conecta |
| T6 | Ladrón del portátil, apagado o en suspensión | Acceso físico, sin credenciales |
| T7 | Cadena de suministro: imagen, paquete o actualización manipulados | Código ejecutado en el anfitrión o en un dominio |
| T8 | Escape de VM por un fallo de KVM, QEMU o VFIO | Código en el proceso QEMU o en el kernel del anfitrión |

Fuera de alcance: atacantes con acceso físico prolongado y equipo de laboratorio (microsondas, ataques al fTPM por glitching), firmware ASUS o AMD malicioso de fábrica, y canales laterales de CPU entre dominios más allá de lo que mitigan el kernel y el reparto de núcleos (ver §5).

## 3. Fronteras de confianza

```
 [Hardware + firmware] ── raíz: Secure Boot, fTPM, AMD-Vi
          │
 [Management OS] ── genesisd · hwmgr · broker · shell (dibuja indicadores, SAK)
   │vsock     │vsock     │vsock    │vsock     │vsock
 Personal   Gaming     Work       AI×N      Disposable      Vault (sin red)
```

Cada flecha es una frontera. Todo lo que cruza una de ellas lo media el broker o un servicio del anfitrión con un protocolo tipado. No hay carpetas compartidas, ni portapapeles compartido por defecto, ni red entre dominios.

## 4. Escenarios

| # | Escenario | Atacante | Sin Genesis (Windows nativo) | Con Genesis: control | Riesgo residual |
|---|---|---|---|---|---|
| S1 | Un infostealer en Personal busca claves SSH y tokens | T1 | Los encuentra en el perfil del usuario | Las claves están en Vault y no se exportan; Personal pide firmas por el broker con confirmación dibujada por el anfitrión | Puede pedir firmas mientras el usuario confirma por costumbre. Mitigación: confirmación con detalle (repositorio, host) y límite de frecuencia |
| S2 | Ransomware en Personal | T1 | Cifra todo el disco y las unidades conectadas | Solo ve el disco de Personal; instantáneas del anfitrión y copias al NAS fuera de su alcance | Pierde el trabajo desde la última instantánea |
| S3 | Windows comprometido intenta dañar el hardware por la API de G-Helper | T1 | Con G-Helper nativo, administrador = control total de ACPI | `genesis-hwmgr`: operaciones tipadas, cota de curvas, rangos y vigilante térmico (`HARDWARE_API.md`) | Puede elegir Turbo y fundir batería; no puede superar la envolvente |
| S4 | Windows falsifica una ventana de Work o un aviso del sistema para robar credenciales | T1 | Funciona | Work y Vault los dibuja el anfitrión con un borde que Windows no controla; SAK siempre llega al anfitrión | El usuario puede no mirar el borde. Mitigación: ningún secreto se teclea nunca en Windows por diseño |
| S5 | Un agente manipulado intenta leer otros proyectos o exfiltrar | T3 | Con el agente en el escritorio, lee todo | MicroVM por tarea; solo el proyecto montado; proxy de salida con lista; sin credenciales de larga vida; revisión antes de integrar cambios | Puede exfiltrar el proyecto montado hacia un destino permitido |
| S6 | Documento malicioso abierto en Disposable intenta salir | T2 | — | Sin red o red aislada; sin credenciales; se destruye | Escape de VM (S10) |
| S7 | Un fichero de Personal hacia Work lleva una carga | T1 | — | Saneado en una VM desechable y entregado al destino conservado (broker, D1) | El saneado no es perfecto: confirmación y límite de tipos |
| S8 | Robo del portátil | T6 | Sin BitLocker (situación actual [MED]): datos legibles | LUKS2 con TPM + PIN en el anfitrión; disco por dominio cifrado; Vault con FIDO2 | Ataques físicos avanzados (fuera de alcance). **El cifrado no se activa sin recuperación verificada** |
| S9 | USB malicioso | T5 | Windows lo monta | El anfitrión retiene el USB; se asigna a un dominio con una regla visible; DMA de USB4 bajo IOMMU | Un HID malicioso asignado al dominio con foco puede teclear en él |
| S10 | Escape de VM | T8 | — | QEMU sin privilegios con seccomp, AppArmor o SELinux (perfiles de libvirt); IOMMU estricto; sin ACS override; parches al día | Una vulnerabilidad de día cero en KVM sigue siendo crítica |
| S11 | Actualización manipulada | T7 | — | Imágenes firmadas, A/B con vuelta atrás, verificación antes de activar | Robo de la clave de firma. Mitigación: clave en hardware, fuera del equipo |
| S12 | Una VM usa el CID o el token de otra para hablar con el broker | T1 | — | La identidad la asigna el anfitrión por CID + token por arranque; el mensaje nunca declara dominio (prueba en `protocol.rs`) | SEC-2 pendiente de medir |
| S13 | Abuso del broker: inundar de peticiones, mensajes enormes, ids repetidos | T1–T3 | — | Tramas ≤ 64 KiB, limitación por dominio, idempotencia con detección de conflicto, denegación por defecto | Degradación del propio dominio atacante |
| S14 | La GPU arrastra estado entre dominios: VRAM de Gaming leída por AI | T1/T3 | — | Reinicio y verificación entre arrendamientos; `reset_method` vacío prohibido; cuarentena si falla | Depende de que el FLR limpie de verdad la VRAM [INF, sin verificar] |
| S15 | Ataque de red a un dominio | T4 | Firewall de Windows | nftables por dominio en el anfitrión; Work y Vault sin exposición; Disposable sin LAN | Fallos del propio dominio en su tráfico permitido |

## 5. Decisiones que reducen la seguridad a sabiendas

| Decisión | Por qué | Contrapartida |
|---|---|---|
| Fase 1: Personal y Gaming comparten instalación (ADR-0004) | Una licencia; separar exige GPU-2 | Un mod o una trampa comprometen Personal. Los ejecutables dudosos van a Disposable |
| Perfil Consola nativo (ADR-0012, propuesto) | Anti-trampas sin VM | En ese arranque no hay aislamiento: Work y Vault no existen allí |
| Hilos SMT dentro de una VM | Rendimiento | Los hermanos SMT nunca se reparten entre dominios distintos (`topology.rs`) |
| VBS dentro de Windows invitado | Se mantiene (ADR-0007) | Coste de rendimiento por medir; no se desactiva para ganar FPS |

## 6. Verificación

| Experimento | Escenarios |
|---|---|
| SEC-1 | S9, S10 |
| SEC-2 | S12 |
| SEC-3 (fuzzing) | S3, S13 |
| SEC-4 | S3 |
| GPU-2 con comprobación de VRAM | S14 |
| Revisión independiente del diseño por escenario | Todos; antes del Hito 10 |
