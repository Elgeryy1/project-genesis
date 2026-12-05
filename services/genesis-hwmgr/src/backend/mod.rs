//! Backends de hardware. El servicio solo habla con el hardware a través de
//! [`HardwareBackend`]; validación, autorización y política viven por encima.

pub mod readonly;
pub mod sim;
pub mod sysfs;

use crate::profile::FirmwareMode;
use crate::protocol::{CurvePoint, FanId, LimitKind};
use serde::Serialize;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BackendError {
    /// El atributo no existe en este kernel o firmware.
    Unsupported(String),
    /// El dispositivo existe pero no está disponible ahora (p. ej. dGPU apagada).
    NotAvailable(String),
    Io(String),
    /// Se negó una operación peligrosa en el propio backend (última barrera).
    Refused(String),
}

impl std::fmt::Display for BackendError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            BackendError::Unsupported(s) => write!(f, "no soportado: {s}"),
            BackendError::NotAvailable(s) => write!(f, "no disponible: {s}"),
            BackendError::Io(s) => write!(f, "E/S: {s}"),
            BackendError::Refused(s) => write!(f, "rechazado: {s}"),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct BatteryStatus {
    pub percent: u8,
    pub state: String,
    pub ac_online: bool,
    pub energy_full_mwh: Option<u32>,
    pub energy_design_mwh: Option<u32>,
    pub power_now_mw: Option<u32>,
    pub cycle_count: Option<u32>,
    /// Límite de carga leído del hardware, si el backend lo sabe.
    pub charge_limit: Option<u8>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct FanReading {
    pub fan: FanId,
    pub rpm: u32,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Temperatures {
    pub cpu_c: Option<f32>,
    /// Solo si la dGPU está encendida y la lectura es del anfitrión.
    pub gpu_c: Option<f32>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct PowerReading {
    pub battery_discharge_w: Option<f32>,
    pub apu_w: Option<f32>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum MuxMode {
    Hybrid,
    Dgpu,
}

pub trait HardwareBackend: Send {
    fn firmware_mode(&self) -> Result<FirmwareMode, BackendError>;
    fn set_firmware_mode(&mut self, mode: FirmwareMode) -> Result<(), BackendError>;
    fn set_fan_curve(&mut self, fan: FanId, points: &[CurvePoint]) -> Result<(), BackendError>;
    /// Vuelve a las curvas de fábrica del modo actual.
    fn reset_fan_curves(&mut self) -> Result<(), BackendError>;
    fn set_power_limit(&mut self, kind: LimitKind, value: u16) -> Result<(), BackendError>;
    fn set_charge_limit(&mut self, percent: u8) -> Result<(), BackendError>;
    fn set_keyboard_backlight(&mut self, level: u8) -> Result<(), BackendError>;
    fn battery(&self) -> Result<BatteryStatus, BackendError>;
    fn fans(&self) -> Result<Vec<FanReading>, BackendError>;
    fn temperatures(&self) -> Result<Temperatures, BackendError>;
    fn power(&self) -> Result<PowerReading, BackendError>;
    fn mux(&self) -> Result<MuxMode, BackendError>;
    fn dgpu_powered(&self) -> Result<bool, BackendError>;
    /// Encender o apagar físicamente la dGPU (`dgpu_disable`). Solo lo invoca el
    /// coordinador de GPU, que garantiza que no está asignada a ninguna VM.
    fn set_dgpu_power(&mut self, on: bool) -> Result<(), BackendError>;
}
