//! Núcleo del Hardware Management Service.
//!
//! Orden de cada petición (docs/HARDWARE_API.md §4):
//! 1. sobre y versión → 2. identificador → 3. operación y parámetros tipados →
//! 4. autorización por dominio → 5. idempotencia → 6. limitación de frecuencia →
//! 7. validación contra el perfil → 8. ejecución en el backend → 9. auditoría.
//!
//! La identidad (`Principal`) la entrega el transporte; nunca sale del mensaje.

use crate::audit::{AuditRecord, AuditSink};
use crate::backend::{BackendError, HardwareBackend};
use crate::gpu::{GpuCoordinator, TransitionState};
use crate::limits::{digest, IdempotencyCache, Lookup, RateLimiter};
use crate::profile::HardwareProfile;
use crate::protocol::*;
use crate::{policy, validate};
use genesis_common::{valid_op_id, GpuMode, Principal, ProfileId};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;

pub const SETTINGS_VERSION: u32 = 1;

/// El vigilante térmico se rearma solo cuando todas las temperaturas leídas
/// llevan `hold_s` por debajo del umbral menos este margen.
pub const WATCHDOG_RELEASE_MARGIN_C: f32 = 10.0;

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ProfileSettings {
    #[serde(default)]
    pub curves: BTreeMap<FanId, Vec<CurvePoint>>,
    #[serde(default)]
    pub limits: BTreeMap<LimitKind, u16>,
}

/// Ajustes persistentes. Se vuelven a validar al cargarlos: un fichero
/// manipulado no puede saltarse los límites del perfil.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Settings {
    pub version: u32,
    pub active: ProfileId,
    #[serde(default)]
    pub profiles: BTreeMap<ProfileId, ProfileSettings>,
    #[serde(default)]
    pub charge_limit: Option<u8>,
    #[serde(default)]
    pub keyboard_backlight: Option<u8>,
    #[serde(default)]
    pub refresh_hz: Option<u16>,
    #[serde(default)]
    pub overdrive: Option<bool>,
    pub gpu_mode: GpuMode,
    #[serde(default)]
    pub auto_policy: Option<AutoPolicy>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            version: SETTINGS_VERSION,
            active: ProfileId::Balanced,
            profiles: BTreeMap::new(),
            charge_limit: None,
            keyboard_backlight: None,
            refresh_hz: None,
            overdrive: None,
            gpu_mode: GpuMode::Eco,
            auto_policy: None,
        }
    }
}

impl Settings {
    pub fn check(&self, p: &HardwareProfile) -> Result<(), ApiError> {
        if self.version != SETTINGS_VERSION {
            return Err(ApiError::new(
                ErrorCode::UnsupportedVersion,
                "versión de ajustes desconocida",
            ));
        }
        for ps in self.profiles.values() {
            for (fan, pts) in &ps.curves {
                validate::fan_curve(p, *fan, pts)?;
            }
            for (k, v) in &ps.limits {
                validate::power_limit(p, *k, *v)?;
            }
            let g = |k| ps.limits.get(&k).copied();
            validate::power_limit_order(
                g(LimitKind::SplW),
                g(LimitKind::SpptW),
                g(LimitKind::FpptW),
            )?;
        }
        if let Some(c) = self.charge_limit {
            validate::charge_limit(p, c)?;
        }
        if let Some(k) = self.keyboard_backlight {
            validate::keyboard_backlight(p, k)?;
        }
        if let Some(hz) = self.refresh_hz {
            validate::display_mode(
                p,
                &SetDisplayMode {
                    refresh_hz: hz,
                    overdrive: self.overdrive,
                },
            )?;
        }
        if let Some(a) = &self.auto_policy {
            validate::auto_policy(p, a)?;
        }
        Ok(())
    }
}

#[derive(Debug, Default)]
struct Watchdog {
    hot_since_ms: Option<u64>,
    cool_since_ms: Option<u64>,
    /// Solo lo desactiva el propio vigilante al enfriarse; ninguna operación de
    /// la API lo puede desarmar.
    tripped: bool,
}

pub struct HardwareManager<B: HardwareBackend> {
    profile: HardwareProfile,
    backend: B,
    gpu: GpuCoordinator,
    audit: Box<dyn AuditSink>,
    rate: RateLimiter,
    idem: IdempotencyCache,
    settings: Settings,
    last_ac: Option<bool>,
    watchdog: Watchdog,
    /// Modo de GPU que pidió la política automática y aún no se pudo aplicar
    /// (p. ej., la RTX estaba arrendada). Se reintenta en cada tick.
    pending_auto_gpu: Option<GpuMode>,
    /// Segunda escritura de los límites tras un cambio de modo (ver
    /// `LIMITS_SETTLE_MS`).
    limits_reapply: LimitsReapply,
    dirty: bool,
}

/// Tras escribir el modo de firmware, el G14 GA403WP aplica los límites de
/// fábrica de ese modo con retraso y pisa los que se escriben justo después:
/// medido el 2026-12-05 (Ubuntu, kernel 7.0.0-44, RAPL, todos los núcleos),
/// con 0,5 y 1 s de espera el paquete sigue en ~80 W; con 2, 3, 4 y 6 s los
/// límites se cumplen. G-Helper en Windows usa la misma llamada (DEVS
/// 0x001200A0/A3/C1 → ALIB 0x0C). Por eso los límites se escriben al aplicar el
/// perfil y otra vez pasado este margen.
const LIMITS_SETTLE_MS: u64 = 3000;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
enum LimitsReapply {
    #[default]
    Idle,
    /// Pedida al aplicar un perfil; el siguiente `tick` fija el momento.
    Requested,
    /// Toca reescribir los límites a partir de este instante.
    Due(u64),
}

fn backend_err(e: BackendError) -> ApiError {
    match e {
        BackendError::Unsupported(m) => ApiError::new(ErrorCode::UnsupportedOnModel, m),
        BackendError::NotAvailable(m) => ApiError::new(ErrorCode::NotAvailable, m),
        BackendError::Refused(m) => ApiError::new(ErrorCode::NotAvailable, m),
        BackendError::Io(m) => ApiError::new(ErrorCode::BackendFailure, m),
    }
}

/// Resultado de una operación ejecutada.
enum Outcome {
    Ok(Value),
    Pending(Value),
}

fn is_apu(k: LimitKind) -> bool {
    matches!(k, LimitKind::SplW | LimitKind::SpptW | LimitKind::FpptW)
}

impl<B: HardwareBackend> HardwareManager<B> {
    pub fn new(
        profile: HardwareProfile,
        backend: B,
        audit: Box<dyn AuditSink>,
        settings: Option<Settings>,
    ) -> Result<Self, ApiError> {
        let settings = settings.unwrap_or_default();
        settings.check(&profile)?;
        let gpu = GpuCoordinator::new(settings.gpu_mode);
        Ok(Self {
            profile,
            backend,
            gpu,
            audit,
            rate: RateLimiter::default(),
            idem: IdempotencyCache::new(1024, 10 * 60 * 1000),
            settings,
            last_ac: None,
            watchdog: Watchdog::default(),
            pending_auto_gpu: None,
            limits_reapply: LimitsReapply::Idle,
            dirty: false,
        })
    }

    pub fn profile(&self) -> &HardwareProfile {
        &self.profile
    }
    pub fn settings(&self) -> &Settings {
        &self.settings
    }
    pub fn backend(&self) -> &B {
        &self.backend
    }
    pub fn backend_mut(&mut self) -> &mut B {
        &mut self.backend
    }
    /// Solo para el orquestador del anfitrión (no es una operación de la API).
    pub fn gpu_mut(&mut self) -> &mut GpuCoordinator {
        &mut self.gpu
    }
    /// Devuelve `true` una vez por cada cambio de ajustes pendiente de guardar.
    pub fn take_dirty(&mut self) -> bool {
        std::mem::take(&mut self.dirty)
    }

    /// Si no se puede leer la batería se supone que no hay cargador: así se
    /// aplican los límites recortados, que es lo prudente.
    fn read_ac(&self) -> bool {
        self.backend.battery().map(|b| b.ac_online).unwrap_or(false)
    }

    /// Arranque con un backend de solo lectura: no intenta aplicar los ajustes
    /// guardados (se rechazarían) y lo deja en la auditoría como `skipped`, no
    /// como un error en cada arranque.
    pub fn startup_read_only(&mut self, now_ms: u64) {
        self.last_ac = Some(self.read_ac());
        let mut rec = AuditRecord::new(now_ms, &Principal::host(), "startup", "skipped");
        rec.detail = Some("solo lectura: no se aplican los ajustes guardados".into());
        self.audit.record(rec);
    }

    /// Aplica los ajustes guardados al arrancar el servicio.
    pub fn startup(&mut self, now_ms: u64) -> Result<(), ApiError> {
        let ac = self.read_ac();
        self.last_ac = Some(ac);
        let r = self.apply_profile(self.settings.active, ac);
        if let Some(c) = self.settings.charge_limit {
            self.backend.set_charge_limit(c).map_err(backend_err)?;
        }
        if let Some(k) = self.settings.keyboard_backlight {
            self.backend
                .set_keyboard_backlight(k)
                .map_err(backend_err)?;
        }
        let mut rec = AuditRecord::new(
            now_ms,
            &Principal::host(),
            "startup",
            if r.is_ok() { "ok" } else { "error" },
        );
        rec.detail = r.as_ref().err().map(|e| e.message.clone());
        self.audit.record(rec);
        r
    }

    // ---------------------------------------------------------------- aplicación

    fn effective_limits(&self, id: ProfileId, ac: bool) -> BTreeMap<LimitKind, u16> {
        let mut m = self
            .settings
            .profiles
            .get(&id)
            .map(|p| p.limits.clone())
            .unwrap_or_default();
        if !ac {
            for (k, v) in m.iter_mut() {
                if let Some(r) = self.profile.power_limits_battery.get(k) {
                    *v = (*v).min(r.max);
                }
            }
        }
        m
    }

    /// Modo de firmware → curvas → límites. En ASUS, cambiar el modo devuelve
    /// los límites a los de fábrica, así que los límites van siempre al final.
    fn apply_profile(&mut self, id: ProfileId, ac: bool) -> Result<(), ApiError> {
        let mode = self.profile.firmware_mode(id);
        self.backend.set_firmware_mode(mode).map_err(backend_err)?;
        let ps = self.settings.profiles.get(&id).cloned().unwrap_or_default();
        let custom = !ps.curves.is_empty() && !self.watchdog.tripped;
        if custom {
            for (fan, pts) in &ps.curves {
                self.backend.set_fan_curve(*fan, pts).map_err(backend_err)?;
            }
        } else {
            match self.backend.reset_fan_curves() {
                Ok(()) | Err(BackendError::Unsupported(_)) => {}
                Err(e) => return Err(backend_err(e)),
            }
        }
        if self.watchdog.tripped {
            self.limits_reapply = LimitsReapply::Idle;
            return Ok(());
        }
        if self.write_limits(id, ac, custom)? {
            self.limits_reapply = LimitsReapply::Requested;
        }
        Ok(())
    }

    /// Escribe los límites del perfil; devuelve si escribió alguno.
    fn write_limits(&mut self, id: ProfileId, ac: bool, custom: bool) -> Result<bool, ApiError> {
        let mut any = false;
        for (k, v) in self.effective_limits(id, ac) {
            // Sin curva personalizada el firmware ignora los límites del APU (requires_fan_curve).
            if is_apu(k) && self.profile.ppt_requires_fan_curve && !custom {
                continue;
            }
            self.backend.set_power_limit(k, v).map_err(backend_err)?;
            any = true;
        }
        Ok(any)
    }

    /// Segunda escritura de los límites, `LIMITS_SETTLE_MS` después del cambio de modo.
    fn reapply_limits_when_due(&mut self, ac: bool, now_ms: u64) {
        match self.limits_reapply {
            LimitsReapply::Idle => {}
            LimitsReapply::Requested => {
                self.limits_reapply = LimitsReapply::Due(now_ms + LIMITS_SETTLE_MS);
            }
            LimitsReapply::Due(t) if now_ms >= t => {
                self.limits_reapply = LimitsReapply::Idle;
                if self.watchdog.tripped {
                    return;
                }
                let id = self.settings.active;
                let custom = self
                    .settings
                    .profiles
                    .get(&id)
                    .map(|ps| !ps.curves.is_empty())
                    .unwrap_or(false);
                let r = self.write_limits(id, ac, custom);
                let mut rec = AuditRecord::new(
                    now_ms,
                    &Principal::host(),
                    "LimitsReapplied",
                    if r.is_ok() { "ok" } else { "error" },
                );
                rec.detail = r.err().map(|e| e.message);
                self.audit.record(rec);
            }
            LimitsReapply::Due(_) => {}
        }
    }

    /// Cambia los ajustes con `f` y, si afectan al perfil activo, los aplica.
    /// Si el backend falla se restauran los ajustes anteriores (mejor esfuerzo).
    fn change_profile_settings(
        &mut self,
        id: ProfileId,
        f: impl FnOnce(&mut ProfileSettings),
    ) -> Result<(), ApiError> {
        let before = self.settings.clone();
        f(self.settings.profiles.entry(id).or_default());
        if id == self.settings.active {
            let ac = self.last_ac.unwrap_or(true);
            if let Err(e) = self.apply_profile(id, ac) {
                self.settings = before;
                let _ = self.apply_profile(id, ac);
                return Err(e);
            }
        }
        self.dirty = true;
        Ok(())
    }

    // ---------------------------------------------------------------- peticiones

    pub fn handle_bytes(&mut self, who: &Principal, raw: &[u8], now_ms: u64) -> Vec<u8> {
        let resp = self.handle(who, raw, now_ms);
        serde_json::to_vec(&resp).unwrap_or_else(|_| br#"{"v":"genesis.hw/v1","status":"error","error":{"code":"internal","message":"serialization"}}"#.to_vec())
    }

    pub fn handle(&mut self, who: &Principal, raw: &[u8], now_ms: u64) -> ResponseEnvelope {
        let env: RequestEnvelope = match serde_json::from_slice(raw) {
            Ok(e) => e,
            Err(e) => {
                let err = ApiError::new(ErrorCode::Malformed, format!("sobre no válido: {e}"));
                self.audit_denial(who, None, "?", &err, now_ms);
                return ResponseEnvelope::error(None, err);
            }
        };
        if env.v != API_VERSION {
            let err = ApiError::new(
                ErrorCode::UnsupportedVersion,
                format!("solo se admite {API_VERSION}"),
            )
            .field("v");
            return ResponseEnvelope::error(valid_op_id(&env.id).then(|| env.id.clone()), err);
        }
        if !valid_op_id(&env.id) {
            return ResponseEnvelope::error(
                None,
                ApiError::new(ErrorCode::InvalidId, "id: 1–64 caracteres [A-Za-z0-9_-]")
                    .field("id"),
            );
        }
        let id = env.id.clone();
        let params_digest = digest(&env.op, &env.params);
        let op = match Operation::parse(&env.op, env.params) {
            Ok(op) => op,
            Err(ParseError::UnknownOp) => {
                let err = ApiError::new(ErrorCode::UnknownOp, "operación desconocida").field("op");
                self.audit_denial(who, Some(&id), "?", &err, now_ms);
                return ResponseEnvelope::error(Some(id), err);
            }
            Err(ParseError::InvalidParams(m)) => {
                return ResponseEnvelope::error(
                    Some(id),
                    ApiError::new(ErrorCode::InvalidParams, m).field("params"),
                );
            }
        };
        if !policy::allowed(who.domain, &op) {
            let err = ApiError::new(
                ErrorCode::Unauthorized,
                format!("el dominio {} no puede invocar {}", who.domain, op.name()),
            );
            self.audit_denial(who, Some(&id), op.name(), &err, now_ms);
            return ResponseEnvelope::error(Some(id), err);
        }
        let class = op.class();
        let key = (who.domain, who.instance.clone(), who.boot_id, id.clone());
        if class != OpClass::Read {
            match self.idem.lookup(&key, params_digest, now_ms) {
                Lookup::Replay(r) => return r,
                Lookup::Conflict => {
                    return ResponseEnvelope::error(
                        Some(id),
                        ApiError::new(
                            ErrorCode::IdempotencyConflict,
                            "id reutilizado con otros parámetros",
                        )
                        .field("id"),
                    )
                }
                Lookup::Miss => {}
            }
        }
        if let Err(wait) = self.rate.check(who.domain, &who.instance, class, now_ms) {
            let err =
                ApiError::new(ErrorCode::RateLimited, "demasiadas peticiones").retry_after(wait);
            self.audit_denial(who, Some(&id), op.name(), &err, now_ms);
            return ResponseEnvelope::error(Some(id), err);
        }
        let name = op.name();
        let result = self.execute(who, op, now_ms);
        let resp = match result {
            Ok(Outcome::Ok(v)) => ResponseEnvelope::ok(id.clone(), v),
            Ok(Outcome::Pending(v)) => ResponseEnvelope::pending(id.clone(), v),
            Err(e) => ResponseEnvelope::error(Some(id.clone()), e),
        };
        if class != OpClass::Read {
            let outcome = match (&resp.status, &resp.error) {
                (Status::Ok, _) => "ok".to_owned(),
                (Status::Pending, _) => "pending".to_owned(),
                (_, Some(e)) => serde_json::to_value(e.code)
                    .ok()
                    .and_then(|v| v.as_str().map(str::to_owned))
                    .unwrap_or_default(),
                _ => "error".to_owned(),
            };
            let mut rec = AuditRecord::new(now_ms, who, name, &outcome);
            rec.request_id = Some(id.clone());
            rec.params_digest = Some(format!("{params_digest:016x}"));
            rec.detail = resp.error.as_ref().map(|e| e.message.clone());
            self.audit.record(rec);
            // Los errores transitorios no se fijan: reintentar con el mismo id debe poder funcionar.
            let transient = matches!(
                resp.error.as_ref().map(|e| e.code),
                Some(
                    ErrorCode::Busy
                        | ErrorCode::BackendFailure
                        | ErrorCode::NotAvailable
                        | ErrorCode::Internal
                )
            );
            if !transient {
                self.idem.store(key, params_digest, resp.clone(), now_ms);
            }
        }
        resp
    }

    fn audit_denial(
        &mut self,
        who: &Principal,
        id: Option<&str>,
        op: &str,
        e: &ApiError,
        now_ms: u64,
    ) {
        let code = serde_json::to_value(e.code)
            .ok()
            .and_then(|v| v.as_str().map(str::to_owned))
            .unwrap_or_default();
        let mut rec = AuditRecord::new(now_ms, who, op, &code);
        rec.request_id = id.map(str::to_owned);
        rec.detail = Some(e.message.clone());
        self.audit.record(rec);
    }

    fn capabilities(&self, who: &Principal) -> Value {
        let p = &self.profile;
        let ranges = |m: &BTreeMap<LimitKind, crate::profile::Range>| -> Value {
            m.iter()
                .map(|(k, r)| {
                    (
                        serde_json::to_value(k)
                            .unwrap()
                            .as_str()
                            .unwrap()
                            .to_owned(),
                        json!({"min": r.min, "max": r.max}),
                    )
                })
                .collect::<serde_json::Map<_, _>>()
                .into()
        };
        json!({
            "api": API_VERSION,
            "model": p.model,
            "display_name": p.display_name,
            "operations": policy::allowed_names(who.domain),
            "profiles": ProfileId::ALL,
            "fans": p.fans,
            "fan_curve": {"points": p.fan_curve.points, "temp_min_c": p.fan_curve.temp_min_c, "temp_max_c": p.fan_curve.temp_max_c},
            "power_limits": ranges(&p.power_limits),
            "power_limits_battery": ranges(&p.power_limits_battery),
            "ppt_requires_fan_curve": p.ppt_requires_fan_curve,
            "charge_limit": {"min": p.charge_limit.min, "max": p.charge_limit.max, "allowed": p.charge_limit_allowed},
            "keyboard_backlight_levels": p.keyboard_backlight_levels,
            "refresh_rates_hz": p.refresh_rates_hz,
            "supports_overdrive": p.supports_overdrive,
            "gpu": {"has_dgpu": p.gpu.has_dgpu, "has_mux": p.gpu.has_mux, "ultimate_requires_reboot": p.gpu.ultimate_requires_reboot},
        })
    }

    fn execute(
        &mut self,
        who: &Principal,
        op: Operation,
        now_ms: u64,
    ) -> Result<Outcome, ApiError> {
        use Operation::*;
        let p = self.profile.clone();
        match op {
            GetCapabilities => Ok(Outcome::Ok(self.capabilities(who))),
            GetPowerProfile => Ok(Outcome::Ok(json!({
                "profile": self.settings.active,
                "firmware_mode": self.backend.firmware_mode().map_err(backend_err)?,
                "thermal_watchdog_tripped": self.watchdog.tripped,
            }))),
            SetPowerProfile(ProfileParam { profile }) => {
                let before = self.settings.active;
                self.settings.active = profile;
                let ac = self.last_ac.unwrap_or(true);
                if let Err(e) = self.apply_profile(profile, ac) {
                    self.settings.active = before;
                    let _ = self.apply_profile(before, ac);
                    return Err(e);
                }
                self.dirty = true;
                Ok(Outcome::Ok(json!({"profile": profile})))
            }
            GetGpuState => Ok(Outcome::Ok(
                serde_json::to_value(self.gpu.view(&self.backend)?).unwrap(),
            )),
            RequestGpuTransition(crate::protocol::RequestGpuTransition { target }) => {
                validate::gpu_target(&p, target)?;
                let t = self.gpu.request(&mut self.backend, who, target, now_ms)?;
                // Una petición explícita sustituye a la de la política automática.
                self.pending_auto_gpu = None;
                self.settings.gpu_mode = self.gpu.mode();
                self.dirty = true;
                let v = serde_json::to_value(&t).unwrap();
                Ok(if t.state == TransitionState::Done {
                    Outcome::Ok(v)
                } else {
                    Outcome::Pending(v)
                })
            }
            GetTransition(crate::protocol::GetTransition { transition_id }) => {
                match self.gpu.get(&transition_id) {
                    Some(t) => Ok(Outcome::Ok(serde_json::to_value(t).unwrap())),
                    None => Err(
                        ApiError::new(ErrorCode::InvalidParams, "transición desconocida")
                            .field("transition_id"),
                    ),
                }
            }
            GetBatteryStatus => {
                let b = self.backend.battery().map_err(backend_err)?;
                // Manda lo medido; si el backend no lo sabe, el último valor aplicado.
                let charge_limit = b.charge_limit.or(self.settings.charge_limit);
                let mut v = serde_json::to_value(&b).unwrap();
                v["charge_limit"] = json!(charge_limit);
                Ok(Outcome::Ok(v))
            }
            SetChargeLimit(crate::protocol::SetChargeLimit { percent }) => {
                validate::charge_limit(&p, percent)?;
                self.backend
                    .set_charge_limit(percent)
                    .map_err(backend_err)?;
                self.settings.charge_limit = Some(percent);
                self.dirty = true;
                Ok(Outcome::Ok(json!({"percent": percent})))
            }
            GetFanTelemetry => Ok(Outcome::Ok(
                json!({"fans": self.backend.fans().map_err(backend_err)?}),
            )),
            GetFanCurves(ProfileParam { profile }) => {
                let ps = self
                    .settings
                    .profiles
                    .get(&profile)
                    .cloned()
                    .unwrap_or_default();
                let curves: serde_json::Map<String, Value> = p
                    .fans
                    .iter()
                    .map(|f| {
                        let k = serde_json::to_value(f)
                            .unwrap()
                            .as_str()
                            .unwrap()
                            .to_owned();
                        (
                            k,
                            ps.curves
                                .get(f)
                                .map(|c| json!(c))
                                .unwrap_or(json!("factory")),
                        )
                    })
                    .collect();
                Ok(Outcome::Ok(json!({"profile": profile, "curves": curves})))
            }
            SetFanCurve(crate::protocol::SetFanCurve {
                profile,
                fan,
                points,
            }) => {
                validate::fan_curve(&p, fan, &points)?;
                self.change_profile_settings(profile, |ps| {
                    ps.curves.insert(fan, points);
                })?;
                Ok(Outcome::Ok(json!({"profile": profile, "fan": fan})))
            }
            ResetFanCurves(ProfileParam { profile }) => {
                self.change_profile_settings(profile, |ps| ps.curves.clear())?;
                let ignored = p.ppt_requires_fan_curve
                    && self
                        .settings
                        .profiles
                        .get(&profile)
                        .map(|ps| ps.limits.keys().any(|k| is_apu(*k)))
                        .unwrap_or(false);
                Ok(Outcome::Ok(
                    json!({"profile": profile, "apu_limits_ignored_by_firmware": ignored}),
                ))
            }
            GetTemperatures => Ok(Outcome::Ok(
                serde_json::to_value(self.backend.temperatures().map_err(backend_err)?).unwrap(),
            )),
            GetPowerConsumption => Ok(Outcome::Ok(
                serde_json::to_value(self.backend.power().map_err(backend_err)?).unwrap(),
            )),
            GetPowerLimits(ProfileParam { profile }) => {
                let configured = self
                    .settings
                    .profiles
                    .get(&profile)
                    .map(|ps| ps.limits.clone())
                    .unwrap_or_default();
                let effective = self.effective_limits(profile, self.last_ac.unwrap_or(true));
                Ok(Outcome::Ok(
                    json!({"profile": profile, "configured": configured, "effective": effective}),
                ))
            }
            SetPowerLimits(req) => {
                let entries = req.entries();
                if entries.is_empty() {
                    return Err(
                        ApiError::new(ErrorCode::InvalidParams, "no hay ningún límite")
                            .field("params"),
                    );
                }
                for (k, v) in &entries {
                    validate::power_limit(&p, *k, *v)?;
                }
                let mut merged = self
                    .settings
                    .profiles
                    .get(&req.profile)
                    .map(|ps| ps.limits.clone())
                    .unwrap_or_default();
                merged.extend(entries.iter().copied());
                let g = |k| merged.get(&k).copied();
                validate::power_limit_order(
                    g(LimitKind::SplW),
                    g(LimitKind::SpptW),
                    g(LimitKind::FpptW),
                )?;
                let has_curve = self
                    .settings
                    .profiles
                    .get(&req.profile)
                    .map(|ps| !ps.curves.is_empty())
                    .unwrap_or(false);
                if p.ppt_requires_fan_curve && entries.iter().any(|(k, _)| is_apu(*k)) && !has_curve
                {
                    return Err(ApiError::new(
                        ErrorCode::PreconditionFailed,
                        "en este modelo el firmware ignora los límites del APU sin una curva de ventilador personalizada; defínela antes",
                    )
                    .field("profile"));
                }
                self.change_profile_settings(req.profile, |ps| ps.limits = merged)?;
                let effective = self.effective_limits(req.profile, self.last_ac.unwrap_or(true));
                Ok(Outcome::Ok(
                    json!({"profile": req.profile, "effective": effective}),
                ))
            }
            GetDisplayMode => Ok(Outcome::Ok(json!({
                "refresh_hz": self.settings.refresh_hz,
                "overdrive": self.settings.overdrive,
                "applied_by": "compositor",
            }))),
            SetDisplayMode(m) => {
                validate::display_mode(&p, &m)?;
                // El panel lo gobierna el compositor del anfitrión, que lee este ajuste.
                self.settings.refresh_hz = Some(m.refresh_hz);
                if m.overdrive.is_some() {
                    self.settings.overdrive = m.overdrive;
                }
                self.dirty = true;
                Ok(Outcome::Ok(
                    json!({"refresh_hz": m.refresh_hz, "overdrive": self.settings.overdrive, "applied_by": "compositor"}),
                ))
            }
            SetKeyboardBacklight(crate::protocol::SetKeyboardBacklight { level }) => {
                validate::keyboard_backlight(&p, level)?;
                self.backend
                    .set_keyboard_backlight(level)
                    .map_err(backend_err)?;
                self.settings.keyboard_backlight = Some(level);
                self.dirty = true;
                Ok(Outcome::Ok(json!({"level": level})))
            }
            GetAutoPolicy => Ok(Outcome::Ok(json!({"policy": self.settings.auto_policy}))),
            SetAutoPolicy(a) => {
                validate::auto_policy(&p, &a)?;
                self.settings.auto_policy = Some(a);
                self.dirty = true;
                Ok(Outcome::Ok(json!({"policy": a})))
            }
        }
    }

    // ---------------------------------------------------------------- periódico

    /// Llamar ~1 vez por segundo. Cambio de alimentación, política automática,
    /// avance de la GPU y vigilancia térmica.
    pub fn tick(&mut self, now_ms: u64) {
        let host = Principal::host();
        let ac = self.read_ac();
        if self.last_ac != Some(ac) {
            let first = self.last_ac.is_none();
            self.last_ac = Some(ac);
            if !first {
                if let Some(a) = self.settings.auto_policy {
                    let t = if ac { a.on_ac } else { a.on_battery };
                    self.settings.active = t.profile;
                    self.dirty = true;
                    self.pending_auto_gpu = Some(t.gpu);
                }
                // Con batería se recortan los límites; con cargador se restauran.
                let r = self.apply_profile(self.settings.active, ac);
                let mut rec = AuditRecord::new(
                    now_ms,
                    &host,
                    "PowerSourceChanged",
                    if r.is_ok() { "ok" } else { "error" },
                );
                rec.detail = Some(format!(
                    "ac_online={ac}{}",
                    r.err()
                        .map(|e| format!(": {}", e.message))
                        .unwrap_or_default()
                ));
                self.audit.record(rec);
            }
        }

        self.retry_auto_gpu(now_ms);
        self.reapply_limits_when_due(ac, now_ms);

        for msg in self.gpu.tick(&mut self.backend, ac, now_ms) {
            let mut rec = AuditRecord::new(now_ms, &host, "GpuTick", "info");
            rec.detail = Some(msg);
            self.audit.record(rec);
        }

        let wd = self.profile.thermal_watchdog.clone();
        let t = self
            .backend
            .temperatures()
            .unwrap_or(crate::backend::Temperatures {
                cpu_c: None,
                gpu_c: None,
            });
        let hot = t.cpu_c.map(|c| c >= wd.cpu_c as f32).unwrap_or(false)
            || t.gpu_c.map(|c| c >= wd.gpu_c as f32).unwrap_or(false);
        if !hot {
            self.watchdog.hot_since_ms = None;
            if self.watchdog.tripped {
                self.maybe_release_watchdog(&t, ac, now_ms);
            }
            return;
        }
        self.watchdog.cool_since_ms = None;
        let since = *self.watchdog.hot_since_ms.get_or_insert(now_ms);
        if !self.watchdog.tripped && now_ms.saturating_sub(since) >= wd.hold_s as u64 * 1000 {
            self.watchdog.tripped = true;
            // Curvas de fábrica y límites de fábrica del modo actual: lo que el BIOS considera seguro.
            let r = self.apply_profile(self.settings.active, ac);
            let mut rec = AuditRecord::new(
                now_ms,
                &host,
                "ThermalWatchdog",
                if r.is_ok() { "tripped" } else { "error" },
            );
            rec.detail = Some(format!("cpu={:?} gpu={:?}", t.cpu_c, t.gpu_c));
            self.audit.record(rec);
        }
    }

    /// Reintenta el modo de GPU de la política automática. Solo se insiste
    /// ante `busy` (arrendada o con una transición en curso); cualquier otro
    /// error se audita y se abandona.
    fn retry_auto_gpu(&mut self, now_ms: u64) {
        let Some(target) = self.pending_auto_gpu else {
            return;
        };
        if self.gpu.mode() == target {
            self.pending_auto_gpu = None;
            return;
        }
        let host = Principal::host();
        match self.gpu.request(&mut self.backend, &host, target, now_ms) {
            Ok(_) => {
                self.pending_auto_gpu = None;
                self.settings.gpu_mode = self.gpu.mode();
                self.dirty = true;
                let mut rec = AuditRecord::new(now_ms, &host, "AutoPolicyGpu", "ok");
                rec.detail = Some(format!("{target:?}"));
                self.audit.record(rec);
            }
            Err(e) if e.code == ErrorCode::Busy => {}
            Err(e) => {
                self.pending_auto_gpu = None;
                let mut rec = AuditRecord::new(now_ms, &host, "AutoPolicyGpu", "error");
                rec.detail = Some(e.message);
                self.audit.record(rec);
            }
        }
    }

    /// Rearma el vigilante cuando todo lo que se puede leer lleva `hold_s`
    /// frío. Sin lecturas no se rearma: sigue en modo de fábrica.
    fn maybe_release_watchdog(&mut self, t: &crate::backend::Temperatures, ac: bool, now_ms: u64) {
        let wd = &self.profile.thermal_watchdog;
        let below = |v: Option<f32>, lim: u8| v.map(|c| c < lim as f32 - WATCHDOG_RELEASE_MARGIN_C);
        let readings = [below(t.cpu_c, wd.cpu_c), below(t.gpu_c, wd.gpu_c)];
        let cool =
            readings.iter().any(Option::is_some) && readings.iter().all(|r| r.unwrap_or(true));
        if !cool {
            self.watchdog.cool_since_ms = None;
            return;
        }
        let hold = wd.hold_s as u64 * 1000;
        let since = *self.watchdog.cool_since_ms.get_or_insert(now_ms);
        if now_ms.saturating_sub(since) < hold {
            return;
        }
        self.watchdog.tripped = false;
        self.watchdog.cool_since_ms = None;
        let r = self.apply_profile(self.settings.active, ac);
        let mut rec = AuditRecord::new(
            now_ms,
            &Principal::host(),
            "ThermalWatchdog",
            if r.is_ok() { "released" } else { "error" },
        );
        rec.detail = Some(format!("cpu={:?} gpu={:?}", t.cpu_c, t.gpu_c));
        self.audit.record(rec);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::audit::MemoryAudit;
    use crate::backend::sim::SimBackend;
    use crate::profile::tests::ga403wp;
    use genesis_common::Domain;

    fn mgr() -> (HardwareManager<SimBackend>, MemoryAudit) {
        let audit = MemoryAudit::default();
        let mut m = HardwareManager::new(
            ga403wp(),
            SimBackend::default(),
            Box::new(audit.clone()),
            None,
        )
        .unwrap();
        m.startup(0).unwrap();
        m.backend_mut().writes.clear();
        (m, audit)
    }

    fn req(id: &str, op: &str, params: Value) -> Vec<u8> {
        serde_json::to_vec(&json!({"v": API_VERSION, "id": id, "op": op, "params": params}))
            .unwrap()
    }

    fn personal() -> Principal {
        Principal::new(Domain::Personal, "win", 7)
    }

    fn code(r: &ResponseEnvelope) -> Option<ErrorCode> {
        r.error.as_ref().map(|e| e.code)
    }

    fn turbo_curve() -> Value {
        json!([
            {"temp_c": 30, "duty_pct": 17}, {"temp_c": 49, "duty_pct": 22}, {"temp_c": 59, "duty_pct": 35},
            {"temp_c": 66, "duty_pct": 50}, {"temp_c": 71, "duty_pct": 60}, {"temp_c": 80, "duty_pct": 75},
            {"temp_c": 90, "duty_pct": 85}, {"temp_c": 100, "duty_pct": 90}
        ])
    }

    #[test]
    fn envelope_errors_have_precise_codes() {
        let (mut m, audit) = mgr();
        let w = personal();
        assert_eq!(
            code(&m.handle(&w, b"no json", 0)),
            Some(ErrorCode::Malformed)
        );
        let r = m.handle(
            &w,
            br#"{"v":"genesis.hw/v0","id":"a","op":"GetGpuState"}"#,
            0,
        );
        assert_eq!(code(&r), Some(ErrorCode::UnsupportedVersion));
        let r = m.handle(&w, &req("con espacio", "GetGpuState", Value::Null), 0);
        assert_eq!((code(&r), r.id), (Some(ErrorCode::InvalidId), None));
        assert_eq!(
            code(&m.handle(&w, &req("a", "WriteEc", Value::Null), 0)),
            Some(ErrorCode::UnknownOp)
        );
        assert_eq!(
            code(&m.handle(
                &w,
                &req("a", "SetChargeLimit", json!({"percent": 80, "x": 1})),
                0
            )),
            Some(ErrorCode::InvalidParams)
        );
        assert!(audit
            .0
            .lock()
            .unwrap()
            .iter()
            .any(|r| r.outcome == "malformed"));
    }

    #[test]
    fn untrusted_domains_cannot_touch_hardware() {
        let (mut m, audit) = mgr();
        for d in [Domain::Ai, Domain::Disposable, Domain::Vault, Domain::Work] {
            let who = Principal::new(d, "x", 1);
            let r = m.handle(&who, &req("a", "SetChargeLimit", json!({"percent": 60})), 0);
            assert_eq!(code(&r), Some(ErrorCode::Unauthorized), "{d}");
        }
        let gaming = Principal::new(Domain::Gaming, "g", 1);
        assert_eq!(
            code(&m.handle(
                &gaming,
                &req("b", "RequestGpuTransition", json!({"target": "eco"})),
                0
            )),
            Some(ErrorCode::Unauthorized)
        );
        assert_eq!(
            m.handle(
                &gaming,
                &req("c", "SetPowerProfile", json!({"profile": "turbo"})),
                0
            )
            .status,
            Status::Ok
        );
        assert!(m.backend().writes.iter().all(|w| !w.starts_with("charge")));
        assert_eq!(
            audit
                .0
                .lock()
                .unwrap()
                .iter()
                .filter(|r| r.outcome == "unauthorized")
                .count(),
            5
        );
    }

    #[test]
    fn capabilities_list_only_what_the_caller_may_do() {
        let (mut m, _) = mgr();
        let r = m.handle(
            &Principal::new(Domain::Work, "w", 1),
            &req("a", "GetCapabilities", Value::Null),
            0,
        );
        let ops = r.result.unwrap()["operations"].clone();
        assert_eq!(ops, json!(["GetCapabilities", "GetBatteryStatus"]));
    }

    #[test]
    fn writes_are_idempotent_and_conflicts_detected() {
        let (mut m, _) = mgr();
        let w = personal();
        let a = m.handle(
            &w,
            &req("op-1", "SetChargeLimit", json!({"percent": 80})),
            0,
        );
        let b = m.handle(
            &w,
            &req("op-1", "SetChargeLimit", json!({"percent": 80})),
            10,
        );
        assert_eq!(a, b);
        assert_eq!(
            m.backend().writes,
            vec!["charge=80"],
            "el reintento no repite el efecto"
        );
        let c = m.handle(
            &w,
            &req("op-1", "SetChargeLimit", json!({"percent": 60})),
            20,
        );
        assert_eq!(code(&c), Some(ErrorCode::IdempotencyConflict));
        // Otro arranque de la VM no ve las respuestas del anterior.
        let other_boot = Principal::new(Domain::Personal, "win", 8);
        assert_eq!(
            m.handle(
                &other_boot,
                &req("op-1", "SetChargeLimit", json!({"percent": 60})),
                30
            )
            .status,
            Status::Ok
        );
    }

    #[test]
    fn rate_limiting_applies_per_domain() {
        let (mut m, _) = mgr();
        let w = personal();
        for i in 0..10 {
            assert_eq!(
                m.handle(
                    &w,
                    &req(
                        &format!("k{i}"),
                        "SetKeyboardBacklight",
                        json!({"level": 1})
                    ),
                    0
                )
                .status,
                Status::Ok
            );
        }
        let r = m.handle(
            &w,
            &req("k10", "SetKeyboardBacklight", json!({"level": 1})),
            0,
        );
        assert_eq!(code(&r), Some(ErrorCode::RateLimited));
        assert!(r.error.unwrap().retry_after_ms.unwrap() > 0);
    }

    #[test]
    fn charge_limit_only_accepts_firmware_values() {
        let (mut m, _) = mgr();
        let r = m.handle(
            &personal(),
            &req("a", "SetChargeLimit", json!({"percent": 70})),
            0,
        );
        assert_eq!(code(&r), Some(ErrorCode::OutOfRange));
        assert!(m.backend().writes.is_empty());
    }

    #[test]
    fn power_limits_require_a_custom_curve_on_this_model() {
        let (mut m, _) = mgr();
        let w = personal();
        let r = m.handle(
            &w,
            &req(
                "a",
                "SetPowerLimits",
                json!({"profile": "custom2", "spl_w": 60}),
            ),
            0,
        );
        assert_eq!(code(&r), Some(ErrorCode::PreconditionFailed));
        // Dynamic Boost no es del APU: no necesita curva.
        let r = m.handle(
            &w,
            &req(
                "b",
                "SetPowerLimits",
                json!({"profile": "custom2", "nv_dynamic_boost_w": 15}),
            ),
            0,
        );
        assert_eq!(r.status, Status::Ok);
        let r = m.handle(
            &w,
            &req(
                "c",
                "SetPowerLimits",
                json!({"profile": "custom2", "nv_dynamic_boost_w": 25}),
            ),
            0,
        );
        assert_eq!(
            code(&r),
            Some(ErrorCode::OutOfRange),
            "el tope de 25 W de G-Helper no vale en este modelo"
        );
        let r = m.handle(
            &w,
            &req(
                "d",
                "SetFanCurve",
                json!({"profile": "custom2", "fan": "cpu", "points": turbo_curve()}),
            ),
            0,
        );
        assert_eq!(r.status, Status::Ok, "{:?}", r.error);
        let r = m.handle(
            &w,
            &req(
                "e",
                "SetPowerLimits",
                json!({"profile": "custom2", "spl_w": 60, "sppt_w": 70, "fppt_w": 80}),
            ),
            0,
        );
        assert_eq!(r.status, Status::Ok, "{:?}", r.error);
        let r = m.handle(
            &w,
            &req(
                "f",
                "SetPowerLimits",
                json!({"profile": "custom2", "spl_w": 75}),
            ),
            0,
        );
        assert_eq!(
            code(&r),
            Some(ErrorCode::InvalidParams),
            "SPL > sPPT tras fusionar"
        );
    }

    #[test]
    fn profile_apply_order_and_battery_clamp() {
        let (mut m, _) = mgr();
        let w = personal();
        m.handle(
            &w,
            &req(
                "a",
                "SetFanCurve",
                json!({"profile": "custom2", "fan": "cpu", "points": turbo_curve()}),
            ),
            0,
        );
        m.handle(
            &w,
            &req(
                "b",
                "SetPowerLimits",
                json!({"profile": "custom2", "spl_w": 60, "sppt_w": 70, "fppt_w": 80}),
            ),
            0,
        );
        m.tick(0); // fija la alimentación: batería en el simulador
        m.backend_mut().writes.clear();
        m.handle(
            &w,
            &req("c", "SetPowerProfile", json!({"profile": "custom2"})),
            1,
        );
        let writes = m.backend().writes.clone();
        assert_eq!(writes[0], "mode=Turbo");
        assert_eq!(writes[1], "curve:Cpu");
        assert!(writes.contains(&"limit:SplW=35".to_string()), "{writes:?}");
        assert!(writes.contains(&"limit:FpptW=65".to_string()), "{writes:?}");
        // Se conecta el cargador: se restauran los valores configurados.
        m.backend_mut().ac_online = true;
        m.backend_mut().writes.clear();
        m.tick(2_000);
        assert!(m.backend().writes.contains(&"limit:SplW=60".to_string()));
    }

    #[test]
    fn limits_are_written_again_after_the_firmware_settles() {
        let (mut m, audit) = mgr();
        let w = personal();
        m.backend_mut().ac_online = true;
        m.tick(0);
        m.handle(
            &w,
            &req(
                "a",
                "SetFanCurve",
                json!({"profile": "custom2", "fan": "cpu", "points": turbo_curve()}),
            ),
            0,
        );
        m.handle(
            &w,
            &req(
                "b",
                "SetPowerLimits",
                json!({"profile": "custom2", "spl_w": 60, "sppt_w": 70, "fppt_w": 80}),
            ),
            0,
        );
        m.handle(
            &w,
            &req("c", "SetPowerProfile", json!({"profile": "custom2"})),
            0,
        );
        m.backend_mut().writes.clear();
        m.tick(1_000); // fija el momento: 1 000 + LIMITS_SETTLE_MS
        m.tick(2_000);
        assert!(m.backend().writes.is_empty(), "{:?}", m.backend().writes);
        m.tick(4_000);
        let writes = m.backend().writes.clone();
        assert!(writes.contains(&"limit:SplW=60".to_string()), "{writes:?}");
        assert!(writes.contains(&"limit:FpptW=80".to_string()), "{writes:?}");
        assert!(!writes.iter().any(|x| x.starts_with("mode=")), "{writes:?}");
        // Solo una vez por cambio de modo.
        m.backend_mut().writes.clear();
        m.tick(10_000);
        assert!(m.backend().writes.is_empty(), "{:?}", m.backend().writes);
        assert!(audit
            .0
            .lock()
            .unwrap()
            .iter()
            .any(|r| r.op == "LimitsReapplied" && r.outcome == "ok"));
    }

    #[test]
    fn backend_failure_rolls_back_settings() {
        let (mut m, _) = mgr();
        let w = personal();
        m.backend_mut().fail_next_write = Some(BackendError::Io("EIO".into()));
        let r = m.handle(
            &w,
            &req("a", "SetPowerProfile", json!({"profile": "turbo"})),
            0,
        );
        assert_eq!(code(&r), Some(ErrorCode::BackendFailure));
        assert_eq!(m.settings().active, ProfileId::Balanced);
        // Error transitorio: el mismo id puede reintentarse.
        let r = m.handle(
            &w,
            &req("a", "SetPowerProfile", json!({"profile": "turbo"})),
            2_000,
        );
        assert_eq!(r.status, Status::Ok);
        assert_eq!(m.settings().active, ProfileId::Turbo);
    }

    #[test]
    fn thermal_watchdog_restores_factory_curves() {
        let (mut m, audit) = mgr();
        let w = personal();
        m.handle(
            &w,
            &req(
                "a",
                "SetFanCurve",
                json!({"profile": "balanced", "fan": "cpu", "points": turbo_curve()}),
            ),
            0,
        );
        m.backend_mut().cpu_c = 99.0;
        m.tick(1_000);
        m.tick(5_000);
        assert!(!m.watchdog.tripped);
        m.backend_mut().writes.clear();
        m.tick(11_000);
        assert!(m.watchdog.tripped);
        assert!(m.backend().writes.contains(&"curves=factory".to_string()));
        // Ninguna operación lo desarma, ni siquiera de Personal.
        m.handle(
            &w,
            &req("b", "SetPowerProfile", json!({"profile": "turbo"})),
            12_000,
        );
        m.handle(
            &w,
            &req(
                "c",
                "SetFanCurve",
                json!({"profile": "turbo", "fan": "cpu", "points": turbo_curve()}),
            ),
            12_500,
        );
        assert!(m.watchdog.tripped);
        // Se rearma solo tras enfriarse durante hold_s por debajo del margen.
        m.backend_mut().cpu_c = 92.0;
        m.tick(13_000);
        m.tick(30_000);
        assert!(m.watchdog.tripped, "92 °C no basta: umbral 98 − margen 10");
        m.backend_mut().cpu_c = 70.0;
        m.tick(31_000);
        m.tick(35_000);
        assert!(m.watchdog.tripped);
        m.tick(41_000);
        assert!(!m.watchdog.tripped);
        assert!(audit
            .0
            .lock()
            .unwrap()
            .iter()
            .any(|r| r.op == "ThermalWatchdog"));
    }

    #[test]
    fn gpu_eco_refused_while_leased() {
        let (mut m, _) = mgr();
        let w = personal();
        let r = m.handle(
            &w,
            &req("a", "RequestGpuTransition", json!({"target": "standard"})),
            0,
        );
        assert_eq!(r.status, Status::Pending);
        m.tick(100);
        m.gpu_mut()
            .set_hold(genesis_common::GpuHold::Leased(Domain::Gaming));
        let r = m.handle(
            &w,
            &req("b", "RequestGpuTransition", json!({"target": "eco"})),
            30_000,
        );
        assert_eq!(code(&r), Some(ErrorCode::Busy));
        assert!(m.backend().dgpu_on);
    }

    #[test]
    fn auto_policy_switches_on_power_change() {
        let (mut m, _) = mgr();
        let w = personal();
        let pol = json!({"on_battery": {"profile": "silent", "gpu": "eco"}, "on_ac": {"profile": "turbo", "gpu": "standard"}});
        assert_eq!(
            m.handle(&w, &req("a", "SetAutoPolicy", pol), 0).status,
            Status::Ok
        );
        let bad = json!({"on_battery": {"profile": "silent", "gpu": "ultimate"}, "on_ac": {"profile": "turbo", "gpu": "standard"}});
        assert_eq!(
            code(&m.handle(&w, &req("b", "SetAutoPolicy", bad), 0)),
            Some(ErrorCode::InvalidParams)
        );
        m.tick(0);
        m.backend_mut().ac_online = true;
        m.tick(1_000);
        assert_eq!(m.settings().active, ProfileId::Turbo);
        assert!(m.backend().dgpu_on);
        m.tick(1_100); // confirma el encendido
        m.backend_mut().ac_online = false;
        m.tick(2_000);
        assert_eq!(m.settings().active, ProfileId::Silent);
        assert!(!m.backend().dgpu_on);
    }

    #[test]
    fn auto_policy_gpu_is_retried_after_the_lease_ends() {
        let (mut m, _) = mgr();
        let w = personal();
        let pol = json!({"on_battery": {"profile": "silent", "gpu": "eco"}, "on_ac": {"profile": "turbo", "gpu": "standard"}});
        m.handle(&w, &req("a", "SetAutoPolicy", pol), 0);
        m.backend_mut().ac_online = true;
        m.tick(0);
        m.handle(
            &w,
            &req("b", "RequestGpuTransition", json!({"target": "standard"})),
            0,
        );
        m.tick(100);
        assert!(m.backend().dgpu_on);
        // Se desconecta el cargador en plena partida: la RTX está arrendada.
        m.gpu_mut()
            .set_hold(genesis_common::GpuHold::Leased(Domain::Personal));
        m.backend_mut().ac_online = false;
        m.tick(1_000);
        m.tick(2_000);
        assert!(m.backend().dgpu_on, "arrendada: no se apaga");
        // Termina la partida: la política se aplica en el siguiente tick.
        m.gpu_mut().set_hold(genesis_common::GpuHold::Free);
        m.tick(3_000);
        assert!(!m.backend().dgpu_on);
        assert_eq!(m.settings().gpu_mode, GpuMode::Eco);
    }

    #[test]
    fn unreadable_battery_means_battery_limits() {
        let b = SimBackend {
            battery_fails: true,
            ..Default::default()
        };
        let mut m =
            HardwareManager::new(ga403wp(), b, Box::new(MemoryAudit::default()), None).unwrap();
        m.startup(0).unwrap();
        assert_eq!(m.last_ac, Some(false));
    }

    #[test]
    fn read_only_startup_writes_nothing_and_is_not_an_error() {
        let audit = MemoryAudit::default();
        let b = crate::backend::readonly::ReadOnlyBackend::new(SimBackend::default());
        let mut m = HardwareManager::new(ga403wp(), b, Box::new(audit.clone()), None).unwrap();
        m.startup_read_only(0);
        assert!(m.backend_mut().inner().writes.is_empty());
        assert_eq!(m.last_ac, Some(SimBackend::default().ac_online));
        let recs = audit.0.lock().unwrap();
        assert_eq!(
            (recs[0].op.as_str(), recs[0].outcome.as_str()),
            ("startup", "skipped")
        );
    }

    #[test]
    fn tampered_settings_are_rejected() {
        let mut s = Settings::default();
        let mut ps = ProfileSettings::default();
        ps.limits.insert(LimitKind::SplW, 200);
        s.profiles.insert(ProfileId::Turbo, ps);
        let r = HardwareManager::new(
            ga403wp(),
            SimBackend::default(),
            Box::new(MemoryAudit::default()),
            Some(s),
        );
        assert!(r.is_err());
        let json = r#"{"version":1,"active":"turbo","gpu_mode":"eco","profiles":{"turbo":{"curves":{"cpu":[{"temp_c":30,"duty_pct":0}]}}}}"#;
        let s: Settings = serde_json::from_str(json).unwrap();
        assert!(s.check(&ga403wp()).is_err(), "curva de un punto");
    }
}
