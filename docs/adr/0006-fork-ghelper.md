# ADR-0006 — Fork de G-Helper con dos backends y API semántica

- Estado: Propuesta (pendiente de prototipo y de revisión del código de G-Helper)
- Fecha: 2026-12-04

## Contexto
G-Helper es requisito crítico [encargo]. El propietario usa Eco con cambio automático, curvas de tres ventiladores, límites de potencia por modo, desfases de reloj de la RTX, barra Slash y OSD [MED, configuración local]. En una VM, Windows no ve el hardware ASUS.

## Problema
Conservar la interfaz y las funciones sin dar a un Windows potencialmente comprometido acceso a ACPI, WMI, EC o sysfs del anfitrión.

## Alternativas
1. Pasar el dispositivo ACPI/WMI al invitado (imposible de forma segura). 2. Reenviar llamadas WMI en bruto (DEVS/DSTS con cualquier identificador). 3. Reescribir una interfaz nueva. 4. Fork mínimo que separe el acceso al hardware tras una interfaz, con un backend original y otro que traduce a operaciones semánticas de una API acotada.

## Decisión
Opción 4. La API (`HARDWARE_API.md`) expone operaciones con significado (fijar perfil, fijar curva de ventilador validada, fijar límite de carga, pedir transición de GPU), nunca «escribe el valor X en el identificador Y». Las funciones que dependen del controlador NVIDIA o de Windows (desfases de reloj por NVAPI, planes de energía de Windows, OSD) siguen ejecutándose localmente en el invitado, que es quien posee la RTX cuando la tiene.

## Evidencia
Pendiente: `research/findings/ghelper-asus-linux.md` (licencia, concentración del acceso al hardware, identificadores).

## Consecuencias
El fork debe seguir al original con un parche pequeño y estable. Las funciones sin equivalente seguro en el anfitrión se deshabilitan en modo virtualizado con un mensaje claro.

## Riesgos
Que el acceso al hardware esté disperso en G-Helper y el parche sea grande; que el autor original no acepte la abstracción y el fork diverja.

## Condiciones para reconsiderarla
Si el acceso está demasiado disperso, se evalúa una interfaz propia que reutilice componentes visuales de G-Helper respetando su licencia.
