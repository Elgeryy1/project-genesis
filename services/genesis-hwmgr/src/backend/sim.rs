//! Backend simulado: un G14 de mentira con un modelo térmico de juguete.
//! Sirve para pruebas y para desarrollar el fork de G-Helper sin el portátil.

use super::{
    BackendError, BatteryStatus, FanReading, HardwareBackend, MuxMode, PowerReading, Temperatures,
};
use crate::profile::FirmwareMode;
use crate::protocol::{CurvePoint, FanId, LimitKind};
use std::collections::BTreeMap;

#[derive(Debug, Clone)]
pub struct SimBackend {
    pub mode: FirmwareMode,
    pub curves: BTreeMap<FanId, Vec<CurvePoint>>,
    pub limits: BTreeMap<LimitKind, u16>,
    pub charge_limit: u8,
    pub kbd: u8,
    pub battery_percent: u8,
    pub ac_online: bool,
    pub cpu_c: f32,
    pub gpu_c: f32,
    pub dgpu_on: bool,
    pub mux: MuxMode,
    /// Registro de escrituras en orden, para que las pruebas comprueben el orden.
    pub writes: Vec<String>,
    /// Si se fija, la siguiente escritura falla con este error (inyección de fallos).
    pub fail_next_write: Option<BackendError>,
    /// Si es `true`, leer la batería falla.
    pub battery_fails: bool,
}

impl Default for SimBackend {
    fn default() -> Self {
        Self {
            mode: FirmwareMode::Balanced,
            curves: BTreeMap::new(),
            limits: BTreeMap::new(),
            charge_limit: 100,
            kbd: 1,
            battery_percent: 89,
            ac_online: false,
            cpu_c: 55.0,
            gpu_c: 0.0,
            dgpu_on: false,
            mux: MuxMode::Hybrid,
            writes: Vec::new(),
            fail_next_write: None,
            battery_fails: false,
        }
    }
}

impl SimBackend {
    fn write(&mut self, what: String) -> Result<(), BackendError> {
        if let Some(e) = self.fail_next_write.take() {
            return Err(e);
        }
        self.writes.push(what);
        Ok(())
    }
}

impl HardwareBackend for SimBackend {
    fn firmware_mode(&self) -> Result<FirmwareMode, BackendError> {
        Ok(self.mode)
    }
    fn set_firmware_mode(&mut self, mode: FirmwareMode) -> Result<(), BackendError> {
        self.write(format!("mode={mode:?}"))?;
        self.mode = mode;
        Ok(())
    }
    fn set_fan_curve(&mut self, fan: FanId, points: &[CurvePoint]) -> Result<(), BackendError> {
        self.write(format!("curve:{fan:?}"))?;
        self.curves.insert(fan, points.to_vec());
        Ok(())
    }
    fn reset_fan_curves(&mut self) -> Result<(), BackendError> {
        self.write("curves=factory".into())?;
        self.curves.clear();
        Ok(())
    }
    fn set_power_limit(&mut self, kind: LimitKind, value: u16) -> Result<(), BackendError> {
        self.write(format!("limit:{kind:?}={value}"))?;
        self.limits.insert(kind, value);
        Ok(())
    }
    fn set_charge_limit(&mut self, percent: u8) -> Result<(), BackendError> {
        self.write(format!("charge={percent}"))?;
        self.charge_limit = percent;
        Ok(())
    }
    fn set_keyboard_backlight(&mut self, level: u8) -> Result<(), BackendError> {
        self.write(format!("kbd={level}"))?;
        self.kbd = level;
        Ok(())
    }
    fn battery(&self) -> Result<BatteryStatus, BackendError> {
        if self.battery_fails {
            return Err(BackendError::Io("batería ilegible (simulado)".into()));
        }
        Ok(BatteryStatus {
            percent: self.battery_percent,
            state: if self.ac_online {
                "charging".into()
            } else {
                "discharging".into()
            },
            ac_online: self.ac_online,
            energy_full_mwh: Some(66_737),
            energy_design_mwh: Some(73_000),
            power_now_mw: Some(if self.ac_online { 0 } else { 9_500 }),
            cycle_count: None,
            charge_limit: Some(self.charge_limit),
        })
    }
    fn fans(&self) -> Result<Vec<FanReading>, BackendError> {
        let rpm = (self.cpu_c.max(30.0) - 30.0) as u32 * 60;
        Ok(vec![
            FanReading {
                fan: FanId::Cpu,
                rpm,
            },
            FanReading {
                fan: FanId::Gpu,
                rpm: if self.dgpu_on { rpm } else { 0 },
            },
            FanReading {
                fan: FanId::Mid,
                rpm: rpm / 2,
            },
        ])
    }
    fn temperatures(&self) -> Result<Temperatures, BackendError> {
        Ok(Temperatures {
            cpu_c: Some(self.cpu_c),
            gpu_c: self.dgpu_on.then_some(self.gpu_c),
        })
    }
    fn power(&self) -> Result<PowerReading, BackendError> {
        Ok(PowerReading {
            battery_discharge_w: (!self.ac_online).then_some(9.5),
            apu_w: Some(6.0),
        })
    }
    fn mux(&self) -> Result<MuxMode, BackendError> {
        Ok(self.mux)
    }
    fn dgpu_powered(&self) -> Result<bool, BackendError> {
        Ok(self.dgpu_on)
    }
    fn set_dgpu_power(&mut self, on: bool) -> Result<(), BackendError> {
        if !on && self.mux == MuxMode::Dgpu {
            // Igual que asus-armoury en 7.4: no se apaga la GPU que gobierna el panel.
            return Err(BackendError::Refused(
                "la dGPU gobierna el panel (MUX en dGPU)".into(),
            ));
        }
        self.write(format!("dgpu={}", if on { "on" } else { "off" }))?;
        self.dgpu_on = on;
        Ok(())
    }
}
