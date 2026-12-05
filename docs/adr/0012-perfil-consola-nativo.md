# ADR-0012 — Perfil «Consola» como Windows nativo en arranque dual

- Estado: Propuesta. **Pendiente de decisión del propietario**
- Fecha: 2026-12-04
- Matiza: ADR-0008 (el perfil «Consola» deja de ser una VM con el MUX en dGPU; en todos los perfiles virtualizados el panel sigue siendo del anfitrión)

## Contexto
ADR-0008 dejaba un perfil «Consola» con salida directa. La investigación de GPU descarta la variante A (Windows en una VM con el panel por el MUX) por dos motivos:
- No hay ningún precedente de panel eDP manejado desde una VM.
- Con el MUX en dGPU la RTX no se puede apagar.
Además, Vanguard, FACEIT y EA Javelin bloquean las VM por política oficial.

## Problema
Algunos juegos del propietario pueden exigir Windows nativo. Hay que decidir si el producto lo ofrece y cómo, sin debilitar el resto.

## Alternativas
1. No ofrecer Consola: esos juegos no se juegan en el G14.
2. Consola nativa en arranque dual, con disco o partición propios, BitLocker propio y sin acceso a los volúmenes de Linux.
3. Consola en un SSD externo con Windows To Go o similar: no está soportado por Microsoft en Windows 11.

## Decisión
Se propone la opción 2 como el único camino legítimo. **No se aplica nada**: requiere particionar el disco interno o añadir uno, una licencia y una política de cifrado, y el encargo prohíbe alterar particiones sin autorización.

## Evidencia
- [DOC] Políticas de Riot (VAN 9100), FACEIT y EA.
- [DOC] Hay un ABI `gpu_mux_mode` que exige reiniciar.
- [MED] El disco interno es de 2 TB y no tiene macOS.

## Consecuencias
- En el arranque Consola no hay camino de confianza del anfitrión, así que Work y Vault no están disponibles.
- G-Helper funciona en modo nativo: el backend nativo del fork.
- Es un dominio de confianza aparte. No monta los volúmenes del Management OS.

## Riesgos
- El arranque dual puede verse afectado por las actualizaciones de Windows, que tocan el gestor de arranque.
- Secure Boot con dos sistemas.
- El usuario puede confundir los entornos. El anfitrión no puede vigilar este arranque.

## Condiciones para reconsiderarla
Que los anti-trampas admitan VM, o que el propietario renuncie a esos títulos.
