# Decisiones tomadas sin el propietario

Cada entrada: qué se decidió, alternativas y por qué. Si contradice `docs/ARCHITECTURE.md`, manda la arquitectura y se anota aquí.

## D-A1 — Windows en una ventana del escritorio, no arranque directo (2026-12-05)

- **Decidido:** en el Ubuntu del disco interno, Windows se abre en una ventana (`escritorio.sh`), no en tty1 a pantalla completa (`arranque-directo.sh`).
- **Alternativas:** arranque directo a Windows con cage (lo que hace el SSD externo).
- **Motivo:** el arranque directo quita el escritorio de Ubuntu, que es desde donde se desarrolla y se recupera el equipo. Es reversible: `arranque-directo.sh` sigue en el repo.

## D-A2 — Segunda escritura de los límites a 3 s, constante en el código (2026-12-05)

- **Decidido:** `LIMITS_SETTLE_MS = 3000` en `services/genesis-hwmgr/src/service.rs`.
- **Alternativas:** campo en el perfil de hardware (`configs/hardware/*.json`); esperar dentro de la petición; vigilar `platform_profile`.
- **Motivo:** medido en un solo modelo (2 s bastan, 1 s no). Un campo del perfil obliga a cambiar el esquema y la validación; se hará cuando haya un segundo modelo. Esperar dentro de la petición bloquearía el servidor.

## D-A3 — Identidad de los commits (2026-12-05)

- **Decidido:** `user.name` y `user.email` del repositorio local con el correo oculto de GitHub del propietario, el mismo de los commits anteriores.
- **Motivo:** el repositorio es público; el encargo lo exige.
