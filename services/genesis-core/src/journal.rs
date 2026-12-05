//! Diario de intenciones. Antes de cada operación con varios pasos (arrancar
//! la VM de juego con la GPU, cambiar de modo, suspender) se anota la
//! intención; al terminar, el cierre. Si el anfitrión cae a mitad, al arrancar
//! se concilia: cada transacción abierta se deshace o se completa según su tipo.
//!
//! Formato: una línea JSON por entrada, de solo añadir. Una última línea
//! truncada (caída durante la escritura) se ignora; cualquier otra línea
//! ilegible es un error, porque significa corrupción y no una caída.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum TxKind {
    StartGamingVm {
        vm: String,
    },
    StopGamingVm {
        vm: String,
    },
    GpuPowerOff,
    GpuPowerOn,
    HostSuspend,
    /// Fase 1: reescribir la definición del Windows con otro perfil («Personal» ↔ «Juego»).
    SwitchProfile {
        vm: String,
        to: String,
    },
    StartDomain {
        vm: String,
    },
    StopDomain {
        vm: String,
    },
    /// Borrar un desechable y su disco temporal.
    DestroyEphemeral {
        vm: String,
    },
    /// Volver a una instantánea o imagen (`RECOVERY.md`).
    RestoreDomain {
        vm: String,
        snapshot: String,
    },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "entry", rename_all = "snake_case")]
pub enum Entry {
    Begin { tx: u64, at_ms: u64, op: TxKind },
    Step { tx: u64, step: String },
    Commit { tx: u64 },
    Abort { tx: u64, reason: String },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OpenTx {
    pub tx: u64,
    pub op: TxKind,
    pub steps: Vec<String>,
}

/// Qué hacer con una transacción que quedó abierta.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Repair {
    /// Detener la VM si sigue viva, reiniciar y verificar la GPU, liberar el arriendo.
    StopVmAndResetGpu { vm: String },
    /// Leer el estado físico de la dGPU y ajustar el estado guardado a lo medido.
    MeasureGpuPower,
    /// Nada que deshacer: el sistema ya arrancó de nuevo.
    Nothing,
    /// Detener la VM si sigue viva y dejarla apagada; no se arranca sola.
    StopVm { vm: String },
    /// La definición pudo quedar a medias: se vuelve a escribir la del perfil
    /// «Personal» (el que no lleva la RTX) y la VM queda apagada.
    RewritePersonalProfile { vm: String },
    /// Terminar de borrar el desechable (VM y disco temporal).
    FinishDestroy { vm: String },
    /// No se repite sola: se avisa al usuario en el Centro de seguridad.
    AskUser { reason: String },
}

#[derive(Debug, PartialEq, Eq)]
pub struct JournalError(pub String);

pub fn encode(e: &Entry) -> String {
    serde_json::to_string(e).expect("entrada serializable")
}

pub fn parse(text: &str) -> Result<Vec<Entry>, JournalError> {
    let lines: Vec<&str> = text.split('\n').collect();
    let mut out = Vec::new();
    for (i, line) in lines.iter().enumerate() {
        if line.trim().is_empty() {
            continue;
        }
        match serde_json::from_str::<Entry>(line) {
            Ok(e) => out.push(e),
            // Solo la última línea, sin salto final, puede estar a medias.
            Err(_) if i == lines.len() - 1 => break,
            Err(e) => return Err(JournalError(format!("línea {} ilegible: {e}", i + 1))),
        }
    }
    Ok(out)
}

pub fn open_transactions(entries: &[Entry]) -> Vec<OpenTx> {
    let mut open: BTreeMap<u64, OpenTx> = BTreeMap::new();
    for e in entries {
        match e {
            Entry::Begin { tx, op, .. } => {
                open.insert(
                    *tx,
                    OpenTx {
                        tx: *tx,
                        op: op.clone(),
                        steps: vec![],
                    },
                );
            }
            Entry::Step { tx, step } => {
                if let Some(t) = open.get_mut(tx) {
                    t.steps.push(step.clone());
                }
            }
            Entry::Commit { tx } | Entry::Abort { tx, .. } => {
                open.remove(tx);
            }
        }
    }
    open.into_values().collect()
}

pub fn repair(t: &OpenTx) -> Repair {
    match &t.op {
        // Una VM de juego a medio arrancar o parar: la GPU puede haber quedado en
        // cualquier estado. Se detiene lo que quede y se verifica la GPU.
        TxKind::StartGamingVm { vm } | TxKind::StopGamingVm { vm } => {
            Repair::StopVmAndResetGpu { vm: vm.clone() }
        }
        TxKind::GpuPowerOff | TxKind::GpuPowerOn => Repair::MeasureGpuPower,
        TxKind::HostSuspend => Repair::Nothing,
        TxKind::SwitchProfile { vm, .. } => Repair::RewritePersonalProfile { vm: vm.clone() },
        TxKind::StartDomain { vm } | TxKind::StopDomain { vm } => Repair::StopVm { vm: vm.clone() },
        // Borrar es idempotente: se termina lo empezado.
        TxKind::DestroyEphemeral { vm } => Repair::FinishDestroy { vm: vm.clone() },
        // Una restauración a medias puede dejar el disco en un estado mixto.
        TxKind::RestoreDomain { vm, snapshot } => Repair::AskUser {
            reason: format!("la restauración de «{vm}» a «{snapshot}» se interrumpió; repítela"),
        },
    }
}

pub fn next_tx(entries: &[Entry]) -> u64 {
    entries
        .iter()
        .map(|e| match e {
            Entry::Begin { tx, .. }
            | Entry::Step { tx, .. }
            | Entry::Commit { tx }
            | Entry::Abort { tx, .. } => *tx,
        })
        .max()
        .map_or(1, |m| m + 1)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn journal(entries: &[Entry]) -> String {
        entries.iter().map(|e| encode(e) + "\n").collect()
    }

    #[test]
    fn every_kind_has_a_safe_repair() {
        let vm = || "personal".to_string();
        let cases = [
            (
                TxKind::SwitchProfile {
                    vm: vm(),
                    to: "juego".into(),
                },
                Repair::RewritePersonalProfile { vm: vm() },
            ),
            (
                TxKind::StartDomain { vm: vm() },
                Repair::StopVm { vm: vm() },
            ),
            (TxKind::StopDomain { vm: vm() }, Repair::StopVm { vm: vm() }),
            (
                TxKind::DestroyEphemeral { vm: vm() },
                Repair::FinishDestroy { vm: vm() },
            ),
        ];
        for (op, want) in cases {
            let t = OpenTx {
                tx: 1,
                op,
                steps: vec![],
            };
            assert_eq!(repair(&t), want);
        }
        let t = OpenTx {
            tx: 2,
            op: TxKind::RestoreDomain {
                vm: vm(),
                snapshot: "s1".into(),
            },
            steps: vec![],
        };
        assert!(matches!(repair(&t), Repair::AskUser { .. }));
    }

    #[test]
    fn crash_mid_start_is_repaired() {
        let vm = "gaming-1".to_string();
        let mut text = journal(&[
            Entry::Begin {
                tx: 1,
                at_ms: 0,
                op: TxKind::GpuPowerOn,
            },
            Entry::Commit { tx: 1 },
            Entry::Begin {
                tx: 2,
                at_ms: 5,
                op: TxKind::StartGamingVm { vm: vm.clone() },
            },
            Entry::Step {
                tx: 2,
                step: "vfio_bound".into(),
            },
        ]);
        text.push_str("{\"entry\":\"step\",\"tx\":2,\"st"); // caída escribiendo
        let entries = parse(&text).unwrap();
        let open = open_transactions(&entries);
        assert_eq!(open.len(), 1);
        assert_eq!(open[0].steps, vec!["vfio_bound"]);
        assert_eq!(repair(&open[0]), Repair::StopVmAndResetGpu { vm });
        assert_eq!(next_tx(&entries), 3);
    }

    #[test]
    fn corruption_in_the_middle_is_an_error() {
        let text = format!(
            "{}\nbasura\n{}\n",
            encode(&Entry::Commit { tx: 1 }),
            encode(&Entry::Commit { tx: 2 })
        );
        assert!(parse(&text).is_err());
    }

    #[test]
    fn committed_and_aborted_are_closed() {
        let e = vec![
            Entry::Begin {
                tx: 1,
                at_ms: 0,
                op: TxKind::GpuPowerOff,
            },
            Entry::Abort {
                tx: 1,
                reason: "GPU arrendada".into(),
            },
            Entry::Begin {
                tx: 2,
                at_ms: 0,
                op: TxKind::HostSuspend,
            },
            Entry::Commit { tx: 2 },
        ];
        assert!(open_transactions(&e).is_empty());
        assert_eq!(next_tx(&[]), 1);
    }
}
