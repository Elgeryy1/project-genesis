# ADR-0010 — Licencias del proyecto

- Estado: **Aceptada el 2026-12-05: GPL-3.0-only** (antes: pendiente de decisión del propietario)
- Fecha: 2026-12-04; decisión: 2026-12-05

## Contexto
El fork de G-Helper hereda la licencia de G-Helper (por confirmar en `research/findings/ghelper-asus-linux.md`; se espera GPL-3.0). El resto del código es propio. Windows, controladores NVIDIA y firmware no son redistribuibles.

## Alternativas para el código propio
1. Apache-2.0 (permisiva, con concesión de patentes). 2. MIT. 3. GPL-3.0 para todo. 4. Sin licencia por ahora (todos los derechos reservados).

## Propuesta
Apache-2.0 para servicios y herramientas propias; la licencia de G-Helper para el fork, en su propio repositorio; nunca mezclar código GPL dentro de los servicios Apache.

## Hasta que se decida
El repositorio no lleva archivo `LICENSE`: legalmente, todos los derechos reservados. No se publica nada.

## Decisión (2026-12-05): GPL-3.0
El propietario elige la alternativa 3 en lugar de la propuesta: el código propio del repositorio se publica bajo **GPL-3.0-only**. El fork de G-Helper sigue en su propio repositorio con la GPL-3.0 de G-Helper y no se incluye en este.

Consecuencias:
- Hay que añadir el fichero `LICENSE` con el texto de la GPL-3.0 y declarar `GPL-3.0-only` en los proyectos (Cargo y .NET).
- Deja de aplicarse la regla de no mezclar código GPL en los servicios: ya no hay servicios Apache-2.0.
- El código de terceros que se incorpore tiene que ser compatible con la GPL-3.0 y llevar anotado su origen.
- Windows, los controladores de NVIDIA y el firmware siguen sin redistribuirse.
