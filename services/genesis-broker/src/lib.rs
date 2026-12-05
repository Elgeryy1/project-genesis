//! Broker seguro entre dominios (docs/SECURE_BROKER.md).
//!
//! Decide, sin ejecutar nada, qué pasa con cada flujo entre dominios:
//! ficheros, texto del portapapeles, enlaces y notificaciones. Reimplementa la
//! política del prototipo A con sus defectos corregidos (research/CONSOLIDATION.md §6):
//! - D1. Un fichero hacia más confianza pasa por saneado en una VM desechable
//!   y **conserva el destino final** (A lo perdía).
//! - D2. Solo las notificaciones de Personal se muestran en Windows; las de
//!   cualquier otro dominio las muestra el anfitrión (A las enviaba todas a Windows).
//! - D3. Los agentes (AI) son de confianza baja: lo que reciben pasa por el
//!   mismo saneado y confirmación (A los igualaba a Windows).
//!
//! El **origen** de una petición nunca viaja en el mensaje: lo fija el
//! transporte (`Principal`), igual que en `genesis.hw/v1`. Por eso
//! [`Request`] no tiene campo `from`.
//!
//! Las confirmaciones las dibuja el anfitrión, fuera de cualquier invitado:
//! un dominio comprometido no puede fingir ni pulsar el «Aceptar».
//!
//! Los límites de frecuencia (sobre todo de notificaciones) los aplica el
//! transporte antes de llamar a [`decide`], como en `genesis-hwmgr`.

use genesis_common::{Domain, Principal};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

pub const MAX_FILE_BYTES: u64 = 4 * 1024 * 1024 * 1024;
pub const MAX_CLIPBOARD_BYTES: u64 = 1024 * 1024;
pub const MAX_NAME_BYTES: usize = 255;
pub const MAX_URL_BYTES: usize = 8192;

/// Nivel de confianza. Mayor = más sensible.
pub fn trust(d: Domain) -> u8 {
    match d {
        Domain::Disposable => 0,
        Domain::Ai => 1,
        Domain::Gaming => 1,
        Domain::Personal => 2,
        Domain::Work => 3,
        Domain::Vault => 4,
        Domain::Management => 5,
    }
}

/// Dominios cuya salida a Internet está restringida (lista de destinos o
/// proxy). Lo que sale de ellos hacia un desechable con red podría saltarse
/// esa restricción, así que se confirma.
fn egress_restricted(d: Domain) -> bool {
    matches!(d, Domain::Work | Domain::Ai | Domain::Vault)
}

/// Petición tal como llega del invitado. Esquema cerrado: un campo de más
/// (por ejemplo, un `from` inventado) hace fallar la deserialización.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum Request {
    FileTransfer {
        to: Domain,
        bytes: u64,
        name: String,
    },
    ClipboardText {
        to: Domain,
        bytes: u64,
    },
    OpenUrl {
        url: String,
        target: Domain,
    },
    Notification,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FlowKind {
    File,
    Clipboard,
    Url,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "decision", rename_all = "snake_case")]
pub enum Decision {
    Allow,
    /// El anfitrión muestra este texto y espera al usuario.
    Confirm {
        prompt: String,
    },
    /// Copiar primero a una VM desechable sin red, sanear allí y entregar a `deliver_to`.
    SanitizeThenDeliver {
        deliver_to: Domain,
        confirm: Option<String>,
    },
    /// Dónde se muestra la notificación.
    NotifyVia {
        surface: Surface,
    },
    Deny {
        reason: String,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Surface {
    /// El propio Windows Personal.
    PersonalShell,
    /// Capa del anfitrión, por encima de todos los invitados, con el nombre del dominio.
    HostOverlay,
}

/// Clave de un permiso: la **instancia y el arranque** concretos del origen.
/// Un desechable nuevo, o el mismo dominio tras reiniciar, no hereda permisos.
type GrantKey = (Domain, String, u64, Domain, FlowKind);

/// Permisos «recordar esta decisión» con caducidad. Solo eximen de confirmar:
/// nunca convierten un `Deny` en permitido ni se saltan el saneado.
#[derive(Debug, Default)]
pub struct Grants {
    until_ms: BTreeMap<GrantKey, u64>,
}

impl Grants {
    fn key(from: &Principal, to: Domain, kind: FlowKind) -> GrantKey {
        (from.domain, from.instance.clone(), from.boot_id, to, kind)
    }
    pub fn grant(&mut self, from: &Principal, to: Domain, kind: FlowKind, until_ms: u64) {
        self.until_ms.insert(Self::key(from, to, kind), until_ms);
    }
    pub fn active(&self, from: &Principal, to: Domain, kind: FlowKind, now_ms: u64) -> bool {
        self.until_ms
            .get(&Self::key(from, to, kind))
            .is_some_and(|&u| now_ms < u)
    }
    /// Revoca todo lo que concedió o recibió un dominio (Centro de seguridad, `RECOVERY.md`).
    pub fn revoke_domain(&mut self, d: Domain) {
        self.until_ms.retain(|k, _| k.0 != d && k.3 != d);
    }
}

/// Nombre de fichero aceptable en Windows y en Linux, sin rutas ni trucos.
pub fn valid_file_name(name: &str) -> bool {
    const RESERVED: [&str; 4] = ["CON", "PRN", "AUX", "NUL"];
    if name.is_empty() || name.len() > MAX_NAME_BYTES {
        return false;
    }
    // Separadores, flujos alternativos de NTFS (':') y comodines.
    if name.chars().any(|c| {
        c.is_control() || matches!(c, '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|')
    }) {
        return false;
    }
    // Windows recorta puntos y espacios finales: «a.exe.» acabaría siendo «a.exe».
    if name.starts_with(' ') || name.ends_with(' ') || name.ends_with('.') {
        return false;
    }
    // Caracteres de control de dirección (RLO y similares): «fdp.exe» que se ve como «exe.pdf».
    if name.chars().any(|c| {
        matches!(
            c,
            '\u{061C}'
                | '\u{200B}'..='\u{200F}'
                | '\u{202A}'..='\u{202E}'
                | '\u{2060}'..='\u{2069}'
                | '\u{FEFF}'
        )
    }) {
        return false;
    }
    // Windows ignora los espacios antes de la extensión: «NUL .txt» es NUL.
    let stem = name.split('.').next().unwrap_or("").trim_end();
    if RESERVED.iter().any(|r| r.eq_ignore_ascii_case(stem)) {
        return false;
    }
    // COM0–COM9, LPT0–LPT9 y sus variantes con superíndice (COM¹…).
    let upper = stem.to_ascii_uppercase();
    let reserved_port = ["COM", "LPT"].iter().any(|p| {
        upper.strip_prefix(p).is_some_and(|rest| {
            let mut it = rest.chars();
            matches!(
                (it.next(), it.next()),
                (Some('0'..='9' | '¹' | '²' | '³'), None)
            )
        })
    });
    !reserved_port
}

fn confirm_text(kind: &str, from: Domain, to: Domain) -> String {
    format!("¿Pasar {kind} de «{from}» a «{to}»?")
}

/// Decide qué hacer con `req`, enviada por `from` (identidad del transporte).
pub fn decide(from: &Principal, req: &Request, grants: &Grants, now_ms: u64) -> Decision {
    let deny = |r: &str| Decision::Deny {
        reason: r.to_owned(),
    };
    let src = from.domain;
    match req {
        Request::Notification => {
            // D2: solo Personal escribe en su propio Windows.
            let surface = if src == Domain::Personal {
                Surface::PersonalShell
            } else {
                Surface::HostOverlay
            };
            Decision::NotifyVia { surface }
        }
        Request::FileTransfer { to, bytes, name } => {
            let to = *to;
            if src == to {
                return deny("origen y destino son el mismo dominio");
            }
            if [src, to]
                .iter()
                .any(|d| matches!(d, Domain::Vault | Domain::Management))
            {
                return deny(
                    "la bóveda y el anfitrión solo admiten operaciones tipadas, no ficheros",
                );
            }
            if *bytes > MAX_FILE_BYTES {
                return deny("fichero demasiado grande");
            }
            if !valid_file_name(name) {
                return deny("nombre de fichero no válido");
            }
            let granted = grants.active(from, to, FlowKind::File, now_ms);
            let ask = (!granted).then(|| confirm_text(&format!("el fichero «{name}»"), src, to));
            if trust(to) > trust(src) || to == Domain::Ai || src == Domain::Ai {
                // D1 y D3: hacia más confianza, hacia un agente o desde un agente
                // (que puede haber fabricado el fichero), siempre se sanea.
                Decision::SanitizeThenDeliver {
                    deliver_to: to,
                    confirm: ask,
                }
            } else {
                // Hacia menos o igual confianza (incluido un desechable con red):
                // posible fuga, lo decide el usuario.
                ask.map_or(Decision::Allow, |prompt| Decision::Confirm { prompt })
            }
        }
        Request::ClipboardText { to, bytes } => {
            let to = *to;
            if src == to {
                return Decision::Allow;
            }
            if src == Domain::Vault || to == Domain::Vault {
                return deny("la bóveda no comparte portapapeles");
            }
            if *bytes > MAX_CLIPBOARD_BYTES {
                return deny("texto demasiado grande para el portapapeles");
            }
            if grants.active(from, to, FlowKind::Clipboard, now_ms) {
                return Decision::Allow;
            }
            // Solo texto plano; aun así siempre se confirma entre dominios: el texto
            // puede ser un secreto hacia abajo o una inyección de instrucciones hacia un agente.
            Decision::Confirm {
                prompt: confirm_text("el texto copiado", src, to),
            }
        }
        Request::OpenUrl { url, target } => {
            let target = *target;
            let lower = url.to_ascii_lowercase();
            if !(lower.starts_with("https://") || lower.starts_with("http://")) {
                return deny("solo se abren enlaces http y https");
            }
            if url.len() > MAX_URL_BYTES || url.chars().any(|c| c.is_control()) {
                return deny("enlace no válido");
            }
            if target == Domain::Vault || target == Domain::Management {
                return deny("la bóveda y el anfitrión no abren enlaces");
            }
            if target == src {
                return Decision::Allow;
            }
            // Por defecto los enlaces se abren en un navegador desechable, salvo que
            // salgan de un dominio con salida restringida: la URL podría llevar datos.
            if target == Domain::Disposable && !egress_restricted(src) {
                return Decision::Allow;
            }
            if grants.active(from, target, FlowKind::Url, now_ms) {
                return Decision::Allow;
            }
            // El usuario ve el enlace (recortado) antes de decidir.
            let shown: String = url.chars().take(200).collect();
            let more = if url.chars().count() > 200 { "…" } else { "" };
            Decision::Confirm {
                prompt: format!(
                    "¿Abrir en «{target}» este enlace que viene de «{src}»?\n{shown}{more}"
                ),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn p(d: Domain) -> Principal {
        Principal::new(d, "main", 1)
    }

    fn file(to: Domain) -> Request {
        Request::FileTransfer {
            to,
            bytes: 1000,
            name: "informe.pdf".into(),
        }
    }

    #[test]
    fn origin_cannot_be_forged_in_the_message() {
        let raw = r#"{"kind":"file_transfer","from":"work","to":"personal","bytes":1,"name":"a"}"#;
        assert!(serde_json::from_str::<Request>(raw).is_err());
        let ok = r#"{"kind":"file_transfer","to":"personal","bytes":1,"name":"a"}"#;
        assert!(serde_json::from_str::<Request>(ok).is_ok());
    }

    #[test]
    fn upward_files_are_sanitized_and_keep_their_destination() {
        let g = Grants::default();
        match decide(&p(Domain::Personal), &file(Domain::Work), &g, 0) {
            Decision::SanitizeThenDeliver {
                deliver_to,
                confirm,
            } => {
                assert_eq!(deliver_to, Domain::Work, "D1: el destino final se conserva");
                assert!(confirm.is_some());
            }
            d => panic!("{d:?}"),
        }
    }

    #[test]
    fn files_to_agents_are_sanitized_even_from_windows() {
        let g = Grants::default();
        for src in [Domain::Personal, Domain::Gaming] {
            assert!(matches!(
                decide(&p(src), &file(Domain::Ai), &g, 0),
                Decision::SanitizeThenDeliver {
                    deliver_to: Domain::Ai,
                    ..
                }
            ));
        }
    }

    #[test]
    fn files_from_agents_are_sanitized_even_sideways() {
        let g = Grants::default();
        assert!(matches!(
            decide(&p(Domain::Ai), &file(Domain::Gaming), &g, 0),
            Decision::SanitizeThenDeliver {
                deliver_to: Domain::Gaming,
                ..
            }
        ));
    }

    #[test]
    fn url_confirmation_shows_the_url() {
        let g = Grants::default();
        let r = Request::OpenUrl {
            url: "https://ejemplo.es/ruta".into(),
            target: Domain::Personal,
        };
        match decide(&p(Domain::Work), &r, &g, 0) {
            Decision::Confirm { prompt } => assert!(prompt.contains("https://ejemplo.es/ruta")),
            d => panic!("{d:?}"),
        }
    }

    #[test]
    fn files_to_disposable_need_confirmation() {
        let g = Grants::default();
        for src in [Domain::Work, Domain::Personal, Domain::Ai] {
            assert!(
                matches!(
                    decide(&p(src), &file(Domain::Disposable), &g, 0),
                    Decision::Confirm { .. }
                        | Decision::SanitizeThenDeliver {
                            confirm: Some(_),
                            ..
                        }
                ),
                "{src}"
            );
        }
    }

    #[test]
    fn downward_flows_need_confirmation_and_grants_only_skip_it() {
        let mut g = Grants::default();
        let work = p(Domain::Work);
        assert!(matches!(
            decide(&work, &file(Domain::Personal), &g, 0),
            Decision::Confirm { .. }
        ));
        g.grant(&work, Domain::Personal, FlowKind::File, 1_000);
        assert_eq!(
            decide(&work, &file(Domain::Personal), &g, 500),
            Decision::Allow
        );
        assert!(
            matches!(
                decide(&work, &file(Domain::Personal), &g, 1_000),
                Decision::Confirm { .. }
            ),
            "caducado"
        );
        // Un permiso no evita el saneado hacia arriba.
        let personal = p(Domain::Personal);
        g.grant(&personal, Domain::Work, FlowKind::File, u64::MAX);
        assert!(matches!(
            decide(&personal, &file(Domain::Work), &g, 0),
            Decision::SanitizeThenDeliver { confirm: None, .. }
        ));
    }

    #[test]
    fn grants_are_bound_to_instance_and_boot() {
        let mut g = Grants::default();
        let d1 = Principal::new(Domain::Disposable, "tmp-1", 7);
        g.grant(&d1, Domain::Personal, FlowKind::Clipboard, u64::MAX);
        let req = Request::ClipboardText {
            to: Domain::Personal,
            bytes: 10,
        };
        assert_eq!(decide(&d1, &req, &g, 0), Decision::Allow);
        let d2 = Principal::new(Domain::Disposable, "tmp-2", 7);
        assert!(matches!(decide(&d2, &req, &g, 0), Decision::Confirm { .. }));
        let rebooted = Principal::new(Domain::Disposable, "tmp-1", 8);
        assert!(matches!(
            decide(&rebooted, &req, &g, 0),
            Decision::Confirm { .. }
        ));
        g.revoke_domain(Domain::Disposable);
        assert!(matches!(decide(&d1, &req, &g, 0), Decision::Confirm { .. }));
    }

    #[test]
    fn vault_is_closed_to_generic_flows() {
        let mut g = Grants::default();
        let vault = p(Domain::Vault);
        g.grant(&vault, Domain::Personal, FlowKind::File, u64::MAX);
        assert!(matches!(
            decide(&vault, &file(Domain::Personal), &g, 0),
            Decision::Deny { .. }
        ));
        assert!(matches!(
            decide(
                &vault,
                &Request::ClipboardText {
                    to: Domain::Personal,
                    bytes: 10
                },
                &g,
                0
            ),
            Decision::Deny { .. }
        ));
    }

    #[test]
    fn notifications_from_other_domains_bypass_windows() {
        let g = Grants::default();
        for d in [
            Domain::Work,
            Domain::Vault,
            Domain::Ai,
            Domain::Gaming,
            Domain::Disposable,
        ] {
            assert_eq!(
                decide(&p(d), &Request::Notification, &g, 0),
                Decision::NotifyVia {
                    surface: Surface::HostOverlay
                }
            );
        }
        assert_eq!(
            decide(&p(Domain::Personal), &Request::Notification, &g, 0),
            Decision::NotifyVia {
                surface: Surface::PersonalShell
            }
        );
    }

    #[test]
    fn urls() {
        let g = Grants::default();
        let u = |url: &str, target| Request::OpenUrl {
            url: url.into(),
            target,
        };
        let personal = p(Domain::Personal);
        let work = p(Domain::Work);
        assert_eq!(
            decide(
                &personal,
                &u("https://ejemplo.es", Domain::Disposable),
                &g,
                0
            ),
            Decision::Allow
        );
        // Work tiene salida restringida: la URL hacia un desechable con red se confirma.
        assert!(matches!(
            decide(
                &work,
                &u("https://ejemplo.es/?d=secreto", Domain::Disposable),
                &g,
                0
            ),
            Decision::Confirm { .. }
        ));
        assert!(matches!(
            decide(&work, &u("https://ejemplo.es", Domain::Personal), &g, 0),
            Decision::Confirm { .. }
        ));
        for bad in [
            "file:///etc/passwd",
            "javascript:alert(1)",
            "https://a\n.es",
        ] {
            assert!(matches!(
                decide(&personal, &u(bad, Domain::Disposable), &g, 0),
                Decision::Deny { .. }
            ));
        }
    }

    #[test]
    fn bad_names_and_sizes() {
        for bad in [
            "",
            "..",
            "../x",
            "a\\b",
            "a:zone",
            "CON",
            "nul.txt",
            "a.exe.",
            " a",
            "fdp\u{202E}fdp.exe",
            "a\0b",
            "a\u{061C}b.txt",
            "a\u{200B}.exe",
            "NUL .txt",
            "com0",
            "LPT¹.log",
            "COM9.txt",
        ] {
            assert!(!valid_file_name(bad), "{bad:?}");
        }
        for good in [
            "informe.pdf",
            "Factura 2026-12.xlsx",
            "año.txt",
            ".bashrc",
            "COM10.txt",
            "console.log",
            "nulo.txt",
        ] {
            assert!(valid_file_name(good), "{good:?}");
        }
        let g = Grants::default();
        let r = Request::FileTransfer {
            to: Domain::Work,
            bytes: MAX_FILE_BYTES + 1,
            name: "a".into(),
        };
        assert!(matches!(
            decide(&p(Domain::Personal), &r, &g, 0),
            Decision::Deny { .. }
        ));
    }
}
