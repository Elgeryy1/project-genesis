# ADR-0001 — Registro de decisiones y fuente única de estado

- Estado: Aceptada
- Fecha: 2026-12-04

## Contexto
Hay tres investigaciones previas con conclusiones distintas y treinta documentos obligatorios. Si cada documento lleva su propio estado, se contradicen en semanas.

## Problema
Cómo conservar la historia de las decisiones y que el estado actual tenga una sola fuente.

## Alternativas
1. Estado repartido por documentos. 2. Wiki externa. 3. ADR inmutables en el repositorio + un único `PROJECT_STATUS.md`.

## Decisión
Opción 3. Los ADR registran decisiones con contexto, alternativas, evidencia, consecuencias, riesgos y condiciones de revisión; no se editan salvo para cambiar su estado. Los documentos de `docs/` describen la arquitectura vigente y **remiten** a `PROJECT_STATUS.md` para el estado de cada requisito, sin copiarlo.

## Evidencia
Las contradicciones encontradas entre A, B y C (`research/CONSOLIDATION.md` §4) proceden de estados implícitos no actualizados.

## Consecuencias
Cambiar el estado de un requisito exige tocar un solo archivo y, si cambia una decisión, añadir un ADR nuevo que sustituya al anterior.

## Riesgos
Disciplina. Se mitiga con una comprobación de CI que rechaza tablas de estado fuera de `PROJECT_STATUS.md` (pendiente).

## Condiciones para reconsiderarla
Si el proyecto pasa a tener varios colaboradores y un gestor de incidencias, el estado puede migrar allí manteniendo los ADR.
