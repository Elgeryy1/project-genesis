# ADR-0002 — Ubuntu 26.04 LTS clásico mínimo como base de laboratorio

- Estado: Aceptada (laboratorio). La base de producción se decide en el Hito 10.
- Fecha: 2026-12-04

## Contexto
El encargo pide partir de Ubuntu LTS, preferiblemente inmutable. A propone mkosi + dm-verity + UKI + systemd-sysupdate; B, Ubuntu Server con RAUC o Ubuntu Core; C, «Ubuntu soportado» sin congelar distro.

## Problema
Elegir una base que permita experimentar ya con KVM, VFIO, controladores ASUS y compositor, sin cerrar la puerta a una imagen inmutable firmada.

## Alternativas
1. Ubuntu Core 26 (inmutable, snaps estrictos). 2. Ubuntu 26.04 clásico + imagen propia verity/A/B. 3. Fedora/bootc o NixOS (Ghaf). 4. Qubes/Xen.

## Decisión
Ubuntu 26.04 LTS clásico, instalación mínima, en un SSD externo de laboratorio. La imagen inmutable (opción 2, con mkosi y systemd-sysupdate como candidata) se construye después de demostrar el Hito 5. Ubuntu Core se reevalúa cuando QEMU/VFIO/libvirt funcionen confinados.

## Evidencia
[DOC/COM, investigación A] Ubuntu 26.04 integra cifrado con TPM en escritorio y Core; Core Desktop apunta a 28.04. [MED] El G14 ya ejecutó Ubuntu en el pasado según el encargo. Sin medición de kernels concretos en esta unidad.

## Consecuencias
Experimentación rápida; la mutabilidad del laboratorio es temporal y conocida. Las configuraciones se versionan en `configs/` desde el primer día para que la imagen futura sea una consecuencia, no una migración.

## Riesgos
Deriva de configuración manual. Regresiones de kernel (suspensión, MUX). Mitigación: manifiesto de paquetes y kernel fijado por prueba.

## Condiciones para reconsiderarla
Un controlador imprescindible (asus-armoury, amdgpu de Strix Point, NVIDIA) solo disponible en otra distribución; o Core Desktop disponible antes del Hito 10.
