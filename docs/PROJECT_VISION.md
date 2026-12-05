# PROJECT_VISION — visión del proyecto

Fuente: encargo del propietario (`../research/inputs/00-encargo-original.md`, citado como §n). Este documento no fija estados: el estado de cada requisito está solo en `PROJECT_STATUS.md`. Etiquetas de evidencia: ver `../research/CONSOLIDATION.md`.

## Visión

Un portátil que se enciende y muestra **Windows 11 real**, con su escritorio, su menú Inicio y sus juegos, pero en el que cada tipo de trabajo (personal, juego, trabajo, agentes de IA, ficheros dudosos, secretos) corre en un dominio aislado por virtualización de hardware. Un sistema anfitrión mínimo reparte los recursos y toma las decisiones de seguridad, y el usuario no lo ve (§1, §28).

La síntesis del propio encargo: la seguridad de Qubes OS, la transparencia de Xbox, la compatibilidad de Windows, la flexibilidad de Linux, el rendimiento de un ordenador gaming y la facilidad de uso de un producto de consumo (§28).

## Problema

Hoy un PC ejecuta navegadores, juegos, herramientas de desarrollo y agentes de IA dentro de una misma frontera de confianza. Una aplicación comprometida puede leer documentos, contraseñas, cookies, tokens, claves SSH y repositorios que no necesita (§1).

Las soluciones que ya aíslan por dominios (Qubes OS, Ghaf, SINA y otras; ver `COMPETITIVE_ANALYSIS.md`) fallan para un usuario convencional en complejidad, rendimiento gráfico, compatibilidad, consumo y gestión manual de máquinas virtuales (§1).

## Para quién

1. **Primero, el propietario**, con un único equipo de referencia: ASUS ROG Zephyrus G14 GA403WP (§3). Es un uso diario real: jugar, programar, usar agentes de IA y trabajar con credenciales sensibles.
2. **Después, si se demuestra que funciona**, el encargo plantea estudiar (§20), sin convertirlo todavía en empresa:
   - una plataforma de código abierto;
   - una estación de trabajo compartimentada;
   - un sistema para equipos gaming seguros;
   - una plataforma de ejecución segura de agentes de IA.
   Otros portátiles se añaden con un perfil de hardware nuevo, no reescribiendo el sistema (OPS-5).

## Qué no es

Según §2.1, §2.4, §14, §20 y §27 del encargo:

- **No es una distribución Linux disfrazada de Windows**, ni KDE con aspecto de Windows, ni una interfaz web, ni un escritorio Linux con algunos programas de Windows.
- **No obliga a abrir máquinas virtuales a mano.** El usuario gestiona aplicaciones, no VM.
- **No es un hipervisor ni un kernel propios.** Se reutilizan KVM, QEMU, libvirt y el kernel Linux (§5, §14; ADR-0002).
- **No empieza por una ISO instalable.** La ISO es el Hito 12 y llega después de demostrar la arquitectura (§14, §27; OPS-4).
- **No es un medio para engañar a los anti-trampas ni al DRM.** No se oculta el hipervisor ni se falsea la identidad del equipo (§17; ADR-0007).
- **No debilita el aislamiento para ganar compatibilidad o rendimiento**: sin ACS override, sin interrupciones inseguras y sin desactivar VBS/HVCI por defecto (§11; ADR-0007).
- **No es todavía un producto ni una empresa** (§20).

## Principios

Los principios de diseño están en `ARCHITECTURE.md` §1 y no se repiten aquí. En una frase cada uno:

1. Windows es la cara; el anfitrión es la autoridad.
2. Cualquier invitado puede estar comprometido hasta el kernel.
3. Quien dibuja la pantalla y recibe el teclado lo ve todo.
4. El usuario gestiona aplicaciones, no máquinas.
5. Un portátil sigue siendo un portátil: autonomía, suspensión y G-Helper son condiciones de aprobación.
6. Medir antes de afirmar.
7. Reutilizar lo maduro y escribir solo el pegamento.

Y el principio fundamental del encargo: **la arquitectura se adapta al usuario, no al revés** (§28).

## Criterios de éxito

El proyecto **no** tiene éxito porque Windows arranque dentro de KVM (§23). Tiene que demostrar lo siguiente, cada punto con su requisito y su prueba:

| Criterio (§23) | Requisitos | Cómo se demuestra |
|---|---|---|
| Windows 11 real como experiencia principal | EXP-1, DOM-1 | Arranque directo a Windows; tiempo ≤ nativo + 15 s |
| Ubuntu prácticamente invisible | EXP-2 | Una semana de uso sin herramientas de Linux (STAB-6) |
| Compartimentación verificable | SEC-R1…R7, DOM-3…7 | Puerta G1; SEC-2 y SEC-4 |
| GPU acelerada y rendimiento competitivo | EXP-7, PERF-1…4 | Puerta G2 frente a la línea base nativa (`PERFORMANCE.md`) |
| G-Helper funcional | GH-1…25 | Puerta G5 |
| Control físico de la RTX | GH-8, PWR-R1 | GPU-3: la RTX sale del bus y el consumo baja |
| Gestión energética adecuada | PWR-R2, PWR-R3 | Puerta G4: autonomía relativa a la nativa, medida en vatios |
| Suspensión fiable | STAB-R1, STAB-R4 | Puerta G3: ciclos repetidos, no una sola prueba |
| Periféricos funcionales | EXP-6, STAB-R2 | STAB-2 y STAB-4 |
| Recuperación y actualizaciones | OPS-2, SEC-R9 | Hito 10 |
| Experiencia sencilla | EXP-3, EXP-10 | ≤ 3 confirmaciones al día en uso normal |
| Estabilidad para uso diario | STAB-R1…R5 | STAB-6 y Hito 11 (dogfooding) |

Los umbrales concretos de cada puerta están en `TEST_PLAN.md` §7. Ninguno se cumple por haber escrito la documentación (§23).
