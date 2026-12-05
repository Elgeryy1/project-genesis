//! Perfil de hardware: capacidades y límites seguros de un modelo concreto.
//!
//! Se carga de `configs/hardware/<modelo>.json`. Añadir un portátil nuevo es
//! añadir un perfil, no cambiar código. Los rangos del perfil son el techo de
//! la política; en Linux se intersectan además con los `min_value`/`max_value`
//! que publique el firmware (`asus-armoury`).

use crate::protocol::{CurvePoint, FanId, LimitKind};
use genesis_common::ProfileId;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FirmwareMode {
    Silent,
    Balanced,
    Turbo,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Range {
    pub min: u16,
    pub max: u16,
}

impl Range {
    pub fn contains(&self, v: u16) -> bool {
        v >= self.min && v <= self.max
    }

    pub fn intersect(&self, other: &Range) -> Option<Range> {
        let r = Range {
            min: self.min.max(other.min),
            max: self.max.min(other.max),
        };
        (r.min <= r.max).then_some(r)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct FanCurvePolicy {
    /// Número exacto de puntos que acepta el firmware.
    pub points: usize,
    pub temp_min_c: u8,
    pub temp_max_c: u8,
    /// Cota inferior de ciclo de trabajo por ventilador, como puntos (temperatura, %).
    /// Se interpola linealmente; por debajo del primer punto vale el primero.
    pub floor: BTreeMap<FanId, Vec<(u8, u8)>>,
}

impl FanCurvePolicy {
    /// Ciclo mínimo permitido para `fan` a `temp_c`.
    pub fn floor_at(&self, fan: FanId, temp_c: u8) -> u8 {
        let Some(pts) = self.floor.get(&fan) else {
            return 0;
        };
        if pts.is_empty() {
            return 0;
        }
        if temp_c <= pts[0].0 {
            return pts[0].1;
        }
        for w in pts.windows(2) {
            let ((t0, d0), (t1, d1)) = (w[0], w[1]);
            if temp_c <= t1 {
                if t1 == t0 {
                    return d0.max(d1);
                }
                let num = (temp_c - t0) as u32 * (d1 as i32 - d0 as i32).unsigned_abs();
                let delta = num.div_ceil((t1 - t0) as u32); // redondeo hacia arriba
                return if d1 >= d0 {
                    d0 + delta as u8
                } else {
                    d0 - delta as u8
                };
            }
        }
        pts[pts.len() - 1].1
    }

    pub fn default_curve(&self, fan: FanId) -> Vec<CurvePoint> {
        self.floor
            .get(&fan)
            .map(|v| {
                v.iter()
                    .map(|&(t, d)| CurvePoint {
                        temp_c: t,
                        duty_pct: d,
                    })
                    .collect()
            })
            .unwrap_or_default()
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct GpuCaps {
    pub has_dgpu: bool,
    pub has_mux: bool,
    pub ultimate_requires_reboot: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ThermalWatchdog {
    pub cpu_c: u8,
    pub gpu_c: u8,
    pub hold_s: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct HardwareProfile {
    pub model: String,
    pub display_name: String,
    pub bios_tested: Vec<String>,
    /// Texto libre con el origen de cada cifra y su etiqueta de evidencia.
    pub provenance: Vec<String>,
    pub profiles: BTreeMap<ProfileId, FirmwareMode>,
    pub fans: Vec<FanId>,
    pub fan_curve: FanCurvePolicy,
    /// Rangos con cargador. Con batería se aplica además `power_limits_battery`.
    pub power_limits: BTreeMap<LimitKind, Range>,
    #[serde(default)]
    pub power_limits_battery: BTreeMap<LimitKind, Range>,
    /// El firmware ignora los límites de potencia si no hay una curva de
    /// ventilador personalizada activa (asus-armoury `requires_fan_curve`).
    #[serde(default)]
    pub ppt_requires_fan_curve: bool,
    pub charge_limit: Range,
    /// Valores exactos admitidos (vacío = cualquiera dentro del rango).
    #[serde(default)]
    pub charge_limit_allowed: Vec<u8>,
    pub keyboard_backlight_levels: u8,
    pub refresh_rates_hz: Vec<u16>,
    pub supports_overdrive: bool,
    pub gpu: GpuCaps,
    pub thermal_watchdog: ThermalWatchdog,
    /// Rutas relativas a la raíz de sysfs, solo para el backend Linux.
    #[serde(default)]
    pub sysfs: BTreeMap<String, String>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct ProfileError(pub String);

impl HardwareProfile {
    pub fn from_json(s: &str) -> Result<Self, ProfileError> {
        let p: HardwareProfile =
            serde_json::from_str(s).map_err(|e| ProfileError(e.to_string()))?;
        p.check()?;
        Ok(p)
    }

    /// Coherencia interna del perfil: un perfil incoherente no se carga.
    pub fn check(&self) -> Result<(), ProfileError> {
        let err = |m: String| Err(ProfileError(m));
        for id in ProfileId::ALL {
            if !self.profiles.contains_key(&id) {
                return err(format!("falta el perfil {id:?}"));
            }
        }
        if self.fan_curve.points == 0 || self.fan_curve.temp_min_c >= self.fan_curve.temp_max_c {
            return err("política de curvas incoherente".into());
        }
        for fan in &self.fans {
            let Some(floor) = self.fan_curve.floor.get(fan) else {
                return err(format!("falta la cota inferior del ventilador {fan:?}"));
            };
            if floor.len() != self.fan_curve.points {
                return err(format!(
                    "la cota de {fan:?} debe tener {} puntos",
                    self.fan_curve.points
                ));
            }
            if floor
                .windows(2)
                .any(|w| w[1].0 <= w[0].0 || w[1].1 < w[0].1)
                || floor.iter().any(|p| p.1 > 100)
            {
                return err(format!("la cota de {fan:?} no es monótona"));
            }
        }
        for (k, r) in &self.power_limits {
            if r.min > r.max {
                return err(format!("rango vacío en {k:?}"));
            }
        }
        if self.charge_limit.min > self.charge_limit.max || self.charge_limit.max > 100 {
            return err("rango de carga no válido".into());
        }
        if self
            .charge_limit_allowed
            .iter()
            .any(|v| !self.charge_limit.contains(*v as u16))
        {
            return err("valores de carga fuera de rango".into());
        }
        for (k, r) in &self.power_limits_battery {
            if r.min > r.max || !self.power_limits.contains_key(k) {
                return err(format!("límite con batería incoherente en {k:?}"));
            }
        }
        if self.refresh_rates_hz.is_empty() {
            return err("sin frecuencias de refresco".into());
        }
        Ok(())
    }

    pub fn firmware_mode(&self, p: ProfileId) -> FirmwareMode {
        self.profiles[&p]
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    pub fn ga403wp() -> HardwareProfile {
        let s = include_str!("../../../configs/hardware/ga403wp.json");
        HardwareProfile::from_json(s).expect("el perfil del G14 debe cargar")
    }

    #[test]
    fn reference_profile_loads() {
        let p = ga403wp();
        assert_eq!(p.model, "GA403WP");
        assert_eq!(p.fans.len(), 3);
    }

    #[test]
    fn floor_interpolates_upwards() {
        let p = ga403wp();
        let f = &p.fan_curve;
        // Entre dos puntos de la cota el valor nunca baja del menor de ellos.
        let pts = &f.floor[&FanId::Cpu];
        for w in pts.windows(2) {
            for t in w[0].0..=w[1].0 {
                let v = f.floor_at(FanId::Cpu, t);
                assert!(v >= w[0].1 && v <= w[1].1, "t={t} v={v}");
            }
        }
        assert_eq!(f.floor_at(FanId::Cpu, 0), pts[0].1);
        assert_eq!(f.floor_at(FanId::Cpu, 120), pts[pts.len() - 1].1);
    }

    #[test]
    fn incoherent_profiles_are_rejected() {
        let mut p = ga403wp();
        p.fan_curve.floor.get_mut(&FanId::Gpu).unwrap()[3].1 = 0;
        assert!(p.check().is_err());
        let mut p = ga403wp();
        p.profiles.remove(&ProfileId::Custom2);
        assert!(p.check().is_err());
    }

    #[test]
    fn range_intersection() {
        let a = Range { min: 5, max: 80 };
        assert_eq!(
            a.intersect(&Range { min: 15, max: 100 }),
            Some(Range { min: 15, max: 80 })
        );
        assert_eq!(a.intersect(&Range { min: 90, max: 100 }), None);
    }
}
