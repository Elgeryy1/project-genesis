//! Registro de auditoría. Cada escritura y cada denegación deja un registro.
//!
//! El destino real en el anfitrión es el diario de systemd con sellado
//! (Forward Secure Sealing) y copia al NAS; aquí solo se define el formato y
//! un destino en memoria para pruebas. Los registros no contienen secretos.

use genesis_common::Principal;
use serde::Serialize;
use std::sync::{Arc, Mutex};

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct AuditRecord {
    pub at_ms: u64,
    pub domain: String,
    pub instance: String,
    pub boot_id: u64,
    pub request_id: Option<String>,
    pub op: String,
    pub outcome: String,
    /// Huella de los parámetros, no los parámetros: basta para correlacionar.
    pub params_digest: Option<String>,
    pub detail: Option<String>,
}

impl AuditRecord {
    pub fn new(at_ms: u64, who: &Principal, op: &str, outcome: &str) -> Self {
        Self {
            at_ms,
            domain: who.domain.to_string(),
            instance: who.instance.clone(),
            boot_id: who.boot_id,
            request_id: None,
            op: op.to_owned(),
            outcome: outcome.to_owned(),
            params_digest: None,
            detail: None,
        }
    }
}

pub trait AuditSink: Send {
    fn record(&mut self, r: AuditRecord);
}

/// Destino en memoria compartible, para pruebas y para el laboratorio.
#[derive(Debug, Clone, Default)]
pub struct MemoryAudit(pub Arc<Mutex<Vec<AuditRecord>>>);

impl AuditSink for MemoryAudit {
    fn record(&mut self, r: AuditRecord) {
        self.0.lock().expect("auditoría envenenada").push(r);
    }
}

/// Escribe una línea JSON por registro en cualquier `Write` (fichero de solo-añadir, stdout).
pub struct JsonLinesAudit<W: std::io::Write + Send>(pub W);

impl<W: std::io::Write + Send> AuditSink for JsonLinesAudit<W> {
    fn record(&mut self, r: AuditRecord) {
        if let Ok(line) = serde_json::to_string(&r) {
            // Un fallo al auditar no debe tumbar el servicio, pero sí verse.
            if writeln!(self.0, "{line}").is_err() {
                eprintln!("genesis-hwmgr: no se pudo escribir la auditoría");
            }
        }
    }
}
