# RISKS — riesgos y bloqueos

Riesgos que pueden invalidar el proyecto o una de sus arquitecturas (encargo §27, punto 7). Probabilidad e impacto: A alta, M media, B baja. Cada riesgo tiene el experimento que lo resuelve y la consecuencia si se materializa.

## 1. Bloqueos que pueden invalidar la arquitectura vigente

| Id | Riesgo | Prob. | Impacto | Evidencia | Se resuelve con | Si se materializa |
|---|---|---|---|---|---|---|
| R1 | **El GB206 sufre el fallo de reinicio de Blackwell**: la RTX no vuelve tras apagar la VM | M | A | [DOC] confirmado en sobremesa; sin datos de portátil | GPU-2 | La RTX una vez por arranque del portátil; volver a Eco tras jugar exige reiniciar. Se puede vivir con ello, pero empeora mucho la experiencia |
| R2 | **Windows sin GPU física gasta demasiada batería** | M | A | [INF] WARP a 2880×1800 y 120 Hz carga la CPU | PWR-3 | G4 falla: perfil nativo para batería o arquitectura F |
| R3 | **La RTX no está sola en su grupo IOMMU** | B | A | [DOC/COM] puerto raíz propio en Strix Point; sin medir | GPU-0 | Sin ACS override (ADR-0007) no hay paso seguro: arquitectura F |
| R4 | **La suspensión no es fiable** con KVM, la 890M y la RTX entrando y saliendo del bus | M | A | [COM] informes variables de s2idle en Strix Point | GPU-4, STAB-1 | G3 falla: arquitectura F |
| R5 | **Looking Glass en el panel no da la latencia o la estabilidad** a 120 Hz | M | M | [COM] B7 estable, B8 en rc; sin VRR | GPU-5 | Monitor externo como vía principal de juego virtualizado; Consola nativa para el panel |
| R6 | **Rendimiento < 85 % del nativo** | M | M | [INF] sin Dynamic Boost (−15 W), copia de LG, VBS anidado | GPU-7, E5 | Juego virtualizado solo para títulos ligeros; Consola nativa para el resto |
| R7 | **Anti-trampas** (Vanguard, FACEIT, Javelin) bloquean la VM | A | M | [DOC] política oficial | No es técnico | Solo en Consola nativa (ADR-0012), si el propietario la aprueba |
| R8 | Las escrituras de potencia y curvas no tienen efecto en el GA403WP desde Linux (sin entrada en asus-armoury, `requires_fan_curve`) | M | M | [DOC] | HW-2 | GH-14 y GH-16 no podrían ofrecerse en virtualizado (su estado lo registraría `PROJECT_STATUS.md`); siguen disponibles en Consola nativa |

## 2. Riesgos de producto

| Id | Riesgo | Prob. | Impacto | Mitigación |
|---|---|---|---|---|
| R9 | En la fase 1, entrar en modo juego reinicia Windows (ADR-0011). Choca con «gestionar aplicaciones, no VM» | A | M | Guardado de sesión; objetivo < 45 s (E-UX1); fase 2 con VM Gaming separada |
| R10 | Hace falta una segunda licencia de Windows para separar Personal y Gaming | A | B | Decisión del propietario; la fase 1 funciona con una |
| R11 | La experiencia de ventanas integradas (EXP-4) es mucho trabajo y frágil | A | M | Empezar por ventanas completas de cada dominio con borde; integrar con ventanas testigo después |
| R12 | El mantenimiento del fork de G-Helper frente a upstream | M | M | Diff mínimo: transporte enchufable en `AsusACPI` (ADR-0006) |
| R13 | El alcance es enorme para un equipo pequeño | A | A | ADR-0009: servicios portables primero; puertas que cortan pronto las vías inviables |

## 3. Riesgos de seguridad aceptados o pendientes

| Id | Riesgo | Estado |
|---|---|---|
| R14 | Fase 1: Personal y Gaming comparten frontera | Aceptado (ADR-0004); ejecutables dudosos a Disposable |
| R15 | Si la auditoría de `genesis-hwmgr` no se puede escribir, se avisa pero el servicio sigue | Aceptado provisionalmente; revisar en el Hito 10 (¿detener las escrituras si no hay auditoría?) |
| R16 | El FLR quizá no borra la VRAM entre dominios | Sin verificar; se prueba junto con GPU-2 |
| R17 | Día cero en KVM, QEMU o VFIO | Residual; parches y endurecimiento de QEMU |
| R18 | El disco interno no está cifrado hoy (BitLocker desactivado [MED]) | Fuera del alcance del proyecto hasta el Hito 10; se informa al propietario |

## 4. Riesgos del laboratorio

| Id | Riesgo | Mitigación |
|---|---|---|
| R19 | Escribir por error en el NVMe interno al instalar Ubuntu en el SSD externo | Verificar modelo, serie y tamaño con el propietario antes de cualquier escritura (`TEST_PLAN.md` §9) |
| R20 | Daño térmico en HW-2 | Valores dentro de la cota medida, vigilante térmico activo y supervisión durante la prueba |
| R21 | `dgpu_disable=1` con la RTX en uso en el kernel 7.0 | Doble barrera: máquina de arrendamiento y `genesis-hwmgr`; kernel ≥ 7.4 recomendado |
| R22 | Cambiar el MUX deja el panel sin imagen en Linux | El MUX no se toca en el laboratorio |
| R23 | El instalador de Ubuntu añade su entrada a la NVRAM de UEFI y la pone la primera, aunque instale en el SSD externo; sin el SSD, el equipo puede quedarse en el firmware en vez de arrancar Windows | Elegir como destino **solo** el SSD externo, con su propia ESP: algunos instaladores ponen el cargador en la primera ESP que encuentran, que sería la interna. Desde Windows, antes y después, listar la ESP interna (solo lectura) y comprobar que no ha cambiado. Anotar el orden de arranque con `efibootmgr -v` (solo lectura) antes de instalar, comprobar después que Windows Boot Manager sigue el primero y, si no, restaurarlo con el propietario delante (`TEST_PLAN.md` §9; foto previa en `hardware/g14-ga403wp/boot/`) |
