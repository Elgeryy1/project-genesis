# GPU_SWITCHING — modos de GPU y arrendamiento de la RTX

Cómo se mantienen los modos Eco, Standard, Optimized y Ultimate de G-Helper cuando la RTX 5070 Laptop puede estar asignada a una VM. Decisiones: ADR-0011 (solo en frío) y ADR-0012 (Consola nativa). Experimentos: GPU-0…GPU-8 de `TEST_PLAN.md`.

## 1. Hechos de partida

| Hecho | Evidencia |
|---|---|
| Eco en G-Helper (`dgpu_disable`) saca la RTX del bus PCI en este equipo | [MED] inventario 2026-12-04: dispositivo no presente con Eco |
| `gpu_mux_mode` exige reiniciar; con el MUX en dGPU, `dgpu_disable` devuelve -EBUSY | [DOC] ABI asus-wmi y `asus-armoury.c` |
| El kernel 7.4 rechaza `dgpu_disable` si la dGPU está en D0 o el MUX está en dGPU; Ubuntu 26.04 trae 7.0, sin esa protección | [DOC] `research/findings/ghelper-asus-linux.md` §5.5 |
| La RTX está sola en su puerto raíz en Strix Point; grupos IOMMU sin medir en este modelo | [DOC/COM]; GPU-0 pendiente |
| Fallo de reinicio (FLR) de Blackwell confirmado en sobremesa; sin datos del GB206 de portátil | [DOC] LKML 2026-04; GPU-2 pendiente |
| Una VM con un dispositivo VFIO asignado no puede suspenderse | [DOC] |
| No hay casos recientes de conexión en caliente de una GPU NVIDIA a un Windows invitado | [INF, por ausencia] |
| HDMI y USB-C derecho cuelgan de la RTX; USB4 izquierdo de la 890M | [COM] |
| Dentro de una VM no hay Dynamic Boost ni Advanced Optimus | [INF] `gpu-virtualization.md` §8 |

## 2. Quién hace qué

| Pieza | Responsabilidad | Código |
|---|---|---|
| `genesisd` (`genesis-core::gpu_lease`) | Decide qué VM recibe la RTX y cuándo. Lleva la máquina de estados y el diario. Ordena arrancar y parar VM, reiniciar y verificar la GPU y encenderla o apagarla | `services/genesis-core/src/gpu_lease.rs`, `journal.rs` |
| `genesis-hwmgr` (`gpu.rs`) | Ofrece los modos de G-Helper por la API. **Última barrera:** nunca escribe `dgpu_disable=1` si hay arrendamiento o si el MUX está en dGPU, aunque se lo pida el propio anfitrión | `services/genesis-hwmgr/src/gpu.rs` |
| Backend sysfs | Escribe `dgpu_disable` y lee `gpu_mux_mode`. Rechaza apagar con el MUX en dGPU: la misma regla que el kernel 7.4, reproducida para el 7.0 | `backend/sysfs.rs` |
| Contrato C5 | `genesisd` informa a `genesis-hwmgr` de la situación de la GPU: libre, arrendada o en cuarentena (`NotifyHold`) | `GpuCoordinator::set_hold`; con la GPU no libre no se cambia su encendido |

La regla de seguridad está en dos sitios independientes a propósito: la máquina de estados no emite el apagado y el servicio de hardware lo rechaza.

## 3. Máquina de arrendamiento

```
           PowerOnRequested            PoweredOn
   Off ───────────────────► PoweringOn ─────────► Idle ◄──────────────┐
    ▲                           │ PowerOnFailed     │ AssignRequested  │ ResetOk
    │ PoweredOff                ▼                   ▼                  │
PoweringOff ◄──────────────── (Off)            Starting ──VmStarted──► Assigned
    ▲  ▲ PowerOffRequested                          │ VmStartFailed      │ StopRequested
    │  └──────────────────── Idle                   │ / VmStopped        ▼
    │ RecoverRequested                              └────────────► Resetting ◄── Stopping
    │ (solo si P3/P4 lo validan)                                      │   VmStopped
Quarantined ◄─────────────────────────────────────────── ResetFailed ─┘
```

Invariantes, con prueba en `gpu_lease.rs`:

| Id | Invariante | Prueba |
|---|---|---|
| I1 | Nunca `SetDgpuPower(false)` en Starting, Assigned, Stopping ni Resetting | `power_off_refused_while_leased` + 200 secuencias aleatorias |
| I2 | No se suspende con la RTX en una VM: primero se detiene la VM | `suspend_check` |
| I3 | Tras parar la VM, la GPU se reinicia y se verifica antes de reasignarse; si falla, cuarentena | `crash_and_failed_reset_quarantine` |
| I4 | La cuarentena solo se recupera con un ciclo de `dgpu_disable` si `power_cycle_recovers` (P3/P4); si no, hay que reiniciar el equipo | Ídem |
| I5 | Solo en frío: la VM arranca ya con la RTX | Diseño: no existe ningún evento de conexión en caliente |
| — | El titular que conoce `genesis-hwmgr` coincide siempre con el del estado | `invariants_hold_under_random_events` |

Solo Gaming y AI pueden recibir la RTX (`LeaseConfig::eligible`). Personal en la fase 1 no la recibe como dominio: la recibe el **perfil de hardware «Juego»** de la misma instalación, que el orquestador trata como una VM aparte.

## 4. Modos de G-Helper en la arquitectura

| Modo | Nativo (G-Helper) | Genesis | Cambio visible |
|---|---|---|---|
| **Eco** | `dgpu_disable=1` | Igual, si no hay arrendamiento. Con arrendamiento: `busy` y el mensaje «cierra el juego» | Ninguno |
| **Standard** | `dgpu_disable=0` | Enciende la RTX y la deja ligada a vfio-pci sin VM. Se usa al arrancar el perfil «Juego» | Ninguno |
| **Optimized** | Eco con batería, Standard con cargador | Igual, con histéresis de 5 s, y nunca apaga una RTX arrendada | Ninguno |
| **Ultimate** | MUX a dGPU y reinicio | Perfil de arranque Consola, Windows nativo (ADR-0012, pendiente). La API responde `awaiting_reboot` y no escribe nada | Reinicio del portátil |

Durante una sesión de juego virtualizada la RTX está en Standard de hecho, aunque el usuario tenga Eco u Optimized elegido. Al terminar el juego se vuelve al modo elegido. Así el usuario no tiene que acordarse de cambiar el modo [INF, decisión de diseño].

## 5. Secuencias

### 5.1 Entrar en modo juego (fase 1)

1. Diario: `Begin StartGamingVm`.
2. Pedir a Windows que guarde la sesión y apagar la VM Personal. Personal y Juego son la misma instalación y no pueden correr a la vez.
3. `PowerOnRequested` → `dgpu_disable=0` → esperar el dispositivo → ligar a vfio-pci (`PoweredOn`).
4. `AssignRequested{vm: personal-juego, domain: Personal}` → `NotifyHold(Leased(Personal))` → arrancar el perfil «Juego» con la RTX y los núcleos Zen 5.
5. `VmStarted` → diario `Commit`.

Si falla en cualquier paso: diario `Abort`, parar lo arrancado, reiniciar y verificar la GPU, apagarla y volver a arrancar Personal. El objetivo total es < 45 s (E-UX1).

### 5.2 Salir del modo juego

`StopRequested` → apagar la VM → `VmStopped` → reiniciar y verificar (`ResetAndVerify`) → `ResetOk` → `NotifyHold(Free)` → si el modo elegido es Eco u Optimized con batería: `dgpu_disable=1` → arrancar Personal.

### 5.3 Suspender con la tapa

`suspend_check()`:

| Estado | Resultado |
|---|---|
| Off | Suspender |
| Idle | Apagar la RTX y suspender |
| Assigned | Detener la VM de juego, siguiendo 5.2, y después suspender. Windows recibe antes la orden de guardar |
| Transitorio | Reintentar en 1 s, hasta 30 s; después, forzar el apagado de la VM y avisar |
| Quarantined | No suspender: proponer apagar el equipo |

### 5.4 Caída de la VM de juego

Igual que 5.2 desde `VmStopped`. Si el reinicio falla, cuarentena. El centro de seguridad lo muestra con una explicación y una acción: «Reinicia el portátil para recuperar la RTX» o, si P3/P4 lo validan, «Recuperar».

## 6. Monitores y puertos

| Puerto | Cuelga de | Con Eco | Con la VM de juego |
|---|---|---|---|
| Panel interno (eDP) | 890M (MUX en híbrido) | Escritorio del anfitrión | Looking Glass del Windows de juego |
| USB4 izquierdo | 890M | Monitor del escritorio | Monitor del anfitrión |
| HDMI | RTX | **Sin imagen** | Monitor nativo del Windows de juego, con VRR |
| USB-C derecho | RTX | **Sin imagen** | Ídem |

Si el usuario conecta un monitor a HDMI o al USB-C derecho con la RTX apagada, el anfitrión puede detectarlo por el evento del conector solo si la GPU está encendida. Con Eco no lo detecta [INF]. El centro de seguridad explica en qué puerto conectar el monitor del escritorio.

## 7. Kernel

- La protección de `dgpu_disable` del kernel 7.4 no está en el 7.0 de Ubuntu 26.04. `genesis-hwmgr` la aplica en espacio de usuario. Aun así, se recomienda un kernel HWE ≥ 7.4 para tener las dos barreras (ADR-0002, `HARDWARE_COMPATIBILITY.md`).
- `reset_method` vacío entre dos dominios está prohibido: filtraría el estado y la VRAM entre dominios de distinta confianza (ADR-0007).
- Se fijan kernel, firmware y controlador para cada medición (GPU-8).

## 8. Qué está hecho y qué no

| Pieza | Situación |
|---|---|
| Máquina de arrendamiento con invariantes | Prototipo con pruebas de lógica (`genesis-core`) |
| Coordinador de modos con histéresis y última barrera | Prototipo con pruebas de lógica y prueba de punta a punta en laboratorio (`genesis-hwmgr`) |
| Integración con libvirt (arrancar y parar VM, `virsh nodedev-*`) | Sin escribir |
| Reinicio y verificación de la GPU (`ResetAndVerify`): leer la cabecera PCI, comprobar 7f y «not ready», reintentar | Sin escribir; depende de GPU-2 |
| Cualquier comportamiento en el G14 | Sin medir |
