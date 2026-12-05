# ADR-0004 — Un único Windows en la fase 1; separación Personal/Gaming condicionada

- Estado: Aceptada; matizada por ADR-0011 (mecanismo en frío con dos perfiles de hardware)
- Fecha: 2026-12-04

## Contexto
El encargo pide separar Personal y Gaming y acepta una sola VM al principio. A los une por el fallo de reinicio de Blackwell; B los separa; C empieza con una.

## Problema
Separar exige mover la RTX entre VMs y otra licencia de Windows. Unir expone las sesiones personales a juegos y mods.

## Alternativas
1. Unir para siempre. 2. Separar desde el principio. 3. Unir en la fase 1 y separar cuando el arrendamiento de GPU esté probado.

## Decisión
Opción 3. La capacidad que habilita la separación —soltar la RTX, verificar su reinicio y reutilizarla sin reiniciar el anfitrión (experimento GPU-2)— es la misma que exige la autonomía (Eco sin reiniciar). Se construye una vez y sirve para ambas.

## Evidencia
[MED] Licencia Pro de canal minorista: una instancia. [COM] Fallo de reinicio en Blackwell de sobremesa; sin datos de la 5070 Laptop.

## Consecuencias
Mientras dure la fase 1, Personal y Gaming comparten frontera de confianza; los ejecutables experimentales van a Disposable, no a Personal.

## Riesgos
Que GPU-2 falle y la separación quede bloqueada: se documenta como «Bloqueado» en `PROJECT_STATUS.md` y se ofrece la alternativa de dos perfiles de arranque.

## Condiciones para reconsiderarla
GPU-2 pasa (≥ 50 ciclos de arrendamiento sin reinicio del anfitrión) y existe una segunda licencia de Windows.
