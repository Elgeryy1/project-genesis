//! Tipos compartidos y tramas de los canales de control de Project Genesis.
//!
//! Decisión de diseño: ADR-0005. Una trama es una longitud `u32` big-endian
//! seguida de un JSON UTF-8 de como máximo [`MAX_FRAME`] bytes. La identidad
//! del interlocutor ([`Principal`]) la fija siempre el transporte del anfitrión,
//! nunca el contenido del mensaje.

use serde::{Deserialize, Serialize};
use std::fmt;
use std::io::{self, Read, Write};

/// Tamaño máximo del contenido de una trama.
pub const MAX_FRAME: usize = 64 * 1024;

/// Longitud máxima de un identificador de operación.
pub const MAX_OP_ID: usize = 64;

#[derive(Debug)]
pub enum FrameError {
    Io(io::Error),
    TooLarge(usize),
    Empty,
}

impl fmt::Display for FrameError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            FrameError::Io(e) => write!(f, "error de E/S: {e}"),
            FrameError::TooLarge(n) => {
                write!(f, "trama de {n} bytes supera el máximo de {MAX_FRAME}")
            }
            FrameError::Empty => write!(f, "trama vacía"),
        }
    }
}

impl std::error::Error for FrameError {}

impl From<io::Error> for FrameError {
    fn from(e: io::Error) -> Self {
        FrameError::Io(e)
    }
}

/// Lee una trama. Devuelve `Ok(None)` si el otro extremo cerró la conexión
/// antes de empezar una trama nueva.
pub fn read_frame<R: Read>(r: &mut R) -> Result<Option<Vec<u8>>, FrameError> {
    let mut len = [0u8; 4];
    match r.read_exact(&mut len) {
        Ok(()) => {}
        Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(None),
        Err(e) => return Err(FrameError::Io(e)),
    }
    let n = u32::from_be_bytes(len) as usize;
    if n == 0 {
        return Err(FrameError::Empty);
    }
    if n > MAX_FRAME {
        // No se lee el contenido: el llamante debe cerrar la conexión.
        return Err(FrameError::TooLarge(n));
    }
    let mut buf = vec![0u8; n];
    r.read_exact(&mut buf)?;
    Ok(Some(buf))
}

/// Escribe una trama.
pub fn write_frame<W: Write>(w: &mut W, payload: &[u8]) -> Result<(), FrameError> {
    if payload.is_empty() {
        return Err(FrameError::Empty);
    }
    if payload.len() > MAX_FRAME {
        return Err(FrameError::TooLarge(payload.len()));
    }
    w.write_all(&(payload.len() as u32).to_be_bytes())?;
    w.write_all(payload)?;
    w.flush()?;
    Ok(())
}

/// Un identificador de operación válido tiene 1–64 caracteres `[A-Za-z0-9_-]`.
pub fn valid_op_id(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= MAX_OP_ID
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

/// Clase de dominio. La fija el anfitrión al crear la VM.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Domain {
    /// Servicios del propio anfitrión (compositor, Centro de seguridad).
    Management,
    Personal,
    Gaming,
    Work,
    Ai,
    Disposable,
    Vault,
}

impl Domain {
    pub const ALL: [Domain; 7] = [
        Domain::Management,
        Domain::Personal,
        Domain::Gaming,
        Domain::Work,
        Domain::Ai,
        Domain::Disposable,
        Domain::Vault,
    ];

    pub fn as_str(self) -> &'static str {
        match self {
            Domain::Management => "management",
            Domain::Personal => "personal",
            Domain::Gaming => "gaming",
            Domain::Work => "work",
            Domain::Ai => "ai",
            Domain::Disposable => "disposable",
            Domain::Vault => "vault",
        }
    }
}

impl fmt::Display for Domain {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// Interlocutor autenticado por el transporte.
///
/// `instance` distingue, por ejemplo, dos dominios AI de proyectos distintos.
/// `boot_id` cambia en cada arranque de la VM: un mensaje de un arranque
/// anterior no se acepta aunque el CID se haya reutilizado.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Principal {
    pub domain: Domain,
    pub instance: String,
    pub boot_id: u64,
}

impl Principal {
    pub fn new(domain: Domain, instance: impl Into<String>, boot_id: u64) -> Self {
        Self {
            domain,
            instance: instance.into(),
            boot_id,
        }
    }

    pub fn host() -> Self {
        Self::new(Domain::Management, "host", 0)
    }
}

/// Modo de GPU con la semántica de G-Helper.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum GpuMode {
    /// RTX físicamente apagada (fuera del bus).
    Eco,
    /// RTX disponible para el dominio que la tenga arrendada.
    Standard,
    /// Eco con batería, Standard con cargador, con histéresis.
    Optimized,
    /// MUX hacia la dGPU: perfil de arranque «Consola». Exige reiniciar.
    Ultimate,
}

/// Situación de la RTX según el orquestador (contrato C5). Es lo que
/// `genesisd` comunica a `genesis-hwmgr`: este solo cambia el encendido de la
/// dGPU por su cuenta (Eco, Standard, Optimized) cuando está `Free`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(tag = "hold", content = "domain", rename_all = "snake_case")]
pub enum GpuHold {
    /// Sin VM: apagada, o encendida y ligada a vfio-pci sin uso.
    Free,
    /// Asignada o en tránsito hacia o desde una VM de ese dominio.
    Leased(Domain),
    /// El reinicio falló: no se toca hasta que se recupere (I3, I4).
    Quarantined,
}

/// Perfil energético visible para el usuario.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum ProfileId {
    Silent,
    Balanced,
    Turbo,
    Custom1,
    Custom2,
}

impl ProfileId {
    pub const ALL: [ProfileId; 5] = [
        ProfileId::Silent,
        ProfileId::Balanced,
        ProfileId::Turbo,
        ProfileId::Custom1,
        ProfileId::Custom2,
    ];
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    #[test]
    fn frame_roundtrip() {
        let mut buf = Vec::new();
        write_frame(&mut buf, b"{\"a\":1}").unwrap();
        let mut c = Cursor::new(buf);
        assert_eq!(read_frame(&mut c).unwrap().unwrap(), b"{\"a\":1}");
        assert!(read_frame(&mut c).unwrap().is_none());
    }

    #[test]
    fn oversized_frame_rejected_without_reading_body() {
        let mut data = ((MAX_FRAME + 1) as u32).to_be_bytes().to_vec();
        data.extend_from_slice(b"xx");
        let err = read_frame(&mut Cursor::new(data)).unwrap_err();
        assert!(matches!(err, FrameError::TooLarge(_)));
    }

    #[test]
    fn empty_frame_rejected() {
        let data = 0u32.to_be_bytes().to_vec();
        assert!(matches!(
            read_frame(&mut Cursor::new(data)).unwrap_err(),
            FrameError::Empty
        ));
        assert!(matches!(
            write_frame(&mut Vec::new(), b"").unwrap_err(),
            FrameError::Empty
        ));
    }

    #[test]
    fn truncated_body_is_an_error() {
        let mut data = 10u32.to_be_bytes().to_vec();
        data.extend_from_slice(b"abc");
        assert!(matches!(
            read_frame(&mut Cursor::new(data)).unwrap_err(),
            FrameError::Io(_)
        ));
    }

    #[test]
    fn op_ids() {
        assert!(valid_op_id("req-01_A"));
        assert!(!valid_op_id(""));
        assert!(!valid_op_id("con espacio"));
        assert!(!valid_op_id(&"x".repeat(65)));
        assert!(!valid_op_id("ñ"));
    }

    #[test]
    fn domain_names_are_stable() {
        for d in Domain::ALL {
            let s = serde_json::to_string(&d).unwrap();
            assert_eq!(s, format!("\"{}\"", d.as_str()));
        }
        assert_eq!(
            serde_json::to_string(&ProfileId::Custom1).unwrap(),
            "\"custom1\""
        );
    }
}
