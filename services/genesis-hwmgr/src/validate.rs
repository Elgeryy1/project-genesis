//! Validación de parámetros contra el perfil del modelo.
//!
//! Regla general: un Windows comprometido puede pedir cualquier cosa; aquí se
//! decide si lo pedido cabe en la envolvente segura del modelo. Las
//! protecciones del firmware siguen activas por debajo; esto es una capa más,
//! no la única.

use crate::profile::HardwareProfile;
use crate::protocol::{
    ApiError, AutoPolicy, CurvePoint, ErrorCode, FanId, LimitKind, SetDisplayMode,
};
use genesis_common::GpuMode;

pub fn fan_curve(p: &HardwareProfile, fan: FanId, points: &[CurvePoint]) -> Result<(), ApiError> {
    if !p.fans.contains(&fan) {
        return Err(ApiError::new(
            ErrorCode::UnsupportedOnModel,
            "este modelo no tiene ese ventilador",
        )
        .field("fan"));
    }
    let pol = &p.fan_curve;
    if points.len() != pol.points {
        return Err(ApiError::new(
            ErrorCode::InvalidParams,
            format!("la curva debe tener exactamente {} puntos", pol.points),
        )
        .field("points"));
    }
    for (i, pt) in points.iter().enumerate() {
        let f = format!("points[{i}]");
        if pt.temp_c < pol.temp_min_c || pt.temp_c > pol.temp_max_c {
            return Err(ApiError::new(
                ErrorCode::OutOfRange,
                format!(
                    "temperatura fuera de {}–{} °C",
                    pol.temp_min_c, pol.temp_max_c
                ),
            )
            .field(format!("{f}.temp_c")));
        }
        if pt.duty_pct > 100 {
            return Err(ApiError::new(
                ErrorCode::OutOfRange,
                "ciclo de trabajo por encima de 100 %",
            )
            .field(format!("{f}.duty_pct")));
        }
        if i > 0 {
            let prev = points[i - 1];
            if pt.temp_c <= prev.temp_c {
                return Err(ApiError::new(
                    ErrorCode::InvalidParams,
                    "las temperaturas deben ser estrictamente crecientes",
                )
                .field(format!("{f}.temp_c")));
            }
            if pt.duty_pct < prev.duty_pct {
                return Err(ApiError::new(
                    ErrorCode::InvalidParams,
                    "el ciclo de trabajo no puede bajar al subir la temperatura",
                )
                .field(format!("{f}.duty_pct")));
            }
        }
        let floor = pol.floor_at(fan, pt.temp_c);
        if pt.duty_pct < floor {
            return Err(ApiError::new(
                ErrorCode::OutOfRange,
                format!(
                    "a {} °C el mínimo seguro para este ventilador es {} %",
                    pt.temp_c, floor
                ),
            )
            .field(format!("{f}.duty_pct")));
        }
    }
    // La curva tiene que cubrir la zona caliente: si su último punto queda por
    // debajo de la cota máxima, por encima regiría un valor no validado.
    let last_floor_temp = pol
        .floor
        .get(&fan)
        .and_then(|v| v.last())
        .map(|p| p.0)
        .unwrap_or(0);
    if points.last().map(|p| p.temp_c).unwrap_or(0) < last_floor_temp {
        return Err(ApiError::new(
            ErrorCode::InvalidParams,
            format!("el último punto debe estar a {last_floor_temp} °C o más"),
        )
        .field("points"));
    }
    Ok(())
}

pub fn power_limit(p: &HardwareProfile, kind: LimitKind, value: u16) -> Result<(), ApiError> {
    let field = serde_json::to_value(kind)
        .ok()
        .and_then(|v| v.as_str().map(str::to_owned))
        .unwrap_or_default();
    let Some(r) = p.power_limits.get(&kind) else {
        return Err(ApiError::new(
            ErrorCode::UnsupportedOnModel,
            "este modelo no admite ese límite",
        )
        .field(field));
    };
    if !r.contains(value) {
        return Err(ApiError::new(
            ErrorCode::OutOfRange,
            format!("valor fuera de {}–{}", r.min, r.max),
        )
        .field(field));
    }
    if matches!(kind, LimitKind::NvDynamicBoostW | LimitKind::NvTempTargetC) && !p.gpu.has_dgpu {
        return Err(ApiError::new(ErrorCode::UnsupportedOnModel, "sin GPU dedicada").field(field));
    }
    Ok(())
}

/// Coherencia entre límites del APU: SPL ≤ sPPT ≤ fPPT tras aplicar el cambio.
pub fn power_limit_order(
    spl: Option<u16>,
    sppt: Option<u16>,
    fppt: Option<u16>,
) -> Result<(), ApiError> {
    if let (Some(a), Some(b)) = (spl, sppt) {
        if a > b {
            return Err(
                ApiError::new(ErrorCode::InvalidParams, "SPL no puede superar sPPT").field("spl_w"),
            );
        }
    }
    if let (Some(b), Some(c)) = (sppt, fppt) {
        if b > c {
            return Err(
                ApiError::new(ErrorCode::InvalidParams, "sPPT no puede superar fPPT")
                    .field("sppt_w"),
            );
        }
    }
    if let (Some(a), Some(c)) = (spl, fppt) {
        if a > c {
            return Err(
                ApiError::new(ErrorCode::InvalidParams, "SPL no puede superar fPPT").field("spl_w"),
            );
        }
    }
    Ok(())
}

pub fn charge_limit(p: &HardwareProfile, percent: u8) -> Result<(), ApiError> {
    if !p.charge_limit.contains(percent as u16) {
        return Err(ApiError::new(
            ErrorCode::OutOfRange,
            format!(
                "límite de carga fuera de {}–{} %",
                p.charge_limit.min, p.charge_limit.max
            ),
        )
        .field("percent"));
    }
    if !p.charge_limit_allowed.is_empty() && !p.charge_limit_allowed.contains(&percent) {
        return Err(ApiError::new(
            ErrorCode::OutOfRange,
            format!("este modelo solo admite {:?} %", p.charge_limit_allowed),
        )
        .field("percent"));
    }
    Ok(())
}

pub fn keyboard_backlight(p: &HardwareProfile, level: u8) -> Result<(), ApiError> {
    if p.keyboard_backlight_levels == 0 {
        return Err(ApiError::new(
            ErrorCode::UnsupportedOnModel,
            "sin retroiluminación controlable",
        ));
    }
    if level >= p.keyboard_backlight_levels {
        return Err(ApiError::new(
            ErrorCode::OutOfRange,
            format!("nivel 0–{}", p.keyboard_backlight_levels - 1),
        )
        .field("level"));
    }
    Ok(())
}

pub fn display_mode(p: &HardwareProfile, m: &SetDisplayMode) -> Result<(), ApiError> {
    if !p.refresh_rates_hz.contains(&m.refresh_hz) {
        return Err(ApiError::new(
            ErrorCode::OutOfRange,
            format!("frecuencias admitidas: {:?}", p.refresh_rates_hz),
        )
        .field("refresh_hz"));
    }
    if m.overdrive.is_some() && !p.supports_overdrive {
        return Err(ApiError::new(
            ErrorCode::UnsupportedOnModel,
            "el panel no admite overdrive",
        )
        .field("overdrive"));
    }
    Ok(())
}

pub fn gpu_target(p: &HardwareProfile, target: GpuMode) -> Result<(), ApiError> {
    if !p.gpu.has_dgpu {
        return Err(
            ApiError::new(ErrorCode::UnsupportedOnModel, "sin GPU dedicada").field("target"),
        );
    }
    if target == GpuMode::Ultimate && !p.gpu.has_mux {
        return Err(
            ApiError::new(ErrorCode::UnsupportedOnModel, "sin conmutador MUX").field("target"),
        );
    }
    Ok(())
}

pub fn auto_policy(p: &HardwareProfile, a: &AutoPolicy) -> Result<(), ApiError> {
    for (field, t) in [("on_battery", a.on_battery), ("on_ac", a.on_ac)] {
        // Cambiar el MUX exige reiniciar: no puede ocurrir solo por conectar el cargador.
        if t.gpu == GpuMode::Ultimate || t.gpu == GpuMode::Optimized {
            return Err(ApiError::new(
                ErrorCode::InvalidParams,
                "la política automática solo admite eco o standard",
            )
            .field(format!("{field}.gpu")));
        }
        gpu_target(p, t.gpu).map_err(|e| e.field(format!("{field}.gpu")))?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::profile::tests::ga403wp;

    fn pts(v: &[(u8, u8)]) -> Vec<CurvePoint> {
        v.iter()
            .map(|&(t, d)| CurvePoint {
                temp_c: t,
                duty_pct: d,
            })
            .collect()
    }

    #[test]
    fn factory_silent_curve_is_accepted() {
        let p = ga403wp();
        for fan in [FanId::Cpu, FanId::Gpu, FanId::Mid] {
            fan_curve(&p, fan, &p.fan_curve.default_curve(fan)).unwrap();
        }
    }

    #[test]
    fn owners_turbo_curve_is_accepted() {
        // Curva «turbo» de CPU que tiene guardada G-Helper en el equipo de referencia.
        let p = ga403wp();
        let c = pts(&[
            (30, 17),
            (50, 26),
            (60, 34),
            (70, 41),
            (76, 52),
            (80, 67),
            (90, 81),
            (100, 90),
        ]);
        fan_curve(&p, FanId::Cpu, &c).unwrap();
    }

    #[test]
    fn dangerous_curves_are_rejected() {
        let p = ga403wp();
        let zero = pts(&[
            (30, 0),
            (40, 0),
            (50, 0),
            (60, 0),
            (70, 0),
            (80, 0),
            (90, 0),
            (100, 0),
        ]);
        assert_eq!(
            fan_curve(&p, FanId::Cpu, &zero).unwrap_err().code,
            ErrorCode::OutOfRange
        );
        let decreasing = pts(&[
            (30, 50),
            (40, 50),
            (50, 50),
            (60, 50),
            (70, 50),
            (80, 50),
            (90, 40),
            (100, 60),
        ]);
        assert_eq!(
            fan_curve(&p, FanId::Cpu, &decreasing).unwrap_err().code,
            ErrorCode::InvalidParams
        );
        let short_range = pts(&[
            (20, 50),
            (25, 50),
            (30, 50),
            (35, 60),
            (40, 60),
            (45, 60),
            (50, 60),
            (55, 60),
        ]);
        assert!(
            fan_curve(&p, FanId::Cpu, &short_range).is_err(),
            "no cubre la zona caliente"
        );
        let too_few = pts(&[(30, 50), (100, 100)]);
        assert!(fan_curve(&p, FanId::Cpu, &too_few).is_err());
        let over = pts(&[
            (30, 0),
            (49, 0),
            (59, 3),
            (66, 12),
            (71, 20),
            (80, 28),
            (90, 34),
            (120, 41),
        ]);
        assert_eq!(
            fan_curve(&p, FanId::Cpu, &over).unwrap_err().code,
            ErrorCode::OutOfRange
        );
    }

    #[test]
    fn power_limits() {
        let p = ga403wp();
        power_limit(&p, LimitKind::SplW, 45).unwrap();
        assert_eq!(
            power_limit(&p, LimitKind::SplW, 200).unwrap_err().code,
            ErrorCode::OutOfRange
        );
        assert_eq!(
            power_limit(&p, LimitKind::SplW, 0).unwrap_err().code,
            ErrorCode::OutOfRange
        );
        assert!(
            power_limit(&p, LimitKind::NvDynamicBoostW, 25).is_err(),
            "ASUS especifica 15 W"
        );
        power_limit_order(Some(30), Some(40), Some(50)).unwrap();
        assert!(power_limit_order(Some(60), Some(40), None).is_err());
        assert!(power_limit_order(None, Some(60), Some(40)).is_err());
        assert!(power_limit_order(Some(60), None, Some(40)).is_err());
    }

    #[test]
    fn charge_backlight_display() {
        let p = ga403wp();
        charge_limit(&p, 80).unwrap();
        assert!(charge_limit(&p, 70).is_err(), "GA403: solo 60/80/100");
        assert!(charge_limit(&p, 10).is_err());
        assert!(charge_limit(&p, 101).is_err());
        keyboard_backlight(&p, 3).unwrap();
        assert!(keyboard_backlight(&p, 4).is_err());
        display_mode(
            &p,
            &SetDisplayMode {
                refresh_hz: 60,
                overdrive: Some(false),
            },
        )
        .unwrap();
        assert!(display_mode(
            &p,
            &SetDisplayMode {
                refresh_hz: 144,
                overdrive: None
            }
        )
        .is_err());
    }

    #[test]
    fn auto_policy_cannot_flip_the_mux() {
        use crate::protocol::AutoTarget;
        use genesis_common::ProfileId;
        let p = ga403wp();
        let ok = AutoPolicy {
            on_battery: AutoTarget {
                profile: ProfileId::Silent,
                gpu: GpuMode::Eco,
            },
            on_ac: AutoTarget {
                profile: ProfileId::Balanced,
                gpu: GpuMode::Standard,
            },
        };
        auto_policy(&p, &ok).unwrap();
        let bad = AutoPolicy {
            on_ac: AutoTarget {
                profile: ProfileId::Turbo,
                gpu: GpuMode::Ultimate,
            },
            ..ok
        };
        assert!(auto_policy(&p, &bad).is_err());
    }
}
