//! Reparto de núcleos entre el anfitrión y las VM.
//!
//! El Ryzen AI 9 HX 370 del G14 tiene 4 núcleos Zen 5 (clase de eficiencia 1
//! en Windows, más rápidos) y 8 Zen 5c (clase 0), todos con SMT: 24 hilos.
//! Medido en el inventario de 2026-12-04. Reglas:
//! - Los hermanos SMT van siempre juntos a la misma VM (aislamiento entre
//!   dominios: no compartir núcleo físico con otro dominio).
//! - La VM de juego recibe los Zen 5; el anfitrión y la VM Personal, Zen 5c.
//! - El anfitrión conserva al menos un núcleo físico para QEMU, E/S y el compositor.
//!
//! **La numeración de hilos depende del sistema.** [`g14_topology`] es la de
//! Windows, medida (núcleo n → hilos 2n y 2n+1). En Linux los hermanos SMT
//! suelen ser cpuN y cpuN+12 [INF], así que en el anfitrión hay que construir la
//! topología con [`from_linux_sysfs`] y no con la de Windows: si no, el plan
//! repartiría los dos hilos de un mismo núcleo entre dominios distintos.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Core {
    pub core: u32,
    /// Clase de eficiencia: mayor = más rendimiento (convención de Windows).
    pub efficiency_class: u8,
    pub threads: Vec<u32>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Preference {
    Performance,
    Efficiency,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VmCpuRequest {
    pub name: String,
    /// Núcleos físicos (cada uno aporta sus dos hilos).
    pub cores: u32,
    pub prefer: Preference,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Assignment {
    pub name: String,
    pub cores: Vec<u32>,
    pub threads: Vec<u32>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct PinPlan {
    pub host: Assignment,
    pub vms: Vec<Assignment>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct PlanError(pub String);

/// Topología medida en el GA403WP **con la numeración de Windows**
/// (núcleo n → hilos 2n y 2n+1). Sirve para pruebas y para la VM, no para
/// fijar hilos en el anfitrión Linux.
pub fn g14_topology() -> Vec<Core> {
    (0..12)
        .map(|c| Core {
            core: c,
            efficiency_class: if c < 4 { 1 } else { 0 },
            threads: vec![2 * c, 2 * c + 1],
        })
        .collect()
}

/// Un hilo lógico tal como lo describe Linux.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CpuEntry {
    pub cpu: u32,
    /// Contenido de `topology/thread_siblings_list`, p. ej. `"0,12"` o `"0-1"`.
    pub siblings: String,
    /// `acpi_cppc/highest_perf` (o, en su defecto, `cpufreq/cpuinfo_max_freq`).
    pub perf: u32,
}

fn parse_cpu_list(s: &str) -> Result<Vec<u32>, PlanError> {
    let bad = || PlanError(format!("lista de CPU no válida: «{}»", s.trim()));
    let mut out = Vec::new();
    for part in s.trim().split(',').filter(|p| !p.is_empty()) {
        match part.split_once('-') {
            Some((a, b)) => {
                let (a, b): (u32, u32) =
                    (a.parse().map_err(|_| bad())?, b.parse().map_err(|_| bad())?);
                if a > b || b - a > 1024 {
                    return Err(bad());
                }
                out.extend(a..=b);
            }
            None => out.push(part.parse().map_err(|_| bad())?),
        }
    }
    if out.is_empty() {
        return Err(bad());
    }
    out.sort_unstable();
    out.dedup();
    Ok(out)
}

/// Agrupa los hilos en núcleos físicos según sus hermanos SMT. Los núcleos con
/// el `perf` máximo reciben la clase 1 (Zen 5) y el resto la 0 (Zen 5c) [INF]:
/// la diferencia de `highest_perf` entre ambos tipos se comprueba en HW-1.
pub fn from_cpu_entries(entries: &[CpuEntry]) -> Result<Vec<Core>, PlanError> {
    use std::collections::BTreeMap;
    let mut groups: BTreeMap<Vec<u32>, u32> = BTreeMap::new();
    for e in entries {
        let sib = parse_cpu_list(&e.siblings)?;
        if !sib.contains(&e.cpu) {
            return Err(PlanError(format!(
                "la CPU {} no figura entre sus propios hermanos",
                e.cpu
            )));
        }
        let perf = groups.entry(sib).or_insert(0);
        *perf = (*perf).max(e.perf);
    }
    // Cada hilo debe pertenecer a un único grupo.
    let mut seen = std::collections::BTreeSet::new();
    for t in groups.keys().flatten() {
        if !seen.insert(*t) {
            return Err(PlanError(format!("el hilo {t} aparece en dos núcleos")));
        }
    }
    let max_perf = groups.values().copied().max().unwrap_or(0);
    Ok(groups
        .into_iter()
        .enumerate()
        .map(|(i, (threads, perf))| Core {
            core: i as u32,
            efficiency_class: u8::from(perf == max_perf),
            threads,
        })
        .collect())
}

/// Lee la topología del anfitrión desde `root` (normalmente `/sys/devices/system/cpu`).
pub fn from_linux_sysfs(root: &std::path::Path) -> Result<Vec<Core>, PlanError> {
    let io = |e: std::io::Error| PlanError(format!("no se pudo leer la topología: {e}"));
    let mut entries = Vec::new();
    for d in std::fs::read_dir(root).map_err(io)? {
        let d = d.map_err(io)?;
        let name = d.file_name().to_string_lossy().into_owned();
        let Some(cpu) = name.strip_prefix("cpu").and_then(|n| n.parse::<u32>().ok()) else {
            continue;
        };
        let read = |rel: &str| std::fs::read_to_string(d.path().join(rel)).ok();
        let Some(siblings) = read("topology/thread_siblings_list") else {
            continue; // CPU desconectada
        };
        let perf = read("acpi_cppc/highest_perf")
            .or_else(|| read("cpufreq/cpuinfo_max_freq"))
            .and_then(|v| v.trim().parse().ok())
            .unwrap_or(0);
        entries.push(CpuEntry {
            cpu,
            siblings,
            perf,
        });
    }
    from_cpu_entries(&entries)
}

pub fn plan(
    cores: &[Core],
    host_min_cores: u32,
    vms: &[VmCpuRequest],
) -> Result<PinPlan, PlanError> {
    let want: u64 = vms.iter().map(|v| u64::from(v.cores)).sum::<u64>() + u64::from(host_min_cores);
    if want > cores.len() as u64 {
        return Err(PlanError(format!(
            "se piden {want} núcleos físicos y hay {}",
            cores.len()
        )));
    }
    let mut perf: Vec<&Core> = cores.iter().collect();
    perf.sort_by_key(|c| (std::cmp::Reverse(c.efficiency_class), c.core));
    let mut eff = perf.clone();
    eff.reverse();
    let mut taken = std::collections::BTreeSet::new();
    let to_assignment = |name: &str, mut cs: Vec<Core>| {
        cs.sort_by_key(|c| c.core);
        Assignment {
            name: name.to_owned(),
            cores: cs.iter().map(|c| c.core).collect(),
            threads: cs.iter().flat_map(|c| c.threads.clone()).collect(),
        }
    };
    // Primero las VM que quieren rendimiento, para que se queden los Zen 5.
    let mut order: Vec<&VmCpuRequest> = vms.iter().collect();
    order.sort_by_key(|v| v.prefer != Preference::Performance);
    let mut out = Vec::new();
    for v in order {
        let src = if v.prefer == Preference::Performance {
            &perf
        } else {
            &eff
        };
        out.push(to_assignment(&v.name, take(src, v.cores, &mut taken)));
    }
    let host_cores: Vec<Core> = cores
        .iter()
        .filter(|c| !taken.contains(&c.core))
        .cloned()
        .collect();
    // Se devuelve en el orden pedido.
    out.sort_by_key(|a| vms.iter().position(|v| v.name == a.name));
    Ok(PinPlan {
        host: to_assignment("host", host_cores),
        vms: out,
    })
}

fn take(order: &[&Core], n: u32, taken: &mut std::collections::BTreeSet<u32>) -> Vec<Core> {
    let picked: Vec<Core> = order
        .iter()
        .filter(|c| !taken.contains(&c.core))
        .take(n as usize)
        .map(|c| (*c).clone())
        .collect();
    for c in &picked {
        taken.insert(c.core);
    }
    picked
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gaming_gets_zen5_and_siblings_stay_together() {
        let p = plan(
            &g14_topology(),
            2,
            &[
                VmCpuRequest {
                    name: "personal".into(),
                    cores: 4,
                    prefer: Preference::Efficiency,
                },
                VmCpuRequest {
                    name: "gaming".into(),
                    cores: 4,
                    prefer: Preference::Performance,
                },
            ],
        )
        .unwrap();
        assert_eq!(p.vms[1].name, "gaming");
        assert_eq!(p.vms[1].cores, vec![0, 1, 2, 3]);
        assert_eq!(p.vms[1].threads, (0..8).collect::<Vec<_>>());
        assert_eq!(p.vms[0].cores, vec![8, 9, 10, 11]);
        assert_eq!(p.host.cores, vec![4, 5, 6, 7]);
        // Ningún hilo en dos sitios.
        let mut all: Vec<u32> = p
            .vms
            .iter()
            .flat_map(|a| a.threads.clone())
            .chain(p.host.threads.clone())
            .collect();
        all.sort();
        all.dedup();
        assert_eq!(all.len(), 24);
    }

    #[test]
    fn linux_numbering_keeps_siblings_together() {
        // Numeración típica de Linux: hermanos N y N+12; Zen 5 con más highest_perf.
        let entries: Vec<CpuEntry> = (0..24)
            .map(|cpu| {
                let core = cpu % 12;
                CpuEntry {
                    cpu,
                    siblings: format!("{},{}", core, core + 12),
                    perf: if core < 4 { 208 } else { 156 },
                }
            })
            .collect();
        let cores = from_cpu_entries(&entries).unwrap();
        assert_eq!(cores.len(), 12);
        assert_eq!(cores[0].threads, vec![0, 12]);
        assert_eq!(cores.iter().filter(|c| c.efficiency_class == 1).count(), 4);
        let p = plan(
            &cores,
            2,
            &[VmCpuRequest {
                name: "juego".into(),
                cores: 4,
                prefer: Preference::Performance,
            }],
        )
        .unwrap();
        assert_eq!(p.vms[0].threads, vec![0, 12, 1, 13, 2, 14, 3, 15]);
        assert!(p.host.threads.iter().all(|t| !p.vms[0].threads.contains(t)));
    }

    #[test]
    fn cpu_lists_and_bad_topologies() {
        assert_eq!(parse_cpu_list("0-1\n").unwrap(), vec![0, 1]);
        assert_eq!(parse_cpu_list("3,15").unwrap(), vec![3, 15]);
        assert!(parse_cpu_list("").is_err());
        assert!(parse_cpu_list("5-2").is_err());
        let overlap = [
            CpuEntry {
                cpu: 0,
                siblings: "0,1".into(),
                perf: 1,
            },
            CpuEntry {
                cpu: 1,
                siblings: "1,2".into(),
                perf: 1,
            },
        ];
        assert!(from_cpu_entries(&overlap).is_err());
        let foreign = [CpuEntry {
            cpu: 0,
            siblings: "1,2".into(),
            perf: 1,
        }];
        assert!(from_cpu_entries(&foreign).is_err());
    }

    #[test]
    fn host_keeps_its_minimum() {
        let r = plan(
            &g14_topology(),
            2,
            &[VmCpuRequest {
                name: "x".into(),
                cores: 11,
                prefer: Preference::Performance,
            }],
        );
        assert!(r.is_err());
    }
}
