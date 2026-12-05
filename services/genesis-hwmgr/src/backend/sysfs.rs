//! Backend Linux sobre sysfs (asus-wmi, asus-armoury, hwmon, power_supply).
//!
//! Seguridad: solo escribe en ficheros que **ya existen** y que están en una
//! lista cerrada calculada al arrancar a partir del perfil del modelo. No crea
//! ficheros, no sigue rutas que vengan de un invitado y no escribe nunca en el
//! EC ni en registros sin documentar. La raíz es configurable para poder
//! probarlo sobre un árbol falso.
//!
//! Las rutas y unidades están marcadas [PREV] en el perfil hasta verificarlas
//! en el kernel del laboratorio (docs/HARDWARE_COMPATIBILITY.md).

use super::{
    BackendError, BatteryStatus, FanReading, HardwareBackend, MuxMode, PowerReading, Temperatures,
};
use crate::profile::{FirmwareMode, HardwareProfile};
use crate::protocol::{CurvePoint, FanId, LimitKind};
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

pub struct SysfsBackend {
    root: PathBuf,
    paths: BTreeMap<String, PathBuf>,
    curve_hwmon: Option<PathBuf>,
    rpm_hwmon: Option<PathBuf>,
    cpu_temp_hwmon: Option<PathBuf>,
    temp_scale: u32,
    writable: BTreeSet<PathBuf>,
    fans: Vec<FanId>,
}

fn pwm_index(fan: FanId) -> u8 {
    match fan {
        FanId::Cpu => 1,
        FanId::Gpu => 2,
        FanId::Mid => 3,
    }
}

const WRITABLE_KEYS: [&str; 10] = [
    "platform_profile",
    "charge_limit",
    "dgpu_disable",
    "spl_w",
    "sppt_w",
    "fppt_w",
    "nv_dynamic_boost_w",
    "nv_temp_target_c",
    "kbd_backlight",
    // gpu_mux_mode se lee pero no se escribe desde aquí: Ultimate es un perfil de arranque.
    "__none__",
];

impl SysfsBackend {
    pub fn new(root: impl Into<PathBuf>, profile: &HardwareProfile) -> Self {
        let root = root.into();
        let mut paths = BTreeMap::new();
        for (k, rel) in &profile.sysfs {
            if !k.starts_with("hwmon_") && k != "fan_curve_temp_scale" {
                paths.insert(k.clone(), root.join(rel));
            }
        }
        let find = |name: &str| find_hwmon(&root, name);
        let curve_hwmon = profile
            .sysfs
            .get("hwmon_fan_curve_name")
            .and_then(|n| find(n));
        let rpm_hwmon = profile
            .sysfs
            .get("hwmon_fan_rpm_name")
            .and_then(|n| find(n));
        let cpu_temp_hwmon = profile
            .sysfs
            .get("hwmon_cpu_temp_name")
            .and_then(|n| find(n));
        let temp_scale = profile
            .sysfs
            .get("fan_curve_temp_scale")
            .and_then(|s| s.parse().ok())
            .unwrap_or(1);

        let mut writable = BTreeSet::new();
        for k in WRITABLE_KEYS {
            if let Some(p) = paths.get(k) {
                writable.insert(p.clone());
            }
        }
        if let Some(h) = &curve_hwmon {
            for fan in &profile.fans {
                let n = pwm_index(*fan);
                writable.insert(h.join(format!("pwm{n}_enable")));
                for m in 1..=profile.fan_curve.points {
                    writable.insert(h.join(format!("pwm{n}_auto_point{m}_temp")));
                    writable.insert(h.join(format!("pwm{n}_auto_point{m}_pwm")));
                }
            }
        }
        Self {
            root,
            paths,
            curve_hwmon,
            rpm_hwmon,
            cpu_temp_hwmon,
            temp_scale,
            writable,
            fans: profile.fans.clone(),
        }
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    fn path(&self, key: &str) -> Result<&PathBuf, BackendError> {
        self.paths
            .get(key)
            .ok_or_else(|| BackendError::Unsupported(format!("sin ruta para {key}")))
    }

    fn read(&self, p: &Path) -> Result<String, BackendError> {
        fs::read_to_string(p)
            .map(|s| s.trim().to_owned())
            .map_err(|e| {
                if e.kind() == std::io::ErrorKind::NotFound {
                    BackendError::Unsupported(format!("{} no existe", p.display()))
                } else {
                    BackendError::Io(format!("{}: {e}", p.display()))
                }
            })
    }

    fn read_key(&self, key: &str) -> Result<String, BackendError> {
        let p = self.path(key)?.clone();
        self.read(&p)
    }

    fn write(&self, p: &Path, value: &str) -> Result<(), BackendError> {
        if !self.writable.contains(p) {
            return Err(BackendError::Refused(format!(
                "{} no está en la lista de escritura",
                p.display()
            )));
        }
        if !p.is_file() {
            return Err(BackendError::Unsupported(format!(
                "{} no existe",
                p.display()
            )));
        }
        let mut f = fs::OpenOptions::new()
            .write(true)
            .create(false)
            .truncate(true)
            .open(p)
            .map_err(|e| BackendError::Io(format!("{}: {e}", p.display())))?;
        f.write_all(value.as_bytes())
            .map_err(|e| BackendError::Io(format!("{}: {e}", p.display())))
    }

    fn write_key(&self, key: &str, value: &str) -> Result<(), BackendError> {
        let p = self.path(key)?.clone();
        self.write(&p, value)
    }
}

fn find_hwmon(root: &Path, name: &str) -> Option<PathBuf> {
    let dir = root.join("class/hwmon");
    let mut entries: Vec<_> = fs::read_dir(dir)
        .ok()?
        .flatten()
        .map(|e| e.path())
        .collect();
    entries.sort();
    entries.into_iter().find(|p| {
        fs::read_to_string(p.join("name"))
            .map(|s| s.trim() == name)
            .unwrap_or(false)
    })
}

fn limit_key(kind: LimitKind) -> &'static str {
    match kind {
        LimitKind::SplW => "spl_w",
        LimitKind::SpptW => "sppt_w",
        LimitKind::FpptW => "fppt_w",
        LimitKind::NvDynamicBoostW => "nv_dynamic_boost_w",
        LimitKind::NvTempTargetC => "nv_temp_target_c",
    }
}

fn parse_u32(s: &str, what: &str) -> Result<u32, BackendError> {
    s.parse()
        .map_err(|_| BackendError::Io(format!("valor no numérico en {what}: {s:?}")))
}

/// µA·µV (o µAh·µV) → mW (o mWh): divide entre 10⁹. Sin desbordamiento con valores reales.
fn micro_product_to_milli(a: u64, b: u64) -> Option<u64> {
    a.checked_mul(b).map(|v| v / 1_000_000_000)
}

impl HardwareBackend for SysfsBackend {
    fn firmware_mode(&self) -> Result<FirmwareMode, BackendError> {
        match self.read_key("platform_profile")?.as_str() {
            "quiet" | "low-power" => Ok(FirmwareMode::Silent),
            "balanced" => Ok(FirmwareMode::Balanced),
            "performance" => Ok(FirmwareMode::Turbo),
            other => Err(BackendError::Io(format!("perfil desconocido {other:?}"))),
        }
    }

    fn set_firmware_mode(&mut self, mode: FirmwareMode) -> Result<(), BackendError> {
        let v = match mode {
            FirmwareMode::Silent => "quiet",
            FirmwareMode::Balanced => "balanced",
            FirmwareMode::Turbo => "performance",
        };
        self.write_key("platform_profile", v)
    }

    fn set_fan_curve(&mut self, fan: FanId, points: &[CurvePoint]) -> Result<(), BackendError> {
        let h = self
            .curve_hwmon
            .clone()
            .ok_or_else(|| BackendError::Unsupported("sin asus_custom_fan_curve".into()))?;
        let n = pwm_index(fan);
        for (i, p) in points.iter().enumerate() {
            let m = i + 1;
            self.write(
                &h.join(format!("pwm{n}_auto_point{m}_temp")),
                &(p.temp_c as u32 * self.temp_scale).to_string(),
            )?;
            // El kernel usa 0–255; se redondea hacia arriba para no quedar por debajo de la cota.
            let pwm = (p.duty_pct as u32 * 255).div_ceil(100);
            self.write(
                &h.join(format!("pwm{n}_auto_point{m}_pwm")),
                &pwm.to_string(),
            )?;
        }
        self.write(&h.join(format!("pwm{n}_enable")), "1")
    }

    fn reset_fan_curves(&mut self) -> Result<(), BackendError> {
        let h = self
            .curve_hwmon
            .clone()
            .ok_or_else(|| BackendError::Unsupported("sin asus_custom_fan_curve".into()))?;
        for fan in self.fans.clone() {
            self.write(&h.join(format!("pwm{}_enable", pwm_index(fan))), "3")?;
        }
        Ok(())
    }

    fn set_power_limit(&mut self, kind: LimitKind, value: u16) -> Result<(), BackendError> {
        self.write_key(limit_key(kind), &value.to_string())
    }

    fn set_charge_limit(&mut self, percent: u8) -> Result<(), BackendError> {
        self.write_key("charge_limit", &percent.to_string())
    }

    fn set_keyboard_backlight(&mut self, level: u8) -> Result<(), BackendError> {
        self.write_key("kbd_backlight", &level.to_string())
    }

    fn battery(&self) -> Result<BatteryStatus, BackendError> {
        let dir = self.path("battery_dir")?.clone();
        let opt = |f: &str| {
            self.read(&dir.join(f))
                .ok()
                .and_then(|s| s.parse::<u64>().ok())
        };
        // Algunos controladores publican la corriente con signo (negativa al descargar).
        let opt_abs = |f: &str| {
            self.read(&dir.join(f))
                .ok()
                .and_then(|s| s.parse::<i64>().ok())
                .map(|v| v.unsigned_abs())
        };
        let percent = parse_u32(&self.read(&dir.join("capacity"))?, "capacity")?.min(100) as u8;
        let ac_online = self
            .read_key("ac_online")
            .map(|s| s == "1")
            .unwrap_or(false);
        Ok(BatteryStatus {
            percent,
            state: self
                .read(&dir.join("status"))
                .unwrap_or_else(|_| "Unknown".into())
                .to_lowercase(),
            ac_online,
            // power_supply publica energía (µWh, µW) o, como la BAT1 del GA403WP, carga
            // (µAh, µA) y tensión (µV). Con carga: energía = carga × tensión mínima de
            // diseño y potencia = corriente × tensión actual.
            energy_full_mwh: opt("energy_full")
                .map(|v| v / 1000)
                .or_else(|| micro_product_to_milli(opt("charge_full")?, opt("voltage_min_design")?))
                .map(|v| v as u32),
            energy_design_mwh: opt("energy_full_design")
                .map(|v| v / 1000)
                .or_else(|| {
                    micro_product_to_milli(opt("charge_full_design")?, opt("voltage_min_design")?)
                })
                .map(|v| v as u32),
            power_now_mw: opt("power_now")
                .map(|v| v / 1000)
                .or_else(|| micro_product_to_milli(opt_abs("current_now")?, opt("voltage_now")?))
                .map(|v| v as u32),
            cycle_count: opt("cycle_count").map(|v| v as u32),
            charge_limit: self
                .read_key("charge_limit")
                .ok()
                .and_then(|s| s.parse::<u8>().ok()),
        })
    }

    fn fans(&self) -> Result<Vec<FanReading>, BackendError> {
        let h = self
            .rpm_hwmon
            .as_ref()
            .ok_or_else(|| BackendError::Unsupported("sin hwmon de ventiladores".into()))?;
        let mut out = Vec::new();
        for fan in &self.fans {
            if let Ok(s) = self.read(&h.join(format!("fan{}_input", pwm_index(*fan)))) {
                out.push(FanReading {
                    fan: *fan,
                    rpm: parse_u32(&s, "fan_input")?,
                });
            }
        }
        Ok(out)
    }

    fn temperatures(&self) -> Result<Temperatures, BackendError> {
        let cpu_c = self
            .cpu_temp_hwmon
            .as_ref()
            .and_then(|h| self.read(&h.join("temp1_input")).ok())
            .and_then(|s| s.parse::<i64>().ok())
            .map(|m| m as f32 / 1000.0);
        // La temperatura de la dGPU la conoce quien tiene su controlador (el invitado o nvidia-smi en el anfitrión).
        Ok(Temperatures { cpu_c, gpu_c: None })
    }

    fn power(&self) -> Result<PowerReading, BackendError> {
        let b = self.battery()?;
        Ok(PowerReading {
            battery_discharge_w: (!b.ac_online)
                .then(|| b.power_now_mw.map(|mw| mw as f32 / 1000.0))
                .flatten(),
            apu_w: None,
        })
    }

    fn mux(&self) -> Result<MuxMode, BackendError> {
        match self.read_key("gpu_mux_mode")?.as_str() {
            "0" => Ok(MuxMode::Dgpu),
            "1" => Ok(MuxMode::Hybrid),
            other => Err(BackendError::Io(format!(
                "gpu_mux_mode desconocido {other:?}"
            ))),
        }
    }

    fn dgpu_powered(&self) -> Result<bool, BackendError> {
        Ok(self.read_key("dgpu_disable")? == "0")
    }

    fn set_dgpu_power(&mut self, on: bool) -> Result<(), BackendError> {
        if !on && self.mux()? == MuxMode::Dgpu {
            return Err(BackendError::Refused(
                "la dGPU gobierna el panel (MUX en dGPU)".into(),
            ));
        }
        self.write_key("dgpu_disable", if on { "0" } else { "1" })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::profile::tests::ga403wp;

    /// Crea un sysfs falso mínimo con los ficheros del perfil.
    pub fn fake_sysfs(dir: &Path) {
        let p = ga403wp();
        for (k, rel) in &p.sysfs {
            if k.starts_with("hwmon_") || k == "fan_curve_temp_scale" || k == "battery_dir" {
                continue;
            }
            // Windows no admite «:» en nombres de fichero (asus::kbd_backlight);
            // ese fichero solo se crea al probar en Linux.
            if cfg!(windows) && rel.contains(':') {
                continue;
            }
            let f = dir.join(rel);
            fs::create_dir_all(f.parent().unwrap()).unwrap();
            let v = match k.as_str() {
                "platform_profile" => "balanced",
                "gpu_mux_mode" => "1",
                "dgpu_disable" => "1",
                "ac_online" => "0",
                _ => "0",
            };
            fs::write(&f, v).unwrap();
        }
        let bat = dir.join(&p.sysfs["battery_dir"]);
        fs::create_dir_all(&bat).unwrap();
        for (f, v) in [
            ("capacity", "89"),
            ("status", "Discharging"),
            ("energy_full", "66737000"),
            ("power_now", "9500000"),
            ("charge_control_end_threshold", "100"),
        ] {
            fs::write(bat.join(f), v).unwrap();
        }
        let curve = dir.join("class/hwmon/hwmon5");
        fs::create_dir_all(&curve).unwrap();
        fs::write(curve.join("name"), "asus_custom_fan_curve\n").unwrap();
        for n in 1..=3 {
            fs::write(curve.join(format!("pwm{n}_enable")), "2").unwrap();
            for m in 1..=8 {
                fs::write(curve.join(format!("pwm{n}_auto_point{m}_temp")), "0").unwrap();
                fs::write(curve.join(format!("pwm{n}_auto_point{m}_pwm")), "0").unwrap();
            }
        }
        let rpm = dir.join("class/hwmon/hwmon4");
        fs::create_dir_all(&rpm).unwrap();
        fs::write(rpm.join("name"), "asus\n").unwrap();
        fs::write(rpm.join("fan1_input"), "2300").unwrap();
        fs::write(rpm.join("fan2_input"), "0").unwrap();
        let k10 = dir.join("class/hwmon/hwmon2");
        fs::create_dir_all(&k10).unwrap();
        fs::write(k10.join("name"), "k10temp\n").unwrap();
        fs::write(k10.join("temp1_input"), "54875").unwrap();
    }

    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("genesis-sysfs-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn reads_and_writes_the_fake_tree() {
        let dir = tmp("rw");
        fake_sysfs(&dir);
        let p = ga403wp();
        let mut b = SysfsBackend::new(&dir, &p);
        assert_eq!(b.firmware_mode().unwrap(), FirmwareMode::Balanced);
        b.set_firmware_mode(FirmwareMode::Turbo).unwrap();
        assert_eq!(
            fs::read_to_string(dir.join("firmware/acpi/platform_profile")).unwrap(),
            "performance"
        );
        let bat = b.battery().unwrap();
        assert_eq!(
            (bat.percent, bat.energy_full_mwh, bat.ac_online),
            (89, Some(66_737), false)
        );
        assert_eq!(b.temperatures().unwrap().cpu_c, Some(54.875));
        assert_eq!(b.fans().unwrap()[0].rpm, 2300);
        assert_eq!(b.mux().unwrap(), MuxMode::Hybrid);
        assert!(!b.dgpu_powered().unwrap());

        let curve = p.fan_curve.default_curve(FanId::Mid);
        b.set_fan_curve(FanId::Mid, &curve).unwrap();
        let h = dir.join("class/hwmon/hwmon5");
        assert_eq!(
            fs::read_to_string(h.join("pwm3_auto_point8_temp")).unwrap(),
            "100"
        );
        // 41 % de 255 = 104,55 → 105 (hacia arriba).
        assert_eq!(
            fs::read_to_string(h.join("pwm3_auto_point8_pwm")).unwrap(),
            "105"
        );
        assert_eq!(fs::read_to_string(h.join("pwm3_enable")).unwrap(), "1");
        b.reset_fan_curves().unwrap();
        assert_eq!(fs::read_to_string(h.join("pwm1_enable")).unwrap(), "3");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn never_creates_files_or_writes_outside_the_list() {
        let dir = tmp("deny");
        fake_sysfs(&dir);
        let p = ga403wp();
        let mut b = SysfsBackend::new(&dir, &p);
        // gpu_mux_mode existe pero no es escribible por este servicio.
        let mux = dir.join(&p.sysfs["gpu_mux_mode"]);
        assert!(matches!(b.write(&mux, "0"), Err(BackendError::Refused(_))));
        // Un fichero de la lista que no existe no se crea.
        fs::remove_file(dir.join(&p.sysfs["spl_w"])).unwrap();
        assert!(matches!(
            b.set_power_limit(LimitKind::SplW, 30),
            Err(BackendError::Unsupported(_))
        ));
        assert!(!dir.join(&p.sysfs["spl_w"]).exists());
        // Rutas con «..» no están en la lista aunque apunten a un fichero de la lista.
        let sneaky = dir.join("firmware/acpi/../acpi/platform_profile");
        assert!(matches!(
            b.write(&sneaky, "quiet"),
            Err(BackendError::Refused(_))
        ));
        // Con el MUX en dGPU no se apaga la GPU.
        fs::write(&mux, "0").unwrap();
        assert!(matches!(
            b.set_dgpu_power(false),
            Err(BackendError::Refused(_))
        ));
        let _ = fs::remove_dir_all(&dir);
    }

    /// La BAT1 real del GA403WP (2026-12-05) publica carga y tensión, no energía.
    #[test]
    fn battery_reported_as_charge_is_converted_to_energy() {
        let dir = tmp("charge");
        fake_sysfs(&dir);
        let p = ga403wp();
        let bat = dir.join(&p.sysfs["battery_dir"]);
        fs::remove_file(bat.join("energy_full")).unwrap();
        fs::remove_file(bat.join("power_now")).unwrap();
        for (f, v) in [
            ("charge_full", "4216000"),
            ("charge_full_design", "4580000"),
            ("voltage_min_design", "15939000"),
            ("voltage_now", "16000000"),
            ("current_now", "-600000"),
            ("charge_control_end_threshold", "80"),
        ] {
            fs::write(bat.join(f), v).unwrap();
        }
        let b = SysfsBackend::new(&dir, &p);
        let s = b.battery().unwrap();
        assert_eq!(s.energy_full_mwh, Some(67_198));
        assert_eq!(s.energy_design_mwh, Some(73_000));
        // 0,6 A × 16 V = 9,6 W, aunque el controlador la publique con signo.
        assert_eq!(s.power_now_mw, Some(9_600));
        assert_eq!(s.charge_limit, Some(80));
        let _ = fs::remove_dir_all(&dir);
    }
}
