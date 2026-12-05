//! Hardware Management Service de Project Genesis.
//!
//! Expone a los dominios invitados una API acotada (`genesis.hw/v1`) para el
//! hardware ASUS: perfiles, ventiladores, límites de potencia, batería,
//! retroiluminación y modos de GPU. Especificación: docs/HARDWARE_API.md.
//!
//! Nada aquí da acceso genérico a ACPI ni al EC: cada operación es tipada,
//! se autoriza por dominio, se valida contra el perfil del modelo y se audita.

pub mod audit;
pub mod backend;
pub mod gpu;
pub mod limits;
pub mod policy;
pub mod profile;
pub mod protocol;
pub mod service;
pub mod validate;
