//! Orquestador de dominios de Project Genesis (Management OS).
//!
//! Piezas independientes del hardware, comprobables en el laboratorio:
//! - [`gpu_lease`]: máquina de estados del arrendamiento de la RTX con sus invariantes.
//! - [`admission`]: admisión de memoria con la RAM medida del G14.
//! - [`journal`]: diario de intenciones y conciliación tras un fallo.
//! - [`topology`]: reparto de núcleos Zen 5 / Zen 5c entre anfitrión y VM.
//!
//! Diseño: docs/DOMAIN_MANAGER.md, docs/RESOURCE_MANAGER.md, docs/GPU_SWITCHING.md.

pub mod admission;
pub mod gpu_lease;
pub mod journal;
pub mod topology;
