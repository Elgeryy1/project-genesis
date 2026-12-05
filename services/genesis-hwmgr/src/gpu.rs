//! Coordinación de los modos de GPU (Eco/Standard/Optimized/Ultimate).
//!
//! El servicio de hardware no sabe qué VM tiene la RTX: eso lo decide el
//! orquestador (`genesis-core`, máquina de arrendamiento). Aquí solo se aplica
//! la regla que protege el hardware: el encendido de la dGPU solo cambia aquí
//! cuando el orquestador la declara libre ([`GpuHold::Free`]). Con la GPU
//! arrendada o en cuarentena no se escribe `dgpu_disable` en ningún sentido
//! (I1 e I4 de `genesis-core::gpu_lease`), y nunca se apaga si gobierna el
//! panel. El orquestador informa con [`GpuCoordinator::set_hold`] (contrato C5).
//!
//! Ultimate (MUX hacia la dGPU) es un perfil de arranque: aquí se registra la
//! petición y no se escribe nada (docs/GPU_SWITCHING.md).

use crate::backend::{BackendError, HardwareBackend, MuxMode};
use crate::protocol::{ApiError, ErrorCode};
use genesis_common::{Domain, GpuHold, GpuMode, Principal};
use serde::Serialize;
use std::collections::VecDeque;

/// Tiempo que la corriente alterna debe mantenerse estable antes de que
/// Optimized cambie de modo (histéresis contra conexiones intermitentes).
pub const AC_SETTLE_MS: u64 = 5_000;

/// Tiempo máximo para que la dGPU aparezca tras encenderla.
pub const POWER_ON_TIMEOUT_MS: u64 = 10_000;

const MAX_TRANSITIONS: usize = 32;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum TransitionState {
    Pending,
    Done,
    Failed,
    /// Ultimate: espera a que el usuario reinicie en el perfil Consola.
    AwaitingReboot,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Transition {
    pub transition_id: String,
    pub target: GpuMode,
    pub state: TransitionState,
    pub requested_by: Domain,
    pub started_ms: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct GpuStateView {
    /// Modo elegido por el usuario.
    pub mode: GpuMode,
    /// Estado físico medido.
    pub dgpu_powered: bool,
    pub mux: MuxMode,
    /// Dominio que tiene la RTX arrendada, si alguno.
    pub leased_to: Option<Domain>,
    pub pending_transition: Option<String>,
    pub ultimate_requested: bool,
}

pub struct GpuCoordinator {
    mode: GpuMode,
    hold: GpuHold,
    transitions: VecDeque<Transition>,
    next_id: u64,
    ultimate_requested: bool,
    ac_seen: Option<(bool, u64)>,
}

impl Default for GpuCoordinator {
    fn default() -> Self {
        Self::new(GpuMode::Eco)
    }
}

fn backend_err(e: BackendError) -> ApiError {
    match e {
        BackendError::Unsupported(m) => ApiError::new(ErrorCode::UnsupportedOnModel, m),
        BackendError::NotAvailable(m) => ApiError::new(ErrorCode::NotAvailable, m),
        BackendError::Refused(m) => ApiError::new(ErrorCode::NotAvailable, m),
        BackendError::Io(m) => ApiError::new(ErrorCode::BackendFailure, m),
    }
}

impl GpuCoordinator {
    pub fn new(mode: GpuMode) -> Self {
        Self {
            mode,
            hold: GpuHold::Free,
            transitions: VecDeque::new(),
            next_id: 1,
            ultimate_requested: false,
            ac_seen: None,
        }
    }

    pub fn mode(&self) -> GpuMode {
        self.mode
    }

    /// Lo llama el orquestador en cada cambio de su máquina de arrendamiento.
    pub fn set_hold(&mut self, hold: GpuHold) {
        self.hold = hold;
    }

    pub fn hold(&self) -> GpuHold {
        self.hold
    }

    fn leased_to(&self) -> Option<Domain> {
        match self.hold {
            GpuHold::Leased(d) => Some(d),
            _ => None,
        }
    }

    /// Error si el orquestador no ha soltado la GPU.
    fn check_free(&self) -> Result<(), ApiError> {
        match self.hold {
            GpuHold::Free => Ok(()),
            GpuHold::Leased(d) => Err(ApiError::new(
                ErrorCode::Busy,
                format!("la RTX está asignada al dominio {d}; ciérralo antes de cambiarla"),
            )),
            GpuHold::Quarantined => Err(ApiError::new(
                ErrorCode::NotAvailable,
                "la RTX está en cuarentena tras un reinicio fallido; hay que reiniciar el equipo",
            )),
        }
    }

    pub fn view(&self, b: &dyn HardwareBackend) -> Result<GpuStateView, ApiError> {
        Ok(GpuStateView {
            mode: self.mode,
            dgpu_powered: b.dgpu_powered().map_err(backend_err)?,
            mux: b.mux().map_err(backend_err)?,
            leased_to: self.leased_to(),
            pending_transition: self
                .transitions
                .iter()
                .rev()
                .find(|t| t.state == TransitionState::Pending)
                .map(|t| t.transition_id.clone()),
            ultimate_requested: self.ultimate_requested,
        })
    }

    pub fn get(&self, id: &str) -> Option<&Transition> {
        self.transitions.iter().find(|t| t.transition_id == id)
    }

    fn push(&mut self, mut t: Transition) -> Transition {
        t.transition_id = format!("gpu-{}", self.next_id);
        self.next_id += 1;
        self.transitions.push_back(t.clone());
        while self.transitions.len() > MAX_TRANSITIONS {
            self.transitions.pop_front();
        }
        t
    }

    fn set_state(&mut self, id: &str, state: TransitionState, detail: Option<String>) {
        if let Some(t) = self.transitions.iter_mut().find(|t| t.transition_id == id) {
            t.state = state;
            t.detail = detail;
        }
    }

    /// Apaga la dGPU si es seguro. Es la única ruta que escribe `dgpu_disable=1`.
    fn power_off(&self, b: &mut dyn HardwareBackend) -> Result<(), ApiError> {
        self.check_free()?;
        if b.mux().map_err(backend_err)? == MuxMode::Dgpu {
            return Err(ApiError::new(
                ErrorCode::NotAvailable,
                "el MUX está en la dGPU (perfil Consola)",
            ));
        }
        if b.dgpu_powered().map_err(backend_err)? {
            b.set_dgpu_power(false).map_err(backend_err)?;
        }
        Ok(())
    }

    fn power_on(&self, b: &mut dyn HardwareBackend) -> Result<bool, ApiError> {
        if b.dgpu_powered().map_err(backend_err)? {
            return Ok(true);
        }
        self.check_free()?;
        b.set_dgpu_power(true).map_err(backend_err)?;
        Ok(false)
    }

    pub fn request(
        &mut self,
        b: &mut dyn HardwareBackend,
        who: &Principal,
        target: GpuMode,
        now_ms: u64,
    ) -> Result<Transition, ApiError> {
        if self
            .transitions
            .iter()
            .any(|t| t.state == TransitionState::Pending)
        {
            return Err(
                ApiError::new(ErrorCode::Busy, "ya hay una transición de GPU en curso")
                    .retry_after(1_000),
            );
        }
        let base = Transition {
            transition_id: String::new(),
            target,
            state: TransitionState::Pending,
            requested_by: who.domain,
            started_ms: now_ms,
            detail: None,
        };
        match target {
            GpuMode::Eco => {
                self.power_off(b)?;
                self.mode = GpuMode::Eco;
                self.ultimate_requested = false;
                Ok(self.push(Transition {
                    state: TransitionState::Done,
                    ..base
                }))
            }
            GpuMode::Standard => {
                let already = self.power_on(b)?;
                self.mode = GpuMode::Standard;
                self.ultimate_requested = false;
                let state = if already {
                    TransitionState::Done
                } else {
                    TransitionState::Pending
                };
                Ok(self.push(Transition { state, ..base }))
            }
            GpuMode::Optimized => {
                self.mode = GpuMode::Optimized;
                self.ultimate_requested = false;
                self.ac_seen = None;
                // El primer tick aplica el modo que corresponda a la alimentación actual.
                Ok(self.push(Transition {
                    state: TransitionState::Done,
                    ..base
                }))
            }
            GpuMode::Ultimate => {
                self.ultimate_requested = true;
                Ok(self.push(Transition {
                    state: TransitionState::AwaitingReboot,
                    detail: Some(
                        "Ultimate es el perfil de arranque Consola: reinicia y elígelo".into(),
                    ),
                    ..base
                }))
            }
        }
    }

    /// Avance periódico: completa encendidos y aplica Optimized con histéresis.
    /// Devuelve mensajes para la auditoría.
    pub fn tick(
        &mut self,
        b: &mut dyn HardwareBackend,
        ac_online: bool,
        now_ms: u64,
    ) -> Vec<String> {
        let mut log = Vec::new();
        let pending: Vec<(String, u64)> = self
            .transitions
            .iter()
            .filter(|t| t.state == TransitionState::Pending)
            .map(|t| (t.transition_id.clone(), t.started_ms))
            .collect();
        for (id, started) in pending {
            match b.dgpu_powered() {
                Ok(true) => {
                    self.set_state(&id, TransitionState::Done, None);
                    log.push(format!("{id}: dGPU encendida"));
                }
                _ if now_ms.saturating_sub(started) > POWER_ON_TIMEOUT_MS => {
                    self.set_state(
                        &id,
                        TransitionState::Failed,
                        Some("la dGPU no apareció a tiempo".into()),
                    );
                    log.push(format!("{id}: tiempo agotado al encender la dGPU"));
                }
                _ => {}
            }
        }

        if self.mode == GpuMode::Optimized {
            let act = match self.ac_seen {
                // Primera observación tras elegir Optimized: se aplica ya.
                None => {
                    self.ac_seen = Some((ac_online, now_ms));
                    true
                }
                // La alimentación acaba de cambiar: empieza la histéresis.
                Some((prev, _)) if prev != ac_online => {
                    self.ac_seen = Some((ac_online, now_ms));
                    false
                }
                Some((_, since)) => now_ms.saturating_sub(since) >= AC_SETTLE_MS,
            };
            // Con la GPU retenida por el orquestador no se intenta nada: se
            // aplicará en el primer tick después de que la suelte.
            let act = act && self.hold == GpuHold::Free;
            if act {
                let powered = b.dgpu_powered().unwrap_or(true);
                if ac_online && !powered {
                    match self.power_on(b) {
                        Ok(_) => log.push("Optimized: cargador conectado, dGPU encendida".into()),
                        Err(e) => {
                            log.push(format!("Optimized: no se pudo encender: {}", e.message))
                        }
                    }
                } else if !ac_online && powered {
                    match self.power_off(b) {
                        Ok(()) => log.push("Optimized: con batería, dGPU apagada".into()),
                        // Arrendada: se queda encendida; se reintenta en el siguiente tick.
                        Err(e) => {
                            log.push(format!("Optimized: se mantiene encendida: {}", e.message))
                        }
                    }
                }
            }
        }
        log
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::backend::sim::SimBackend;

    fn who() -> Principal {
        Principal::new(Domain::Personal, "p", 1)
    }

    #[test]
    fn eco_is_refused_while_leased_and_with_mux_on_dgpu() {
        let mut b = SimBackend {
            dgpu_on: true,
            ..Default::default()
        };
        let mut g = GpuCoordinator::new(GpuMode::Standard);
        g.set_hold(GpuHold::Leased(Domain::Gaming));
        let e = g.request(&mut b, &who(), GpuMode::Eco, 0).unwrap_err();
        assert_eq!(e.code, ErrorCode::Busy);
        assert!(b.dgpu_on, "no se apaga una GPU asignada");
        assert!(b.writes.is_empty());

        g.set_hold(GpuHold::Free);
        b.mux = MuxMode::Dgpu;
        assert_eq!(
            g.request(&mut b, &who(), GpuMode::Eco, 0).unwrap_err().code,
            ErrorCode::NotAvailable
        );
        b.mux = MuxMode::Hybrid;
        let t = g.request(&mut b, &who(), GpuMode::Eco, 0).unwrap();
        assert_eq!(t.state, TransitionState::Done);
        assert!(!b.dgpu_on);
    }

    #[test]
    fn standard_completes_on_tick() {
        let mut b = SimBackend::default();
        let mut g = GpuCoordinator::default();
        let t = g.request(&mut b, &who(), GpuMode::Standard, 0).unwrap();
        // El simulador enciende al instante, pero el encendido se confirma en el tick.
        assert_eq!(t.state, TransitionState::Pending);
        assert_eq!(
            g.request(&mut b, &who(), GpuMode::Eco, 10)
                .unwrap_err()
                .code,
            ErrorCode::Busy
        );
        g.tick(&mut b, true, 100);
        assert_eq!(
            g.get(&t.transition_id).unwrap().state,
            TransitionState::Done
        );
    }

    #[test]
    fn standard_times_out_if_the_gpu_never_appears() {
        let mut b = SimBackend::default();
        let mut g = GpuCoordinator::default();
        let t = g.request(&mut b, &who(), GpuMode::Standard, 0).unwrap();
        b.dgpu_on = false; // el dispositivo no aparece
        g.tick(&mut b, true, POWER_ON_TIMEOUT_MS + 1);
        assert_eq!(
            g.get(&t.transition_id).unwrap().state,
            TransitionState::Failed
        );
    }

    #[test]
    fn optimized_follows_power_with_hysteresis_and_respects_lease() {
        let mut b = SimBackend::default();
        let mut g = GpuCoordinator::default();
        g.request(&mut b, &who(), GpuMode::Optimized, 0).unwrap();
        g.tick(&mut b, true, 0);
        assert!(b.dgpu_on, "primer tick con cargador: encendida");
        // Se desconecta el cargador: no se apaga hasta que pase la histéresis.
        g.tick(&mut b, false, 1_000);
        g.tick(&mut b, false, 3_000);
        assert!(b.dgpu_on);
        g.tick(&mut b, false, 1_000 + AC_SETTLE_MS);
        assert!(!b.dgpu_on);
        // Con la RTX arrendada no se apaga aunque haya batería.
        g.tick(&mut b, true, 20_000);
        g.tick(&mut b, true, 20_000 + AC_SETTLE_MS);
        assert!(b.dgpu_on);
        g.set_hold(GpuHold::Leased(Domain::Gaming));
        g.tick(&mut b, false, 40_000);
        g.tick(&mut b, false, 40_000 + AC_SETTLE_MS);
        assert!(b.dgpu_on);
    }

    #[test]
    fn quarantine_blocks_power_changes_in_both_directions() {
        // Apagada y en cuarentena: ni Standard ni Optimized con cargador la encienden.
        let mut b = SimBackend::default();
        let mut g = GpuCoordinator::default();
        g.set_hold(GpuHold::Quarantined);
        assert_eq!(
            g.request(&mut b, &who(), GpuMode::Standard, 0)
                .unwrap_err()
                .code,
            ErrorCode::NotAvailable
        );
        g.request(&mut b, &who(), GpuMode::Optimized, 0).unwrap();
        g.tick(&mut b, true, 0);
        g.tick(&mut b, true, AC_SETTLE_MS);
        assert!(!b.dgpu_on);
        assert!(b.writes.is_empty(), "ninguna escritura en cuarentena");
        // Encendida y en cuarentena: tampoco se apaga (sería el ciclo que prohíbe I4).
        let mut b = SimBackend {
            dgpu_on: true,
            ..Default::default()
        };
        assert_eq!(
            g.request(&mut b, &who(), GpuMode::Eco, 0).unwrap_err().code,
            ErrorCode::NotAvailable
        );
        g.tick(&mut b, false, 100_000);
        g.tick(&mut b, false, 100_000 + AC_SETTLE_MS);
        assert!(b.dgpu_on);
        assert!(b.writes.is_empty());
    }

    #[test]
    fn ultimate_writes_nothing() {
        let mut b = SimBackend::default();
        let mut g = GpuCoordinator::default();
        let t = g.request(&mut b, &who(), GpuMode::Ultimate, 0).unwrap();
        assert_eq!(t.state, TransitionState::AwaitingReboot);
        assert!(b.writes.is_empty());
        assert!(g.view(&b).unwrap().ultimate_requested);
    }
}
