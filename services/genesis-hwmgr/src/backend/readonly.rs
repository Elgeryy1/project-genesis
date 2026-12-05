//! Backend de solo lectura: envuelve a otro backend, le pasa todas las lecturas
//! y rechaza todas las escrituras.
//!
//! Para la primera fase en el equipo (2026-12-04): el G-Helper de la VM ve los
//! datos reales del anfitrión (batería, ventiladores, temperaturas, MUX…) sin
//! que nada pueda tocar el firmware hasta que el propietario lo autorice. Se
//! activa con `--backend sysfs --read-only`. Cada escritura se rechaza con
//! [`BackendError::Refused`], que el servicio traduce a `not_available`, así que
//! G-Helper la ve como una orden no aplicada y no como un fallo.

use super::{
    BackendError, BatteryStatus, FanReading, HardwareBackend, MuxMode, PowerReading, Temperatures,
};
use crate::profile::FirmwareMode;
use crate::protocol::{CurvePoint, FanId, LimitKind};

pub struct ReadOnlyBackend<B> {
    inner: B,
}

impl<B> ReadOnlyBackend<B> {
    pub fn new(inner: B) -> Self {
        Self { inner }
    }

    pub fn inner(&self) -> &B {
        &self.inner
    }
}

fn refused(what: &str) -> BackendError {
    BackendError::Refused(format!(
        "{what}: genesis-hwmgr está en solo lectura (falta --allow-hardware-writes)"
    ))
}

impl<B: HardwareBackend> HardwareBackend for ReadOnlyBackend<B> {
    fn firmware_mode(&self) -> Result<FirmwareMode, BackendError> {
        self.inner.firmware_mode()
    }
    fn set_firmware_mode(&mut self, _mode: FirmwareMode) -> Result<(), BackendError> {
        Err(refused("cambiar el modo"))
    }
    fn set_fan_curve(&mut self, _fan: FanId, _points: &[CurvePoint]) -> Result<(), BackendError> {
        Err(refused("curva de ventilador"))
    }
    fn reset_fan_curves(&mut self) -> Result<(), BackendError> {
        Err(refused("restablecer curvas"))
    }
    fn set_power_limit(&mut self, _kind: LimitKind, _value: u16) -> Result<(), BackendError> {
        Err(refused("límite de potencia"))
    }
    fn set_charge_limit(&mut self, _percent: u8) -> Result<(), BackendError> {
        Err(refused("límite de carga"))
    }
    fn set_keyboard_backlight(&mut self, _level: u8) -> Result<(), BackendError> {
        Err(refused("brillo del teclado"))
    }
    fn battery(&self) -> Result<BatteryStatus, BackendError> {
        self.inner.battery()
    }
    fn fans(&self) -> Result<Vec<FanReading>, BackendError> {
        self.inner.fans()
    }
    fn temperatures(&self) -> Result<Temperatures, BackendError> {
        self.inner.temperatures()
    }
    fn power(&self) -> Result<PowerReading, BackendError> {
        self.inner.power()
    }
    fn mux(&self) -> Result<MuxMode, BackendError> {
        self.inner.mux()
    }
    fn dgpu_powered(&self) -> Result<bool, BackendError> {
        self.inner.dgpu_powered()
    }
    fn set_dgpu_power(&mut self, _on: bool) -> Result<(), BackendError> {
        Err(refused("encender o apagar la dGPU"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::backend::sim::SimBackend;

    #[test]
    fn lee_del_backend_interno() {
        let ro = ReadOnlyBackend::new(SimBackend::default());
        assert_eq!(
            ro.firmware_mode().unwrap(),
            ro.inner().firmware_mode().unwrap()
        );
        assert!(ro.battery().is_ok());
        assert!(ro.fans().is_ok());
        assert!(ro.mux().is_ok());
    }

    #[test]
    fn rechaza_todas_las_escrituras() {
        let mut ro = ReadOnlyBackend::new(SimBackend::default());
        let antes = ro.firmware_mode().unwrap();
        let todas = [
            ro.set_firmware_mode(FirmwareMode::Turbo),
            ro.reset_fan_curves(),
            ro.set_fan_curve(FanId::Cpu, &[]),
            ro.set_power_limit(LimitKind::SplW, 30),
            ro.set_charge_limit(80),
            ro.set_keyboard_backlight(1),
            ro.set_dgpu_power(false),
        ];
        for r in todas {
            assert!(matches!(r, Err(BackendError::Refused(_))), "{r:?}");
        }
        assert_eq!(ro.firmware_mode().unwrap(), antes, "no ha cambiado nada");
    }
}
