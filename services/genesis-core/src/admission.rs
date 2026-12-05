//! Admisión de memoria. Una VM solo arranca si cabe sin que el anfitrión
//! (compositor, servicios y caché) quede por debajo de su reserva.
//!
//! Cifras: la RAM utilizable se midió en el G14 (31,12 GiB = 31 867 MiB,
//! inventario 2026-12-04). La reserva del anfitrión y la sobrecarga por VM son
//! hipótesis [INF] que se miden en la tarea E6 (docs/RESOURCE_MANAGER.md).

use genesis_common::Domain;
use serde::{Deserialize, Serialize};

/// RAM utilizable medida en Windows en el GA403WP de referencia.
pub const G14_USABLE_MIB: u64 = 31_867;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct MemoryBudget {
    pub usable_mib: u64,
    /// Management OS, compositor, Looking Glass y caché mínima [INF, medir].
    pub host_reserve_mib: u64,
    /// QEMU, tablas de páginas y búferes por VM [INF, medir].
    pub per_vm_overhead_mib: u64,
    /// Páginas enormes reservadas al arrancar (no reclamables por el anfitrión).
    pub hugepages_reserved_mib: u64,
}

impl MemoryBudget {
    pub fn g14_default() -> Self {
        Self {
            usable_mib: G14_USABLE_MIB,
            host_reserve_mib: 3_072,
            per_vm_overhead_mib: 384,
            hugepages_reserved_mib: 0,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VmRequest {
    pub name: String,
    pub domain: Domain,
    pub memory_mib: u64,
    /// Respaldo en páginas enormes (solo la VM de juego, si E6 lo justifica).
    #[serde(default)]
    pub hugepages: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Admission {
    Admit { remaining_mib: u64 },
    Deny { reason: String, short_by_mib: u64 },
}

/// `running` son las VM ya en marcha; `req` la que quiere arrancar.
pub fn admit(b: &MemoryBudget, running: &[VmRequest], req: &VmRequest) -> Admission {
    if running.iter().any(|r| r.name == req.name) {
        return Admission::Deny {
            reason: format!("{} ya está en marcha", req.name),
            short_by_mib: 0,
        };
    }
    if req.memory_mib == 0 {
        return Admission::Deny {
            reason: "memoria cero".into(),
            short_by_mib: 0,
        };
    }
    let used_huge: u64 = running
        .iter()
        .filter(|r| r.hugepages)
        .map(|r| r.memory_mib)
        .fold(0u64, u64::saturating_add);
    if req.hugepages {
        let free_huge = b.hugepages_reserved_mib.saturating_sub(used_huge);
        if req.memory_mib > free_huge {
            return Admission::Deny {
                reason: "no hay páginas enormes reservadas suficientes".into(),
                short_by_mib: req.memory_mib - free_huge,
            };
        }
    }
    // Las páginas enormes salen de su reserva; el resto de la RAM normal.
    let normal_pool = b
        .usable_mib
        .saturating_sub(b.hugepages_reserved_mib)
        .saturating_sub(b.host_reserve_mib);
    let normal_used: u64 = running
        .iter()
        .map(|r| {
            b.per_vm_overhead_mib
                .saturating_add(if r.hugepages { 0 } else { r.memory_mib })
        })
        .fold(0u64, u64::saturating_add);
    // Aritmética saturada: valores absurdos se deniegan, nunca desbordan.
    let need = b
        .per_vm_overhead_mib
        .saturating_add(if req.hugepages { 0 } else { req.memory_mib });
    let free = normal_pool.saturating_sub(normal_used);
    if need > free {
        return Admission::Deny {
            reason: format!("faltan {} MiB para {}", need - free, req.name),
            short_by_mib: need - free,
        };
    }
    Admission::Admit {
        remaining_mib: free - need,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn vm(name: &str, d: Domain, gib: u64) -> VmRequest {
        VmRequest {
            name: name.into(),
            domain: d,
            memory_mib: gib * 1024,
            hugepages: false,
        }
    }

    #[test]
    fn personal_plus_ephemeral_gaming_fits_only_if_personal_shrinks() {
        let b = MemoryBudget::g14_default();
        let personal = vm("personal", Domain::Personal, 12);
        assert!(matches!(admit(&b, &[], &personal), Admission::Admit { .. }));
        let gaming = vm("gaming", Domain::Gaming, 16);
        // 31 867 − 3 072 − 2·384 − 12 288 − 16 384 = −645: no cabe.
        match admit(&b, std::slice::from_ref(&personal), &gaming) {
            Admission::Deny { short_by_mib, .. } => assert_eq!(short_by_mib, 645),
            other => panic!("{other:?}"),
        }
        // Con Personal reducida a 8 GiB (globo o perfil «en segundo plano»), sí.
        let small = vm("personal", Domain::Personal, 8);
        assert!(matches!(
            admit(&b, &[small], &gaming),
            Admission::Admit { .. }
        ));
    }

    #[test]
    fn previous_research_profiles_do_not_fit() {
        // Perfil «escritorio» de la investigación A: 28 GiB para la VM.
        let b = MemoryBudget::g14_default();
        assert!(matches!(
            admit(&b, &[], &vm("escritorio", Domain::Personal, 28)),
            Admission::Deny { .. }
        ));
    }

    #[test]
    fn hugepages_come_from_their_own_reserve() {
        let b = MemoryBudget {
            hugepages_reserved_mib: 16 * 1024,
            ..MemoryBudget::g14_default()
        };
        let mut g = vm("gaming", Domain::Gaming, 16);
        g.hugepages = true;
        assert!(matches!(admit(&b, &[], &g), Admission::Admit { .. }));
        let mut g2 = vm("gaming2", Domain::Gaming, 1);
        g2.hugepages = true;
        assert!(matches!(admit(&b, &[g], &g2), Admission::Deny { .. }));
    }

    #[test]
    fn duplicates_and_zero_are_rejected() {
        let b = MemoryBudget::g14_default();
        let p = vm("p", Domain::Personal, 4);
        assert!(matches!(
            admit(&b, std::slice::from_ref(&p), &p),
            Admission::Deny { .. }
        ));
        assert!(matches!(
            admit(&b, &[], &vm("z", Domain::Personal, 0)),
            Admission::Deny { .. }
        ));
    }
}
