# ADR-0008 — El anfitrión es el dueño por defecto del panel y de la entrada

- Estado: Propuesta (pendiente de las puertas G2 y PWR-3); el perfil «Consola» lo matiza ADR-0012
- Fecha: 2026-12-04

## Contexto
Quien dibuja la pantalla y recibe el teclado ve y puede falsificar todo. El encargo exige indicadores que Windows no pueda falsificar y una secuencia de atención controlada por el anfitrión.

## Alternativas
Windows dueño del panel (A, D, F); anfitrión dueño (B, C, E); dos perfiles (G).

## Decisión
Anfitrión dueño por defecto con la 890M y un compositor Wayland en modo quiosco; perfil «Consola» con salida directa disponible y explícito.

## Evidencia
Argumento de diseño (A §1, B). Sin medición del coste de captura ni de la autonomía con Windows dibujado por software.

## Riesgos
Coste de latencia y de GPU de la copia de imagen; pérdida de VRR/HDR en el panel; consumo con Windows sin GPU física.

## Condiciones para reconsiderarla
Si G2 da < 80 % del nativo en GPU o latencia > 1 fotograma, o si PWR-3 muestra que Windows por software consume claramente más que Eco nativo: se pasa a la escalera de retirada de `ARCHITECTURE.md` §5.
