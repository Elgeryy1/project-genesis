//! Arrendamiento de la RTX 5070 Laptop a una VM.
//!
//! Invariantes (docs/GPU_SWITCHING.md §3):
//! - I1. Nunca se pide `SetDgpuPower(false)` mientras la GPU está asignada o
//!   en tránsito hacia o desde una VM (Starting, Assigned, Stopping, Resetting).
//! - I2. El anfitrión no se suspende con una VM que tenga la GPU: primero se
//!   detiene la VM (una VM con un dispositivo asignado no puede suspenderse).
//! - I3. Tras parar la VM la GPU se reinicia y se comprueba antes de volver a
//!   asignarse. Si el reinicio falla queda en cuarentena: no se reasigna.
//! - I4. Recuperar la cuarentena con un ciclo de `dgpu_disable` solo se permite
//!   si los experimentos P3/P4 lo validan (`power_cycle_recovers`). Si no, hace
//!   falta reiniciar el anfitrión.
//! - I5. Solo se conecta en frío: la VM arranca con la GPU ya asignada. No hay
//!   evidencia de conexión en caliente fiable en este modelo.
//!
//! La máquina no ejecuta nada: devuelve las acciones que el orquestador debe
//! realizar y espera los eventos con el resultado.

use genesis_common::{Domain, GpuHold};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum LeaseState {
    /// `dgpu_disable=1`: fuera del bus.
    Off,
    PoweringOn,
    /// Encendida, ligada a vfio-pci y sin VM.
    Idle,
    Starting {
        vm: String,
        domain: Domain,
    },
    Assigned {
        vm: String,
        domain: Domain,
    },
    Stopping {
        vm: String,
        domain: Domain,
    },
    Resetting {
        domain: Domain,
    },
    Quarantined {
        reason: String,
    },
    PoweringOff {
        /// `true` si es el ciclo de recuperación de una cuarentena (I4).
        #[serde(default)]
        recovering: bool,
    },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Event {
    PowerOnRequested,
    PoweredOn,
    PowerOnFailed(String),
    AssignRequested {
        vm: String,
        domain: Domain,
    },
    VmStarted {
        vm: String,
    },
    VmStartFailed {
        vm: String,
    },
    StopRequested {
        vm: String,
    },
    /// Parada limpia o caída de la VM: el resultado para la GPU es el mismo.
    VmStopped {
        vm: String,
    },
    ResetOk,
    ResetFailed(String),
    PowerOffRequested,
    PoweredOff,
    /// El apagado no se hizo (p. ej., el MUX está en la dGPU o falló la escritura).
    PowerOffFailed(String),
    RecoverRequested,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "action", rename_all = "snake_case")]
pub enum Action {
    SetDgpuPower {
        on: bool,
    },
    BindVfio,
    StartVmWithGpu {
        vm: String,
    },
    StopVm {
        vm: String,
    },
    ResetAndVerify,
    /// Informar al servicio de hardware de la situación de la GPU (protege
    /// `dgpu_disable` y la cuarentena; contrato C5).
    NotifyHold {
        hold: GpuHold,
    },
    RequireHostReboot {
        reason: String,
    },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LeaseError {
    /// El evento no corresponde al estado actual.
    Invalid {
        state: &'static str,
        event: String,
    },
    Busy(String),
    NotAllowed(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SuspendCheck {
    Ready,
    /// Hay que hacer esto antes de suspender.
    Needs(Vec<Action>),
    /// Estado transitorio: reintentar.
    Retry,
    /// No se debe suspender; ofrecer apagado o hibernación del invitado.
    Blocked(String),
}

/// Quién puede recibir la RTX: un dominio, opcionalmente limitado a una VM.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Eligible {
    pub domain: Domain,
    /// `None`: cualquier VM del dominio.
    pub vm: Option<String>,
}

/// VM del perfil «Juego» de la fase 1: el Windows Personal con la RTX
/// (ADR-0004, ADR-0011, `docs/DOMAIN_MANAGER.md` §4.4).
pub const PHASE1_GAME_VM: &str = "personal-juego";

#[derive(Debug, Clone)]
pub struct LeaseConfig {
    /// Resultado de P3/P4. Desconocido hasta medirlo: `false`.
    pub power_cycle_recovers: bool,
    /// Quién puede recibir la RTX.
    pub eligible: Vec<Eligible>,
}

impl Default for LeaseConfig {
    /// Fase 1: solo el perfil «Juego» del Windows Personal, no el perfil
    /// «Personal» normal. Gaming (fase 2) y AI (abierto en `ARCHITECTURE.md`)
    /// se añaden al configurar, no por defecto.
    fn default() -> Self {
        Self {
            power_cycle_recovers: false,
            eligible: vec![Eligible {
                domain: Domain::Personal,
                vm: Some(PHASE1_GAME_VM.into()),
            }],
        }
    }
}

impl LeaseConfig {
    /// Fase 2: VM Gaming separada (condicionada a GPU-2 y a una segunda licencia).
    pub fn phase2() -> Self {
        let mut c = Self::default();
        c.eligible.push(Eligible {
            domain: Domain::Gaming,
            vm: None,
        });
        c
    }

    pub fn allows(&self, domain: Domain, vm: &str) -> bool {
        self.eligible
            .iter()
            .any(|e| e.domain == domain && e.vm.as_deref().map_or(true, |v| v == vm))
    }
}

#[derive(Debug, Clone)]
pub struct GpuLease {
    pub state: LeaseState,
    pub config: LeaseConfig,
}

impl LeaseState {
    pub fn name(&self) -> &'static str {
        match self {
            LeaseState::Off => "off",
            LeaseState::PoweringOn => "powering_on",
            LeaseState::Idle => "idle",
            LeaseState::Starting { .. } => "starting",
            LeaseState::Assigned { .. } => "assigned",
            LeaseState::Stopping { .. } => "stopping",
            LeaseState::Resetting { .. } => "resetting",
            LeaseState::Quarantined { .. } => "quarantined",
            LeaseState::PoweringOff { .. } => "powering_off",
        }
    }

    /// Estados en los que la GPU pertenece (o acaba de pertenecer) a una VM.
    pub fn is_leased(&self) -> bool {
        matches!(
            self,
            LeaseState::Starting { .. }
                | LeaseState::Assigned { .. }
                | LeaseState::Stopping { .. }
                | LeaseState::Resetting { .. }
        )
    }

    pub fn holder(&self) -> Option<Domain> {
        match self {
            LeaseState::Starting { domain, .. }
            | LeaseState::Assigned { domain, .. }
            | LeaseState::Stopping { domain, .. }
            | LeaseState::Resetting { domain } => Some(*domain),
            _ => None,
        }
    }

    /// Lo que debe saber `genesis-hwmgr` en este estado.
    pub fn hold(&self) -> GpuHold {
        match self {
            LeaseState::Quarantined { .. } => GpuHold::Quarantined,
            s => s.holder().map_or(GpuHold::Free, GpuHold::Leased),
        }
    }
}

impl GpuLease {
    pub fn new(config: LeaseConfig) -> Self {
        Self {
            state: LeaseState::Off,
            config,
        }
    }

    pub fn handle(&mut self, ev: Event) -> Result<Vec<Action>, LeaseError> {
        use Event as E;
        use LeaseState as S;
        let invalid = |s: &S, e: &Event| LeaseError::Invalid {
            state: s.name(),
            event: format!("{e:?}"),
        };
        let (next, actions) = match (&self.state, &ev) {
            (S::Off, E::PowerOnRequested) => {
                (S::PoweringOn, vec![Action::SetDgpuPower { on: true }])
            }
            (S::PoweringOn, E::PoweredOn) => (S::Idle, vec![Action::BindVfio]),
            (S::PoweringOn, E::PowerOnFailed(_)) => (S::Off, vec![]),

            (S::Idle, E::AssignRequested { vm, domain }) => {
                if !self.config.allows(*domain, vm) {
                    return Err(LeaseError::NotAllowed(format!(
                        "la VM «{vm}» del dominio {domain} no puede recibir la GPU"
                    )));
                }
                (
                    S::Starting {
                        vm: vm.clone(),
                        domain: *domain,
                    },
                    vec![
                        Action::NotifyHold {
                            hold: GpuHold::Leased(*domain),
                        },
                        Action::StartVmWithGpu { vm: vm.clone() },
                    ],
                )
            }
            (S::Off | S::PoweringOn, E::AssignRequested { .. }) => {
                return Err(LeaseError::Busy(
                    "la GPU no está encendida: enciéndela antes de asignarla".into(),
                ))
            }
            (
                S::Starting { .. } | S::Assigned { .. } | S::Stopping { .. } | S::Resetting { .. },
                E::AssignRequested { .. },
            ) => {
                return Err(LeaseError::Busy(format!(
                    "la GPU ya pertenece al dominio {}",
                    self.state.holder().unwrap()
                )))
            }
            (S::Quarantined { reason }, E::AssignRequested { .. }) => {
                return Err(LeaseError::Busy(format!("GPU en cuarentena: {reason}")))
            }

            (S::Starting { vm, domain }, E::VmStarted { vm: v }) if v == vm => (
                S::Assigned {
                    vm: vm.clone(),
                    domain: *domain,
                },
                vec![],
            ),
            (S::Starting { vm, domain }, E::VmStartFailed { vm: v } | E::VmStopped { vm: v })
                if v == vm =>
            {
                (
                    S::Resetting { domain: *domain },
                    vec![Action::ResetAndVerify],
                )
            }
            (S::Assigned { vm, domain }, E::StopRequested { vm: v }) if v == vm => (
                S::Stopping {
                    vm: vm.clone(),
                    domain: *domain,
                },
                vec![Action::StopVm { vm: vm.clone() }],
            ),
            (S::Assigned { vm, domain } | S::Stopping { vm, domain }, E::VmStopped { vm: v })
                if v == vm =>
            {
                (
                    S::Resetting { domain: *domain },
                    vec![Action::ResetAndVerify],
                )
            }
            (S::Resetting { .. }, E::ResetOk) => (
                S::Idle,
                vec![Action::NotifyHold {
                    hold: GpuHold::Free,
                }],
            ),
            (S::Resetting { .. }, E::ResetFailed(r)) => (
                S::Quarantined { reason: r.clone() },
                // I4: el servicio de hardware tampoco puede encenderla ni apagarla.
                vec![Action::NotifyHold {
                    hold: GpuHold::Quarantined,
                }],
            ),

            (S::Idle, E::PowerOffRequested) => (
                S::PoweringOff { recovering: false },
                vec![Action::SetDgpuPower { on: false }],
            ),
            (S::Off, E::PowerOffRequested) => (S::Off, vec![]),
            (s, E::PowerOffRequested) if s.is_leased() => {
                return Err(LeaseError::Busy(format!(
                    "la GPU pertenece al dominio {}: detén la VM antes",
                    s.holder().unwrap()
                )))
            }
            (S::PoweringOff { .. }, E::PoweredOff) => (S::Off, vec![]),
            // Sigue encendida: vuelve a donde estaba. Si era la recuperación de
            // una cuarentena, la cuarentena continúa y se informa de nuevo.
            (S::PoweringOff { recovering: false }, E::PowerOffFailed(_)) => (S::Idle, vec![]),
            (S::PoweringOff { recovering: true }, E::PowerOffFailed(r)) => (
                S::Quarantined {
                    reason: format!("el ciclo de recuperación no pudo apagar la GPU: {r}"),
                },
                vec![Action::NotifyHold {
                    hold: GpuHold::Quarantined,
                }],
            ),
            // Cambios hechos por `genesis-hwmgr` (Eco, Standard, Optimized) mientras
            // la GPU estaba libre: el orquestador los observa y se resincroniza.
            (S::Idle, E::PoweredOff) => (S::Off, vec![]),
            (S::Off, E::PoweredOn) => (S::Idle, vec![Action::BindVfio]),

            (S::Quarantined { reason }, E::RecoverRequested) => {
                if self.config.power_cycle_recovers {
                    (
                        S::PoweringOff { recovering: true },
                        vec![
                            Action::NotifyHold {
                                hold: GpuHold::Free,
                            },
                            Action::SetDgpuPower { on: false },
                        ],
                    )
                } else {
                    let reason = format!(
                        "la GPU no se recuperó tras el reinicio ({reason}); reinicia el equipo"
                    );
                    (
                        S::Quarantined {
                            reason: reason.clone(),
                        },
                        vec![Action::RequireHostReboot { reason }],
                    )
                }
            }
            (s, e) => return Err(invalid(s, e)),
        };
        debug_assert!(
            !(self.state.is_leased() && actions.contains(&Action::SetDgpuPower { on: false })),
            "I1 violada"
        );
        self.state = next;
        Ok(actions)
    }

    /// Qué hace falta antes de suspender el anfitrión.
    pub fn suspend_check(&self) -> SuspendCheck {
        match &self.state {
            LeaseState::Off => SuspendCheck::Ready,
            // Ligada a vfio-pci sin uso: se apaga antes; es lo que además ahorra batería.
            LeaseState::Idle => SuspendCheck::Needs(vec![Action::SetDgpuPower { on: false }]),
            LeaseState::Assigned { vm, .. } => {
                SuspendCheck::Needs(vec![Action::StopVm { vm: vm.clone() }])
            }
            LeaseState::Starting { .. }
            | LeaseState::Stopping { .. }
            | LeaseState::Resetting { .. }
            | LeaseState::PoweringOn
            | LeaseState::PoweringOff { .. } => SuspendCheck::Retry,
            LeaseState::Quarantined { reason } => SuspendCheck::Blocked(format!(
                "GPU en cuarentena ({reason}): apaga el equipo en lugar de suspender"
            )),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn vm() -> String {
        PHASE1_GAME_VM.into()
    }

    fn up(l: &mut GpuLease) {
        l.handle(Event::PowerOnRequested).unwrap();
        l.handle(Event::PoweredOn).unwrap();
    }

    #[test]
    fn happy_path() {
        let mut l = GpuLease::new(LeaseConfig::default());
        up(&mut l);
        let a = l
            .handle(Event::AssignRequested {
                vm: vm(),
                domain: Domain::Personal,
            })
            .unwrap();
        assert_eq!(
            a[0],
            Action::NotifyHold {
                hold: GpuHold::Leased(Domain::Personal)
            }
        );
        l.handle(Event::VmStarted { vm: vm() }).unwrap();
        assert_eq!(
            l.suspend_check(),
            SuspendCheck::Needs(vec![Action::StopVm { vm: vm() }])
        );
        l.handle(Event::StopRequested { vm: vm() }).unwrap();
        l.handle(Event::VmStopped { vm: vm() }).unwrap();
        assert_eq!(
            l.handle(Event::ResetOk).unwrap(),
            vec![Action::NotifyHold {
                hold: GpuHold::Free
            }]
        );
        l.handle(Event::PowerOffRequested).unwrap();
        l.handle(Event::PoweredOff).unwrap();
        assert_eq!(l.state, LeaseState::Off);
        assert_eq!(l.suspend_check(), SuspendCheck::Ready);
    }

    #[test]
    fn power_off_refused_while_leased() {
        let mut l = GpuLease::new(LeaseConfig::default());
        up(&mut l);
        l.handle(Event::AssignRequested {
            vm: vm(),
            domain: Domain::Personal,
        })
        .unwrap();
        assert!(matches!(
            l.handle(Event::PowerOffRequested),
            Err(LeaseError::Busy(_))
        ));
        l.handle(Event::VmStarted { vm: vm() }).unwrap();
        assert!(matches!(
            l.handle(Event::PowerOffRequested),
            Err(LeaseError::Busy(_))
        ));
    }

    #[test]
    fn only_eligible_domains_and_no_double_lease() {
        let mut l = GpuLease::new(LeaseConfig::default());
        up(&mut l);
        assert!(matches!(
            l.handle(Event::AssignRequested {
                vm: "v".into(),
                domain: Domain::Disposable
            }),
            Err(LeaseError::NotAllowed(_))
        ));
        l.handle(Event::AssignRequested {
            vm: vm(),
            domain: Domain::Personal,
        })
        .unwrap();
        assert!(matches!(
            l.handle(Event::AssignRequested {
                vm: "ai".into(),
                domain: Domain::Ai
            }),
            Err(LeaseError::Busy(_))
        ));
        // Eventos de otra VM no mueven la máquina.
        assert!(matches!(
            l.handle(Event::VmStarted { vm: "otra".into() }),
            Err(LeaseError::Invalid { .. })
        ));
    }

    #[test]
    fn phase1_only_the_game_profile_gets_the_gpu() {
        let mut l = GpuLease::new(LeaseConfig::default());
        up(&mut l);
        for (vm, domain) in [
            ("personal", Domain::Personal),
            ("gaming-1", Domain::Gaming),
            ("ai-1", Domain::Ai),
            (PHASE1_GAME_VM, Domain::Work),
        ] {
            assert!(
                matches!(
                    l.handle(Event::AssignRequested {
                        vm: vm.into(),
                        domain
                    }),
                    Err(LeaseError::NotAllowed(_))
                ),
                "{vm} {domain}"
            );
        }
        let mut l2 = GpuLease::new(LeaseConfig::phase2());
        up(&mut l2);
        l2.handle(Event::AssignRequested {
            vm: "gaming-1".into(),
            domain: Domain::Gaming,
        })
        .unwrap();
    }

    #[test]
    fn quarantine_is_reported_and_external_power_changes_resync() {
        let mut l = GpuLease::new(LeaseConfig::default());
        // Standard pedido a genesis-hwmgr: la GPU aparece sin pasar por PowerOnRequested.
        assert_eq!(l.handle(Event::PoweredOn).unwrap(), vec![Action::BindVfio]);
        assert_eq!(l.state, LeaseState::Idle);
        // Eco pedido a genesis-hwmgr con la GPU libre.
        l.handle(Event::PoweredOff).unwrap();
        assert_eq!(l.state, LeaseState::Off);
        up(&mut l);
        l.handle(Event::AssignRequested {
            vm: vm(),
            domain: Domain::Personal,
        })
        .unwrap();
        l.handle(Event::VmStopped { vm: vm() }).unwrap();
        assert_eq!(
            l.handle(Event::ResetFailed("x".into())).unwrap(),
            vec![Action::NotifyHold {
                hold: GpuHold::Quarantined
            }]
        );
        assert_eq!(l.state.hold(), GpuHold::Quarantined);
    }

    #[test]
    fn failed_power_off_does_not_get_stuck() {
        let mut l = GpuLease::new(LeaseConfig::default());
        up(&mut l);
        l.handle(Event::PowerOffRequested).unwrap();
        assert_eq!(l.suspend_check(), SuspendCheck::Retry);
        l.handle(Event::PowerOffFailed("MUX en la dGPU".into()))
            .unwrap();
        assert_eq!(l.state, LeaseState::Idle);
        l.handle(Event::AssignRequested {
            vm: vm(),
            domain: Domain::Personal,
        })
        .unwrap();

        let mut l2 = GpuLease::new(LeaseConfig {
            power_cycle_recovers: true,
            ..Default::default()
        });
        l2.state = LeaseState::Quarantined { reason: "x".into() };
        l2.handle(Event::RecoverRequested).unwrap();
        assert_eq!(
            l2.handle(Event::PowerOffFailed("E/S".into())).unwrap(),
            vec![Action::NotifyHold {
                hold: GpuHold::Quarantined
            }]
        );
        assert!(matches!(l2.state, LeaseState::Quarantined { .. }));
    }

    #[test]
    fn crash_and_failed_reset_quarantine() {
        let mut l = GpuLease::new(LeaseConfig::default());
        up(&mut l);
        l.handle(Event::AssignRequested {
            vm: vm(),
            domain: Domain::Personal,
        })
        .unwrap();
        l.handle(Event::VmStarted { vm: vm() }).unwrap();
        l.handle(Event::VmStopped { vm: vm() }).unwrap(); // caída
        l.handle(Event::ResetFailed("FLR sin respuesta".into()))
            .unwrap();
        assert!(matches!(l.state, LeaseState::Quarantined { .. }));
        assert!(matches!(
            l.handle(Event::AssignRequested {
                vm: vm(),
                domain: Domain::Personal
            }),
            Err(LeaseError::Busy(_))
        ));
        assert!(matches!(l.suspend_check(), SuspendCheck::Blocked(_)));
        let a = l.handle(Event::RecoverRequested).unwrap();
        assert!(
            matches!(a[0], Action::RequireHostReboot { .. }),
            "sin validar P3/P4 no se intenta el ciclo"
        );
        assert!(matches!(l.state, LeaseState::Quarantined { .. }));

        let mut l2 = GpuLease::new(LeaseConfig {
            power_cycle_recovers: true,
            ..Default::default()
        });
        l2.state = LeaseState::Quarantined { reason: "x".into() };
        assert_eq!(
            l2.handle(Event::RecoverRequested).unwrap(),
            vec![
                Action::NotifyHold {
                    hold: GpuHold::Free
                },
                Action::SetDgpuPower { on: false }
            ]
        );
    }

    /// Recorrido pseudoaleatorio: ninguna secuencia de eventos produce un
    /// apagado mientras la GPU está arrendada, y el titular informado al
    /// servicio de hardware coincide siempre con el del estado.
    #[test]
    fn invariants_hold_under_random_events() {
        let mut seed: u64 = 0x5eed;
        let mut rnd = |n: u64| {
            seed = seed
                .wrapping_mul(6364136223846793005)
                .wrapping_add(1442695040888963407);
            (seed >> 33) % n
        };
        for _ in 0..200 {
            let mut l = GpuLease::new(LeaseConfig {
                power_cycle_recovers: rnd(2) == 0,
                ..LeaseConfig::phase2()
            });
            let mut notified = GpuHold::Free;
            for _ in 0..60 {
                let v = if rnd(4) == 0 {
                    "otra".to_string()
                } else {
                    vm()
                };
                let ev = match rnd(14) {
                    0 => Event::PowerOnRequested,
                    1 => Event::PoweredOn,
                    2 => Event::PowerOnFailed("x".into()),
                    3 => Event::AssignRequested {
                        vm: v,
                        domain: if rnd(2) == 0 {
                            Domain::Personal
                        } else {
                            Domain::Gaming
                        },
                    },
                    4 => Event::VmStarted { vm: v },
                    5 => Event::VmStartFailed { vm: v },
                    6 => Event::StopRequested { vm: v },
                    7 => Event::VmStopped { vm: v },
                    8 => Event::ResetOk,
                    9 => Event::ResetFailed("x".into()),
                    10 => Event::PowerOffRequested,
                    11 => Event::PoweredOff,
                    12 => Event::PowerOffFailed("x".into()),
                    _ => Event::RecoverRequested,
                };
                let was_leased = l.state.is_leased();
                if let Ok(actions) = l.handle(ev) {
                    if was_leased {
                        assert!(!actions.contains(&Action::SetDgpuPower { on: false }), "I1");
                    }
                    for a in actions {
                        if let Action::NotifyHold { hold } = a {
                            notified = hold;
                        }
                    }
                }
                assert_eq!(
                    notified,
                    l.state.hold(),
                    "situación desincronizada en {:?}",
                    l.state
                );
            }
        }
    }
}
