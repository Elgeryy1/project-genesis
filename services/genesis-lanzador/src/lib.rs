//! Protocolo `genesis.sesion/v1` entre el agente de Windows y el anfitrión.
//!
//! Principio del producto (DECISIONES D-A4): todo tiene que parecer Windows.
//! El agente pone en Windows los accesos de Inicio («Chrome (aislado)») y una
//! ventana testigo por cada ventana de otro dominio; el anfitrión lanza la
//! aplicación en su dominio y la dibuja encima de Windows con el borde.
//!
//! Reglas de seguridad (docs/WINDOWS_INTEGRATION.md §2.1, §4):
//! - La identidad la fija el transporte: vsock desde el CID de la VM de
//!   Windows y un token de arranque que el anfitrión pone en el SMBIOS de esa
//!   VM. El mensaje nunca dice quién es.
//! - Windows **pide**; el anfitrión decide. Solo puede lanzar lo que hay en el
//!   catálogo del anfitrión, con límites de frecuencia y de ventanas abiertas.
//! - A Windows solo le llegan metadatos que decide el anfitrión (nombre de la
//!   aplicación, dominio, color y rectángulo). Nunca píxeles, títulos de la VM,
//!   claves ni ficheros.
//! - Esquema cerrado: un campo de más hace fallar la deserialización.
//!
//! Tramas: las de `genesis-common` (u32 big-endian + JSON ≤ 64 KiB).

use serde::{Deserialize, Serialize};
use std::collections::{BTreeSet, VecDeque};

pub const VERSION: &str = "genesis.sesion/v1";
/// Puerto vsock del servicio en el anfitrión (CID 2).
pub const PUERTO_VSOCK: u32 = 47810;
/// Lanzamientos permitidos por ventana de tiempo.
pub const MAX_LANZAMIENTOS: usize = 5;
pub const VENTANA_LANZAMIENTOS_MS: u64 = 60_000;
/// Ventanas de otros dominios abiertas a la vez.
pub const MAX_VENTANAS: usize = 4;
/// Longitud del token de arranque (hexadecimal).
pub const LONGITUD_TOKEN: usize = 64;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Tamano {
    pub w: u32,
    pub h: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: u32,
    pub h: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EventoVentana {
    /// El usuario ha llevado el testigo al frente (barra de tareas, Alt+Tab).
    Raise,
    Minimize,
    Restore,
    /// «Cerrar ventana» en la barra de tareas: el anfitrión cierra la sesión.
    Close,
}

/// Mensajes del agente de Windows.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize, Serialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum DelAgente {
    Hello {
        version: String,
        token: String,
        screen: Tamano,
    },
    LaunchApp {
        app_id: String,
    },
    WindowEvent {
        id: u64,
        event: EventoVentana,
    },
    /// El testigo se ha movido o redimensionado en Windows (arrastrar la barra
    /// de título, maximizar, Snap...): `rect` es su área de cliente en píxeles
    /// de la pantalla de Windows, y ahí tiene que ir el marco del dominio.
    WindowMoved {
        id: u64,
        rect: Rect,
    },
    Ping,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct App {
    pub app_id: String,
    /// Nombre que se ve en Inicio y en la barra de tareas.
    pub name: String,
    pub domain: genesis_common::Domain,
    /// Color del borde del dominio (#rrggbb), para pintar el testigo igual.
    pub color: String,
}

/// Mensajes del anfitrión.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum AlAgente {
    Welcome {
        version: String,
        apps: Vec<App>,
    },
    WindowOpened {
        id: u64,
        app_id: String,
        name: String,
        domain: genesis_common::Domain,
        color: String,
        rect: Rect,
    },
    WindowClosed {
        id: u64,
    },
    Error {
        code: CodigoError,
        message: String,
    },
    Pong,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CodigoError {
    BadRequest,
    Unauthorized,
    UnknownApp,
    UnknownWindow,
    RateLimited,
    TooManyWindows,
    LaunchFailed,
}

/// Catálogo del anfitrión. Windows no puede ampliarlo.
pub fn catalogo() -> Vec<App> {
    vec![App {
        app_id: "navegador".into(),
        name: "Chrome (aislado)".into(),
        domain: genesis_common::Domain::Disposable,
        color: "#e8590c".into(),
    }]
}

/// Qué tiene que hacer el anfitrión tras un mensaje.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Accion {
    Enviar(AlAgente),
    Lanzar(App),
    Ventana {
        id: u64,
        evento: EventoVentana,
    },
    /// Llevar el marco al rectángulo (en píxeles de Windows, ya recortado a la pantalla).
    Mover {
        id: u64,
        rect: Rect,
    },
    /// Cortar la conexión (sin autenticar o mensaje ilegible antes del saludo).
    Cerrar,
}

/// Comparación en tiempo constante (el token no se filtra por tiempos).
pub fn iguales_tiempo_constante(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    a.iter().zip(b).fold(0u8, |d, (x, y)| d | (x ^ y)) == 0
}

pub fn token_valido(t: &str) -> bool {
    t.len() == LONGITUD_TOKEN
        && t.bytes()
            .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
}

/// Estado de una conexión con el agente. Sin E/S: se prueba entero.
#[derive(Debug)]
pub struct Conexion {
    token: String,
    autenticada: bool,
    pantalla: Option<Tamano>,
    lanzamientos: VecDeque<u64>,
    ventanas: BTreeSet<u64>,
}

impl Conexion {
    /// `token`: el del arranque actual de la VM (lo genera genesis-windows).
    pub fn new(token: impl Into<String>) -> Self {
        Self {
            token: token.into(),
            autenticada: false,
            pantalla: None,
            lanzamientos: VecDeque::new(),
            ventanas: BTreeSet::new(),
        }
    }

    pub fn autenticada(&self) -> bool {
        self.autenticada
    }

    pub fn pantalla(&self) -> Option<Tamano> {
        self.pantalla
    }

    pub fn ventana_abierta(&mut self, id: u64) {
        self.ventanas.insert(id);
    }

    pub fn ventana_cerrada(&mut self, id: u64) {
        self.ventanas.remove(&id);
    }

    fn error(code: CodigoError, message: &str) -> Accion {
        Accion::Enviar(AlAgente::Error {
            code,
            message: message.into(),
        })
    }

    /// Procesa una trama recibida.
    pub fn recibir(&mut self, trama: &[u8], ahora_ms: u64) -> Vec<Accion> {
        let msg: DelAgente = match serde_json::from_slice(trama) {
            Ok(m) => m,
            Err(_) if !self.autenticada => {
                return vec![
                    Self::error(CodigoError::BadRequest, "mensaje no válido"),
                    Accion::Cerrar,
                ]
            }
            Err(_) => return vec![Self::error(CodigoError::BadRequest, "mensaje no válido")],
        };
        if !self.autenticada {
            return self.saludo(msg);
        }
        match msg {
            DelAgente::Hello { .. } => vec![Self::error(CodigoError::BadRequest, "ya hay sesión")],
            DelAgente::Ping => vec![Accion::Enviar(AlAgente::Pong)],
            DelAgente::LaunchApp { app_id } => self.lanzar(&app_id, ahora_ms),
            DelAgente::WindowMoved { id, rect } => {
                if !self.ventanas.contains(&id) {
                    return vec![Self::error(
                        CodigoError::UnknownWindow,
                        "ventana desconocida",
                    )];
                }
                match self.pantalla.and_then(|p| recortar(rect, p)) {
                    Some(rect) => vec![Accion::Mover { id, rect }],
                    None => vec![Self::error(
                        CodigoError::BadRequest,
                        "rectángulo fuera de la pantalla o demasiado pequeño",
                    )],
                }
            }
            DelAgente::WindowEvent { id, event } => {
                if self.ventanas.contains(&id) {
                    vec![Accion::Ventana { id, evento: event }]
                } else {
                    vec![Self::error(
                        CodigoError::UnknownWindow,
                        "ventana desconocida",
                    )]
                }
            }
        }
    }

    fn saludo(&mut self, msg: DelAgente) -> Vec<Accion> {
        let DelAgente::Hello {
            version,
            token,
            screen,
        } = msg
        else {
            return vec![
                Self::error(CodigoError::Unauthorized, "falta el saludo"),
                Accion::Cerrar,
            ];
        };
        if version != VERSION {
            return vec![
                Self::error(CodigoError::BadRequest, "versión no admitida"),
                Accion::Cerrar,
            ];
        }
        if !token_valido(&self.token)
            || !iguales_tiempo_constante(token.as_bytes(), self.token.as_bytes())
        {
            return vec![
                Self::error(CodigoError::Unauthorized, "token no válido"),
                Accion::Cerrar,
            ];
        }
        if !(320..=16384).contains(&screen.w) || !(200..=16384).contains(&screen.h) {
            return vec![
                Self::error(CodigoError::BadRequest, "pantalla no válida"),
                Accion::Cerrar,
            ];
        }
        self.autenticada = true;
        self.pantalla = Some(screen);
        vec![Accion::Enviar(AlAgente::Welcome {
            version: VERSION.into(),
            apps: catalogo(),
        })]
    }

    fn lanzar(&mut self, app_id: &str, ahora_ms: u64) -> Vec<Accion> {
        let Some(app) = catalogo().into_iter().find(|a| a.app_id == app_id) else {
            return vec![Self::error(
                CodigoError::UnknownApp,
                "aplicación fuera del catálogo",
            )];
        };
        while self
            .lanzamientos
            .front()
            .is_some_and(|t| ahora_ms.saturating_sub(*t) >= VENTANA_LANZAMIENTOS_MS)
        {
            self.lanzamientos.pop_front();
        }
        if self.lanzamientos.len() >= MAX_LANZAMIENTOS {
            return vec![Self::error(
                CodigoError::RateLimited,
                "demasiados lanzamientos; espere un minuto",
            )];
        }
        if self.ventanas.len() >= MAX_VENTANAS {
            return vec![Self::error(
                CodigoError::TooManyWindows,
                "demasiadas ventanas abiertas",
            )];
        }
        self.lanzamientos.push_back(ahora_ms);
        vec![Accion::Lanzar(app)]
    }
}

/// Lleva el rectángulo del marco (coordenadas de genesis-shell) a coordenadas
/// de la pantalla de Windows, sabiendo dónde está la ventana de QEMU y que
/// QEMU escala la imagen manteniendo la proporción y centrada (zoom-to-fit).
pub fn rect_en_windows(qemu: Rect, marco: Rect, pantalla: Tamano) -> Option<Rect> {
    if qemu.w == 0 || qemu.h == 0 || pantalla.w == 0 || pantalla.h == 0 {
        return None;
    }
    let escala = f64::min(
        qemu.w as f64 / pantalla.w as f64,
        qemu.h as f64 / pantalla.h as f64,
    );
    let ox = qemu.x as f64 + (qemu.w as f64 - pantalla.w as f64 * escala) / 2.0;
    let oy = qemu.y as f64 + (qemu.h as f64 - pantalla.h as f64 * escala) / 2.0;
    let a_win = |v: f64, o: f64| ((v - o) / escala).round();
    let x0 = a_win(marco.x as f64, ox).clamp(0.0, pantalla.w as f64);
    let y0 = a_win(marco.y as f64, oy).clamp(0.0, pantalla.h as f64);
    let x1 = a_win(marco.x as f64 + marco.w as f64, ox).clamp(0.0, pantalla.w as f64);
    let y1 = a_win(marco.y as f64 + marco.h as f64, oy).clamp(0.0, pantalla.h as f64);
    if x1 - x0 < 1.0 || y1 - y0 < 1.0 {
        return None;
    }
    Some(Rect {
        x: x0 as i32,
        y: y0 as i32,
        w: (x1 - x0) as u32,
        h: (y1 - y0) as u32,
    })
}

/// Tamaño mínimo del marco de un dominio (lo más pequeño que deja Windows
/// redimensionar una ventana con barra de título es bastante mayor).
pub const MIN_LADO: u32 = 64;

/// Recorta un rectángulo de Windows a la pantalla; None si queda menor que
/// `MIN_LADO` (el agente no puede llevar un marco fuera de la vista ni hacerlo
/// desaparecer: para eso está minimizar).
pub fn recortar(r: Rect, pantalla: Tamano) -> Option<Rect> {
    let x0 = i64::from(r.x).clamp(0, i64::from(pantalla.w));
    let y0 = i64::from(r.y).clamp(0, i64::from(pantalla.h));
    let x1 = (i64::from(r.x) + i64::from(r.w)).clamp(0, i64::from(pantalla.w));
    let y1 = (i64::from(r.y) + i64::from(r.h)).clamp(0, i64::from(pantalla.h));
    if x1 - x0 < i64::from(MIN_LADO) || y1 - y0 < i64::from(MIN_LADO) {
        return None;
    }
    Some(Rect {
        x: x0 as i32,
        y: y0 as i32,
        w: (x1 - x0) as u32,
        h: (y1 - y0) as u32,
    })
}

/// Lo contrario de [`rect_en_windows`]: de píxeles de Windows a píxeles del shell.
pub fn rect_en_shell(qemu: Rect, r: Rect, pantalla: Tamano) -> Option<Rect> {
    if qemu.w == 0 || qemu.h == 0 || pantalla.w == 0 || pantalla.h == 0 {
        return None;
    }
    let escala = f64::min(
        qemu.w as f64 / pantalla.w as f64,
        qemu.h as f64 / pantalla.h as f64,
    );
    let ox = qemu.x as f64 + (qemu.w as f64 - pantalla.w as f64 * escala) / 2.0;
    let oy = qemu.y as f64 + (qemu.h as f64 - pantalla.h as f64 * escala) / 2.0;
    let x0 = (ox + r.x as f64 * escala).round();
    let y0 = (oy + r.y as f64 * escala).round();
    let x1 = (ox + (r.x as f64 + r.w as f64) * escala).round();
    let y1 = (oy + (r.y as f64 + r.h as f64) * escala).round();
    if x1 - x0 < 1.0 || y1 - y0 < 1.0 {
        return None;
    }
    Some(Rect {
        x: x0 as i32,
        y: y0 as i32,
        w: (x1 - x0) as u32,
        h: (y1 - y0) as u32,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const T: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    fn hola(token: &str) -> Vec<u8> {
        format!(r#"{{"type":"hello","version":"{VERSION}","token":"{token}","screen":{{"w":1920,"h":1080}}}}"#).into_bytes()
    }

    fn sesion() -> Conexion {
        let mut c = Conexion::new(T);
        assert!(matches!(
            c.recibir(&hola(T), 0)[0],
            Accion::Enviar(AlAgente::Welcome { .. })
        ));
        c
    }

    #[test]
    fn saludo_correcto_da_el_catalogo() {
        let c = sesion();
        assert!(c.autenticada());
        assert_eq!(c.pantalla(), Some(Tamano { w: 1920, h: 1080 }));
    }

    #[test]
    fn sin_saludo_o_con_token_malo_se_corta() {
        let mut c = Conexion::new(T);
        let r = c.recibir(br#"{"type":"launch_app","app_id":"navegador"}"#, 0);
        assert_eq!(r.last(), Some(&Accion::Cerrar));
        let mut c = Conexion::new(T);
        let malo = T.replace('0', "1");
        assert_eq!(c.recibir(&hola(&malo), 0).last(), Some(&Accion::Cerrar));
        assert!(!c.autenticada());
        // Un anfitrión sin token válido no acepta a nadie (ni con token vacío).
        let mut c = Conexion::new("");
        assert_eq!(c.recibir(&hola(""), 0).last(), Some(&Accion::Cerrar));
    }

    #[test]
    fn version_desconocida_y_campos_de_mas_se_rechazan() {
        let mut c = Conexion::new(T);
        let v2 = String::from_utf8(hola(T)).unwrap().replace("v1", "v2");
        assert_eq!(c.recibir(v2.as_bytes(), 0).last(), Some(&Accion::Cerrar));
        let mut c = sesion();
        let r = c.recibir(
            br#"{"type":"launch_app","app_id":"navegador","from":"vault"}"#,
            0,
        );
        assert!(matches!(
            r[0],
            Accion::Enviar(AlAgente::Error {
                code: CodigoError::BadRequest,
                ..
            })
        ));
    }

    #[test]
    fn solo_lanza_lo_del_catalogo() {
        let mut c = sesion();
        let r = c.recibir(br#"{"type":"launch_app","app_id":"/bin/sh"}"#, 0);
        assert!(matches!(
            r[0],
            Accion::Enviar(AlAgente::Error {
                code: CodigoError::UnknownApp,
                ..
            })
        ));
        let r = c.recibir(br#"{"type":"launch_app","app_id":"navegador"}"#, 0);
        assert!(matches!(&r[0], Accion::Lanzar(a) if a.app_id == "navegador"));
    }

    #[test]
    fn limite_de_lanzamientos_y_de_ventanas() {
        let mut c = sesion();
        let lanzar = br#"{"type":"launch_app","app_id":"navegador"}"#;
        for i in 0..MAX_LANZAMIENTOS as u64 {
            assert!(matches!(c.recibir(lanzar, i)[0], Accion::Lanzar(_)));
        }
        assert!(matches!(
            c.recibir(lanzar, 10)[0],
            Accion::Enviar(AlAgente::Error {
                code: CodigoError::RateLimited,
                ..
            })
        ));
        // Pasado el minuto vuelve a dejar, salvo si hay demasiadas ventanas.
        for id in 0..MAX_VENTANAS as u64 {
            c.ventana_abierta(id);
        }
        let r = c.recibir(lanzar, VENTANA_LANZAMIENTOS_MS + 10);
        assert!(matches!(
            r[0],
            Accion::Enviar(AlAgente::Error {
                code: CodigoError::TooManyWindows,
                ..
            })
        ));
        c.ventana_cerrada(0);
        assert!(matches!(
            c.recibir(lanzar, VENTANA_LANZAMIENTOS_MS + 20)[0],
            Accion::Lanzar(_)
        ));
    }

    #[test]
    fn eventos_solo_de_ventanas_que_existen() {
        let mut c = sesion();
        let ev = br#"{"type":"window_event","id":7,"event":"raise"}"#;
        assert!(matches!(
            c.recibir(ev, 0)[0],
            Accion::Enviar(AlAgente::Error {
                code: CodigoError::UnknownWindow,
                ..
            })
        ));
        c.ventana_abierta(7);
        assert_eq!(
            c.recibir(ev, 0),
            vec![Accion::Ventana {
                id: 7,
                evento: EventoVentana::Raise
            }]
        );
    }

    #[test]
    fn rectangulo_en_coordenadas_de_windows() {
        // QEMU ocupa 3840x2160 desde (0,0) y Windows va a 1920x1080: escala 2.
        let q = Rect {
            x: 0,
            y: 0,
            w: 3840,
            h: 2160,
        };
        let m = Rect {
            x: 1280,
            y: 680,
            w: 1280,
            h: 800,
        };
        assert_eq!(
            rect_en_windows(q, m, Tamano { w: 1920, h: 1080 }),
            Some(Rect {
                x: 640,
                y: 340,
                w: 640,
                h: 400
            })
        );
        // Bandas negras: 1920x1200 en 3840x2160 → escala 1,8 y 192 px a cada lado.
        let r = rect_en_windows(
            q,
            Rect {
                x: 192,
                y: 0,
                w: 3456,
                h: 2160,
            },
            Tamano { w: 1920, h: 1200 },
        );
        assert_eq!(
            r,
            Some(Rect {
                x: 0,
                y: 0,
                w: 1920,
                h: 1200
            })
        );
        // Fuera de la imagen: nada.
        assert_eq!(
            rect_en_windows(
                q,
                Rect {
                    x: 0,
                    y: 0,
                    w: 100,
                    h: 100
                },
                Tamano { w: 1920, h: 1200 }
            ),
            None
        );
    }

    #[test]
    fn mover_solo_ventanas_propias_y_dentro_de_la_pantalla() {
        let mut c = sesion();
        let mv = |x: i32, y: i32, w: u32, h: u32| {
            format!(
                r#"{{"type":"window_moved","id":7,"rect":{{"x":{x},"y":{y},"w":{w},"h":{h}}}}}"#
            )
            .into_bytes()
        };
        assert!(matches!(
            c.recibir(&mv(10, 10, 800, 600), 0)[0],
            Accion::Enviar(AlAgente::Error {
                code: CodigoError::UnknownWindow,
                ..
            })
        ));
        c.ventana_abierta(7);
        assert_eq!(
            c.recibir(&mv(10, 10, 800, 600), 0),
            vec![Accion::Mover {
                id: 7,
                rect: Rect {
                    x: 10,
                    y: 10,
                    w: 800,
                    h: 600
                }
            }]
        );
        // Medio fuera: se recorta a la pantalla (1920x1080).
        assert_eq!(
            c.recibir(&mv(-100, 900, 800, 600), 0),
            vec![Accion::Mover {
                id: 7,
                rect: Rect {
                    x: 0,
                    y: 900,
                    w: 700,
                    h: 180
                }
            }]
        );
        // Fuera del todo o diminuto: no.
        for m in [
            mv(5000, 10, 800, 600),
            mv(10, 10, 20, 600),
            mv(i32::MAX, i32::MAX, u32::MAX, u32::MAX),
        ] {
            assert!(matches!(
                c.recibir(&m, 0)[0],
                Accion::Enviar(AlAgente::Error {
                    code: CodigoError::BadRequest,
                    ..
                })
            ));
        }
    }

    #[test]
    fn de_windows_al_shell_y_vuelta() {
        let q = Rect {
            x: 0,
            y: 0,
            w: 3840,
            h: 2160,
        };
        let p = Tamano { w: 1920, h: 1080 };
        let w = Rect {
            x: 640,
            y: 340,
            w: 640,
            h: 400,
        };
        let sh = rect_en_shell(q, w, p).unwrap();
        assert_eq!(
            sh,
            Rect {
                x: 1280,
                y: 680,
                w: 1280,
                h: 800
            }
        );
        assert_eq!(rect_en_windows(q, sh, p), Some(w));
        // Con bandas negras (Windows 1920x1200).
        let p2 = Tamano { w: 1920, h: 1200 };
        let sh2 = rect_en_shell(q, w, p2).unwrap();
        assert_eq!(sh2.x, 192 + 1152);
        assert_eq!(rect_en_windows(q, sh2, p2), Some(w));
    }

    #[test]
    fn el_anfitrion_no_manda_nada_que_no_sea_metadato() {
        let m = AlAgente::WindowOpened {
            id: 1,
            app_id: "navegador".into(),
            name: "Chrome (aislado)".into(),
            domain: genesis_common::Domain::Disposable,
            color: "#e8590c".into(),
            rect: Rect {
                x: 0,
                y: 0,
                w: 1,
                h: 1,
            },
        };
        let j = serde_json::to_string(&m).unwrap();
        assert!(j.len() < 300, "{j}");
        assert!(j.contains(r#""type":"window_opened""#));
    }

    /// Fuzzing determinista: bytes al azar y mutaciones de mensajes válidos no
    /// deben hacer entrar en pánico ni autenticar sin token.
    #[test]
    fn fuzz_no_entra_en_panico_ni_autentica() {
        let mut x: u64 = 0x9e37_79b9_7f4a_7c15;
        let mut azar = || {
            x ^= x << 13;
            x ^= x >> 7;
            x ^= x << 17;
            x
        };
        let base: Vec<Vec<u8>> = vec![
            hola(T),
            br#"{"type":"launch_app","app_id":"navegador"}"#.to_vec(),
            br#"{"type":"window_event","id":1,"event":"close"}"#.to_vec(),
            br#"{"type":"ping"}"#.to_vec(),
        ];
        for i in 0..20_000 {
            let mut m = base[i % base.len()].clone();
            for _ in 0..(azar() % 6) {
                if m.is_empty() {
                    break;
                }
                let p = (azar() as usize) % m.len();
                match azar() % 3 {
                    0 => m[p] = azar() as u8,
                    1 => {
                        m.remove(p);
                    }
                    _ => m.insert(p, azar() as u8),
                }
            }
            let mut c = Conexion::new(T);
            let _ = c.recibir(&m, i as u64);
            if c.autenticada() {
                // Solo autentica un saludo con el token exacto.
                let v: DelAgente = serde_json::from_slice(&m).unwrap();
                assert!(matches!(v, DelAgente::Hello { ref token, .. } if token == T));
            }
            let mut s = sesion();
            let _ = s.recibir(&m, i as u64);
        }
        // Tramas: longitudes absurdas no reservan memoria ni entran en pánico.
        for _ in 0..2_000 {
            let mut b = (azar() as u32).to_be_bytes().to_vec();
            b.extend((0..(azar() % 64)).map(|_| azar() as u8));
            let _ = genesis_common::read_frame(&mut b.as_slice());
        }
    }
}
