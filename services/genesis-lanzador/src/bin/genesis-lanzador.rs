//! genesis-lanzador — servicio del anfitrión para el agente de Windows
//! (`genesis.sesion/v1`, ver la documentación de la biblioteca).
//!
//! Escucha por vsock (producto) o por TCP en loopback (laboratorio). Por cada
//! `LaunchApp` aceptado abre `genesis-navegador --shell --estado`, espera a que
//! su marco aparezca en genesis-shell y manda a Windows el rectángulo de la
//! ventana testigo. Los eventos del testigo (al frente, minimizar, restaurar,
//! cerrar) se traducen en órdenes a genesis-shell o en cerrar la sesión.
//!
//! Descargas: genesis-navegador avisa de cada fichero que ha pasado la
//! cuarentena y el antivirus; el lanzador lo ofrece a Windows y, si el usuario
//! lo acepta, lo manda por trozos para que el agente lo guarde con los permisos
//! del propio usuario (nunca con los de SYSTEM, que una unión de directorios
//! podría desviar).
//!
//! Uso:
//!   genesis-lanzador [--vsock PUERTO | --tcp 127.0.0.1:PUERTO] [--cid 3]
//!                    [--token FICHERO] [--navegador ORDEN] [--shell-ipc SOCKET]

use genesis_common::{read_frame, write_frame};
use genesis_lanzador::{
    base64, rect_en_shell, rect_en_windows, Accion, AlAgente, Analisis, App, CodigoError, Conexion,
    Descarga, EventoVentana, Rect, Tamano, PUERTO_VSOCK, TROZO_DESCARGA,
};
use serde_json::Value;
use std::collections::HashMap;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{self, Receiver, SyncSender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

trait Flujo: Read + Write + Send {
    fn clonar(&self) -> io::Result<Box<dyn Flujo>>;
}

impl Flujo for TcpStream {
    fn clonar(&self) -> io::Result<Box<dyn Flujo>> {
        Ok(Box::new(self.try_clone()?))
    }
}

impl Flujo for std::fs::File {
    fn clonar(&self) -> io::Result<Box<dyn Flujo>> {
        Ok(Box::new(self.try_clone()?))
    }
}

/// vsock con las llamadas del sistema de la libc (que ya enlaza std), sin
/// dependencias nuevas. `sockaddr_vm` según linux/vm_sockets.h.
mod vsock {
    use std::fs::File;
    use std::io;
    use std::os::fd::{AsRawFd, FromRawFd};

    const AF_VSOCK: i32 = 40;
    const SOCK_STREAM: i32 = 1;
    const SOCK_CLOEXEC: i32 = 0o2000000;
    const VMADDR_CID_ANY: u32 = u32::MAX;

    #[repr(C)]
    #[derive(Default)]
    struct SockaddrVm {
        family: u16,
        reserved1: u16,
        port: u32,
        cid: u32,
        zero: [u8; 4],
    }

    extern "C" {
        fn socket(domain: i32, ty: i32, protocol: i32) -> i32;
        fn bind(fd: i32, addr: *const SockaddrVm, len: u32) -> i32;
        fn listen(fd: i32, backlog: i32) -> i32;
        fn accept4(fd: i32, addr: *mut SockaddrVm, len: *mut u32, flags: i32) -> i32;
    }

    pub struct Escucha(File);

    pub fn escuchar(puerto: u32) -> io::Result<Escucha> {
        // SAFETY: llamadas de la libc con argumentos válidos; el descriptor pasa
        // a ser propiedad de un File, que lo cierra al soltarse.
        unsafe {
            let fd = socket(AF_VSOCK, SOCK_STREAM | SOCK_CLOEXEC, 0);
            if fd < 0 {
                return Err(io::Error::last_os_error());
            }
            let f = File::from_raw_fd(fd);
            let a = SockaddrVm {
                family: AF_VSOCK as u16,
                port: puerto,
                cid: VMADDR_CID_ANY,
                ..Default::default()
            };
            if bind(fd, &a, std::mem::size_of::<SockaddrVm>() as u32) < 0 || listen(fd, 4) < 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(Escucha(f))
        }
    }

    impl Escucha {
        /// Acepta una conexión y devuelve también el CID del otro extremo.
        pub fn aceptar(&self) -> io::Result<(File, u32)> {
            let mut a = SockaddrVm::default();
            let mut n = std::mem::size_of::<SockaddrVm>() as u32;
            // SAFETY: `a` y `n` son válidos durante la llamada.
            let fd = unsafe { accept4(self.0.as_raw_fd(), &mut a, &mut n, SOCK_CLOEXEC) };
            if fd < 0 {
                return Err(io::Error::last_os_error());
            }
            // SAFETY: accept4 devuelve un descriptor nuevo y nuestro.
            Ok((unsafe { File::from_raw_fd(fd) }, a.cid))
        }
    }
}

extern "C" {
    fn kill(pid: i32, sig: i32) -> i32;
}
const SIGTERM: i32 = 15;

struct Opciones {
    vsock: Option<u32>,
    tcp: Option<SocketAddr>,
    cid: u32,
    token: PathBuf,
    navegador: PathBuf,
    shell_ipc: PathBuf,
    /// Cuánto esperar a que el marco aparezca en genesis-shell.
    espera_marco: Duration,
    /// Tener una sesión de reserva ya arrancada (abre al instante).
    reserva: bool,
}

const USO: &str = "uso: genesis-lanzador [--vsock PUERTO | --tcp 127.0.0.1:PUERTO] [--cid N] [--token FICHERO] [--navegador ORDEN] [--shell-ipc SOCKET] [--sin-reserva]";

fn opciones() -> Result<Opciones, String> {
    let run = std::env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/run/user/1000".into());
    let mut o = Opciones {
        vsock: None,
        tcp: None,
        cid: 3,
        token: PathBuf::from(&run).join("genesis/token"),
        navegador: PathBuf::from("/usr/local/bin/genesis-navegador"),
        shell_ipc: PathBuf::from(&run).join("genesis-shell/ipc.sock"),
        espera_marco: Duration::from_secs(15),
        reserva: true,
    };
    let mut a = std::env::args().skip(1);
    while let Some(x) = a.next() {
        let mut valor = || a.next().ok_or(format!("falta el valor de {x}"));
        match x.as_str() {
            "--vsock" => o.vsock = Some(valor()?.parse().map_err(|_| "puerto vsock no válido")?),
            "--tcp" => {
                let d: SocketAddr = valor()?.parse().map_err(|_| "dirección TCP no válida")?;
                if !d.ip().is_loopback() {
                    return Err("el modo TCP (laboratorio) solo escucha en loopback".into());
                }
                o.tcp = Some(d);
            }
            "--cid" => o.cid = valor()?.parse().map_err(|_| "CID no válido")?,
            "--token" => o.token = valor()?.into(),
            "--navegador" => o.navegador = valor()?.into(),
            "--shell-ipc" => o.shell_ipc = valor()?.into(),
            "--sin-reserva" => o.reserva = false,
            "--espera-marco-ms" => {
                o.espera_marco =
                    Duration::from_millis(valor()?.parse().map_err(|_| "espera no válida")?)
            }
            "-h" | "--help" => return Err(USO.into()),
            _ => return Err(format!("opción desconocida: {x}\n{USO}")),
        }
    }
    if o.vsock.is_none() && o.tcp.is_none() {
        o.vsock = Some(PUERTO_VSOCK);
    }
    Ok(o)
}

fn ahora_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Token del arranque actual de la VM (lo escribe genesis-windows, 0600).
fn leer_token(f: &Path) -> String {
    std::fs::read_to_string(f)
        .map(|s| s.trim().to_string())
        .unwrap_or_default()
}

struct Ventana {
    sesion_pid: u32,
    marco_pid: u32,
}

type Ventanas = Arc<Mutex<HashMap<u64, Ventana>>>;

fn swaymsg(ipc: &Path, args: &[&str]) -> Option<String> {
    let out = Command::new("swaymsg")
        .arg("-s")
        .arg(ipc)
        .args(args)
        .output()
        .ok()?;
    out.status
        .success()
        .then(|| String::from_utf8_lossy(&out.stdout).into_owned())
}

fn rect_de(n: &Value) -> Option<Rect> {
    let r = n.get("rect")?;
    Some(Rect {
        x: r.get("x")?.as_i64()? as i32,
        y: r.get("y")?.as_i64()? as i32,
        w: r.get("width")?.as_u64()? as u32,
        h: r.get("height")?.as_u64()? as u32,
    })
}

fn buscar<'a>(n: &'a Value, f: &dyn Fn(&Value) -> bool) -> Option<&'a Value> {
    if f(n) {
        return Some(n);
    }
    for clave in ["nodes", "floating_nodes"] {
        if let Some(hijos) = n.get(clave).and_then(Value::as_array) {
            for h in hijos {
                if let Some(x) = buscar(h, f) {
                    return Some(x);
                }
            }
        }
    }
    None
}

/// Rectángulos (ventana de Windows, marco del dominio) en genesis-shell.
fn rects_en_shell(ipc: &Path, marco_pid: u32) -> Option<(Rect, Rect)> {
    let arbol: Value = serde_json::from_str(&swaymsg(ipc, &["-t", "get_tree", "-r"])?).ok()?;
    let marco = buscar(&arbol, &|n| {
        n.get("pid").and_then(Value::as_u64) == Some(marco_pid as u64)
    })?;
    let qemu = buscar(&arbol, &|n| {
        n.get("app_id")
            .and_then(Value::as_str)
            .is_some_and(|a| a.starts_with("qemu"))
            || n.get("name")
                .and_then(Value::as_str)
                .is_some_and(|a| a.starts_with("QEMU"))
    })?;
    Some((rect_de(qemu)?, rect_de(marco)?))
}

/// ¿Está el marco a la vista (no en el scratchpad)? `None` si no se encuentra.
fn marco_visible(ipc: &Path, marco_pid: u32) -> Option<bool> {
    let arbol: Value = serde_json::from_str(&swaymsg(ipc, &["-t", "get_tree", "-r"])?).ok()?;
    let marco = buscar(&arbol, &|n| {
        n.get("pid").and_then(Value::as_u64) == Some(marco_pid as u64)
    })?;
    marco.get("visible").and_then(Value::as_bool)
}

fn rect_por_defecto(p: Tamano) -> Rect {
    Rect {
        x: (p.w / 6) as i32,
        y: (p.h / 6) as i32,
        w: p.w * 2 / 3,
        h: p.h * 2 / 3,
    }
}

/// Una sesión de genesis-navegador en marcha y sus avisos JSON.
struct Proceso {
    hijo: Child,
    avisos: Receiver<Value>,
}

/// Sesión de reserva: VM ya arrancada con Chrome abierto y el marco oculto en
/// el scratchpad de genesis-shell, para que «Chrome (aislado)» aparezca al
/// instante. Cuesta la memoria de una VM (2 GiB); --sin-reserva la quita.
type Reserva = Arc<Mutex<Option<Proceso>>>;

fn arrancar(o: &Opciones, oculto: bool) -> io::Result<Proceso> {
    let mut args = vec!["--shell", "--estado"];
    if oculto {
        args.push("--oculto");
    }
    let mut hijo = Command::new(&o.navegador)
        .args(&args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .spawn()?;
    let salida = hijo.stdout.take();
    let (tx, avisos) = mpsc::channel();
    std::thread::spawn(move || {
        if let Some(s) = salida {
            for linea in BufReader::new(s).lines().map_while(Result::ok) {
                if let Ok(v) = serde_json::from_str::<Value>(&linea) {
                    if tx.send(v).is_err() {
                        break;
                    }
                }
            }
        }
    });
    Ok(Proceso { hijo, avisos })
}

/// Prepara una sesión de reserva al cabo de `tras` si no hay ninguna.
fn reponer_reserva(o: Arc<Opciones>, reserva: Reserva, tras: Duration) {
    if !o.reserva {
        return;
    }
    std::thread::spawn(move || {
        std::thread::sleep(tras);
        let mut r = reserva.lock().unwrap();
        if r.is_none() {
            match arrancar(&o, true) {
                Ok(p) => {
                    eprintln!(
                        "genesis-lanzador: sesión de reserva preparada (PID {})",
                        p.hijo.id()
                    );
                    *r = Some(p);
                }
                Err(e) => eprintln!("genesis-lanzador: no se pudo preparar la reserva: {e}"),
            }
        }
    });
}

/// La reserva si sigue viva; si se murió (Chrome cerrado por su cuenta), se recoge.
fn tomar_reserva(reserva: &Reserva) -> Option<Proceso> {
    let mut p = reserva.lock().unwrap().take()?;
    match p.hijo.try_wait() {
        Ok(None) => Some(p),
        _ => {
            let _ = p.hijo.wait();
            None
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn lanzar(
    app: App,
    id: u64,
    o: &Arc<Opciones>,
    reserva: &Reserva,
    tx: SyncSender<AlAgente>,
    con: Arc<Mutex<Conexion>>,
    ventanas: Ventanas,
) {
    let (mut p, de_reserva) = match tomar_reserva(reserva) {
        Some(p) => (p, true),
        None => match arrancar(o, false) {
            Ok(p) => (p, false),
            Err(e) => {
                eprintln!(
                    "genesis-lanzador: no se pudo abrir {}: {e}",
                    o.navegador.display()
                );
                let _ = tx.send(AlAgente::Error {
                    code: CodigoError::LaunchFailed,
                    message: "no se pudo abrir".into(),
                });
                return;
            }
        },
    };
    // La siguiente reserva, cuando esta ventana ya esté abierta (que no compitan).
    reponer_reserva(o.clone(), reserva.clone(), Duration::from_secs(20));
    let sesion_pid = p.hijo.id();
    let ipc = o.shell_ipc.clone();
    let espera = o.espera_marco;
    std::thread::spawn(move || {
        let mut abierta = false;
        for v in p.avisos.iter() {
            match v.get("evento").and_then(Value::as_str) {
                Some("marco") if !abierta => {
                    let Some(marco_pid) = v.get("pid").and_then(Value::as_u64).map(|p| p as u32)
                    else {
                        continue;
                    };
                    if de_reserva {
                        let c = format!("[pid={marco_pid}]");
                        let _ = swaymsg(
                            &ipc,
                            &[&format!(
                                "{c} scratchpad show; {c} resize set width 1280 px height 800 px; \
                                 {c} move position center; {c} focus"
                            )],
                        );
                    }
                    let pantalla = con
                        .lock()
                        .unwrap()
                        .pantalla()
                        .unwrap_or(Tamano { w: 1920, h: 1080 });
                    // El marco tarda un poco en aparecer en genesis-shell.
                    let t0 = Instant::now();
                    let mut rect = None;
                    while rect.is_none() && t0.elapsed() < espera {
                        rect = rects_en_shell(&ipc, marco_pid)
                            .and_then(|(q, m)| rect_en_windows(q, m, pantalla));
                        if rect.is_none() {
                            std::thread::sleep(Duration::from_millis(100));
                        }
                    }
                    ventanas.lock().unwrap().insert(
                        id,
                        Ventana {
                            sesion_pid,
                            marco_pid,
                        },
                    );
                    con.lock().unwrap().ventana_abierta(id);
                    abierta = true;
                    let _ = tx.send(AlAgente::WindowOpened {
                        id,
                        app_id: app.app_id.clone(),
                        name: app.name.clone(),
                        domain: app.domain,
                        color: app.color.clone(),
                        rect: rect.unwrap_or_else(|| rect_por_defecto(pantalla)),
                    });
                    eprintln!(
                        "genesis-lanzador: ventana {id} abierta (marco {marco_pid}{})",
                        if de_reserva { ", de la reserva" } else { "" }
                    );
                }
                Some("descarga") => avisar_descarga(&v, &con, &tx),
                Some("fin") => break,
                _ => {}
            }
        }
        let _ = p.hijo.wait();
        ventanas.lock().unwrap().remove(&id);
        con.lock().unwrap().ventana_cerrada(id);
        if abierta {
            let _ = tx.send(AlAgente::WindowClosed { id });
        }
        eprintln!("genesis-lanzador: sesión {id} terminada");
    });
}

/// Carpeta de la cuarentena de genesis-navegador (la misma que `cuarentena_defecto()`).
fn cuarentena() -> Option<PathBuf> {
    let datos = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/share")))?;
    Some(datos.join("genesis/cuarentena"))
}

/// Un aviso `descarga` de genesis-navegador → `download_ready` o `download_blocked`.
fn avisar_descarga(v: &Value, con: &Mutex<Conexion>, tx: &SyncSender<AlAgente>) {
    let texto = |k: &str| v.get(k).and_then(Value::as_str).unwrap_or("");
    let nombre = texto("fichero");
    match texto("analisis") {
        "infectado" => {
            eprintln!("genesis-lanzador: descarga bloqueada por el antivirus: {nombre}");
            let _ = tx.send(AlAgente::DownloadBlocked {
                name: genesis_lanzador::nombre_windows(nombre),
                threat: texto("amenaza")
                    .chars()
                    .filter(|c| !c.is_control())
                    .take(120)
                    .collect(),
            });
        }
        a @ ("limpio" | "sin-antivirus" | "sin-analizar") => {
            // Solo ficheros de la cuarentena: el lanzador no lee nada más.
            let ruta = Path::new(texto("ruta"));
            let dentro = cuarentena()
                .and_then(|q| q.canonicalize().ok())
                .zip(ruta.canonicalize().ok())
                .is_some_and(|(q, r)| r.starts_with(q) && r == ruta);
            let Some(bytes) = v.get("bytes").and_then(Value::as_u64) else {
                return;
            };
            if !dentro {
                eprintln!("genesis-lanzador: descarga fuera de la cuarentena, no se ofrece");
                return;
            }
            let scan = if a == "limpio" {
                Analisis::Clean
            } else {
                Analisis::Unscanned
            };
            let m = con.lock().unwrap().ofrecer_descarga(
                texto("ruta"),
                nombre,
                bytes,
                texto("sha256"),
                scan,
            );
            if let Some(m) = m {
                eprintln!(
                    "genesis-lanzador: descarga ofrecida a Windows: {nombre} ({bytes} bytes, {a})"
                );
                let _ = tx.send(m);
            }
        }
        _ => {}
    }
}

/// Manda una descarga aceptada por trozos. El agente comprueba el tamaño y el
/// SHA-256 anunciados; si algo no cuadra aquí, se aborta.
fn entregar(d: Descarga, tx: SyncSender<AlAgente>) {
    use std::os::unix::fs::OpenOptionsExt;
    const O_NOFOLLOW: i32 = 0o400000;
    std::thread::spawn(move || {
        let r = (|| -> io::Result<()> {
            let mut f = std::fs::OpenOptions::new()
                .read(true)
                .custom_flags(O_NOFOLLOW)
                .open(&d.ruta)?;
            if f.metadata()?.len() != d.bytes {
                return Err(io::Error::other("el tamaño ha cambiado"));
            }
            let mut buf = vec![0u8; TROZO_DESCARGA];
            let mut offset = 0u64;
            loop {
                let n = f.read(&mut buf)?;
                if n == 0 {
                    break;
                }
                if offset + n as u64 > d.bytes {
                    return Err(io::Error::other("el fichero ha crecido"));
                }
                let m = AlAgente::DownloadChunk {
                    id: d.id,
                    offset,
                    data: base64(&buf[..n]),
                };
                tx.send(m)
                    .map_err(|_| io::Error::other("agente desconectado"))?;
                offset += n as u64;
            }
            if offset != d.bytes {
                return Err(io::Error::other("el fichero ha menguado"));
            }
            Ok(())
        })();
        match r {
            Ok(()) => {
                eprintln!(
                    "genesis-lanzador: descarga {} entregada a Windows ({} bytes)",
                    d.nombre, d.bytes
                );
                let _ = tx.send(AlAgente::DownloadEnd { id: d.id });
            }
            Err(e) => {
                eprintln!("genesis-lanzador: no se pudo entregar {}: {e}", d.nombre);
                let _ = tx.send(AlAgente::DownloadAborted { id: d.id });
            }
        }
    });
}

/// Si genesis-shell desaparece, el lanzador cierra sus sesiones (y la reserva)
/// y sale: no deja VM huérfanas ni el puerto vsock ocupado para el siguiente.
fn vigilar_shell(o: Arc<Opciones>, reserva: Reserva, ventanas: Ventanas) {
    std::thread::spawn(move || {
        let mut fallos = 0;
        loop {
            std::thread::sleep(Duration::from_secs(5));
            if swaymsg(&o.shell_ipc, &["-t", "get_version"]).is_some() {
                fallos = 0;
                continue;
            }
            fallos += 1;
            if fallos < 3 {
                continue;
            }
            eprintln!("genesis-lanzador: genesis-shell ya no está; cierro las sesiones y salgo");
            let mut pids: Vec<u32> = ventanas
                .lock()
                .unwrap()
                .values()
                .map(|v| v.sesion_pid)
                .collect();
            if let Some(p) = reserva.lock().unwrap().as_ref() {
                pids.push(p.hijo.id());
            }
            for pid in pids {
                // SAFETY: SIGTERM a hijos nuestros; genesis-navegador apaga su VM y borra la sesión.
                unsafe { kill(pid as i32, SIGTERM) };
            }
            std::thread::sleep(Duration::from_secs(25));
            std::process::exit(0);
        }
    });
}

/// Lleva el marco al área de cliente del testigo (arrastrar, redimensionar o
/// maximizar en Windows). `r` viene ya recortado a la pantalla de Windows.
fn mover(o: &Opciones, ventanas: &Ventanas, id: u64, r: Rect, pantalla: Option<Tamano>) {
    let Some(marco) = ventanas.lock().unwrap().get(&id).map(|v| v.marco_pid) else {
        return;
    };
    let Some(pantalla) = pantalla else {
        return;
    };
    let Some(d) =
        rects_en_shell(&o.shell_ipc, marco).and_then(|(q, _)| rect_en_shell(q, r, pantalla))
    else {
        return;
    };
    let c = format!("[pid={marco}]");
    let _ = swaymsg(
        &o.shell_ipc,
        &[&format!(
            "{c} resize set width {} px height {} px; {c} move position {} px {} px",
            d.w, d.h, d.x, d.y
        )],
    );
}

fn evento(o: &Opciones, ventanas: &Ventanas, id: u64, ev: EventoVentana) {
    let Some((sesion, marco)) = ventanas
        .lock()
        .unwrap()
        .get(&id)
        .map(|v| (v.sesion_pid, v.marco_pid))
    else {
        return;
    };
    let c = format!("[pid={marco}]");
    // «scratchpad show» alterna (si ya se ve, lo esconde): se mira antes.
    let visible = marco_visible(&o.shell_ipc, marco);
    let ipc = &o.shell_ipc;
    match ev {
        EventoVentana::Raise | EventoVentana::Restore => {
            if visible == Some(false) {
                let _ = swaymsg(ipc, &[&format!("{c} scratchpad show")]);
            }
            let _ = swaymsg(ipc, &[&format!("{c} focus")]);
        }
        EventoVentana::Uncovered => {
            eprintln!("genesis-lanzador: ventana {id} a la vista en Windows");
            if visible == Some(false) {
                // Reaparece donde estaba; el foco sigue en Windows.
                let _ = swaymsg(ipc, &[&format!("{c} scratchpad show; [app_id=qemu] focus")]);
            }
        }
        EventoVentana::Minimize | EventoVentana::Covered => {
            if ev == EventoVentana::Covered {
                eprintln!(
                    "genesis-lanzador: ventana {id} tapada en Windows (marco visible: {visible:?})"
                );
            }
            if visible == Some(true) {
                let _ = swaymsg(ipc, &[&format!("{c} move scratchpad")]);
            }
        }
        EventoVentana::Close => {
            // SAFETY: kill a un hijo nuestro con SIGTERM; genesis-navegador
            // apaga la VM y borra la sesión al recibirla.
            unsafe { kill(sesion as i32, SIGTERM) };
        }
    }
}

fn atender(
    flujo: Box<dyn Flujo>,
    o: Arc<Opciones>,
    reserva: Reserva,
    ventanas: Ventanas,
    contador: Arc<AtomicU64>,
) {
    let Ok(mut escritura) = flujo.clonar() else {
        return;
    };
    let mut lectura = flujo;
    let con = Arc::new(Mutex::new(Conexion::new(leer_token(&o.token))));
    // Acotado: los trozos de una descarga esperan al agente en vez de llenar la memoria.
    let (tx, rx) = mpsc::sync_channel::<AlAgente>(32);
    let escritor = std::thread::spawn(move || {
        for m in rx {
            let Ok(j) = serde_json::to_vec(&m) else {
                continue;
            };
            if write_frame(&mut escritura, &j).is_err() {
                break;
            }
        }
    });
    loop {
        let trama = match read_frame(&mut lectura) {
            Ok(Some(t)) => t,
            Ok(None) => break,
            Err(e) => {
                eprintln!("genesis-lanzador: trama no válida: {e}");
                break;
            }
        };
        let acciones = con.lock().unwrap().recibir(&trama, ahora_ms());
        let mut cerrar = false;
        for a in acciones {
            match a {
                Accion::Enviar(m) => {
                    let _ = tx.send(m);
                }
                Accion::Cerrar => cerrar = true,
                Accion::Lanzar(app) => {
                    let id = contador.fetch_add(1, Ordering::Relaxed);
                    lanzar(
                        app,
                        id,
                        &o,
                        &reserva,
                        tx.clone(),
                        con.clone(),
                        ventanas.clone(),
                    );
                }
                Accion::Ventana { id, evento: ev } => evento(&o, &ventanas, id, ev),
                Accion::Mover { id, rect } => {
                    let p = con.lock().unwrap().pantalla();
                    mover(&o, &ventanas, id, rect, p)
                }
                Accion::Entregar(d) => entregar(d, tx.clone()),
            }
        }
        if cerrar {
            break;
        }
    }
    drop(tx);
    let _ = escritor.join();
    eprintln!("genesis-lanzador: agente desconectado");
}

fn main() {
    let o = match opciones() {
        Ok(o) => Arc::new(o),
        Err(e) => {
            eprintln!("genesis-lanzador: {e}");
            std::process::exit(2);
        }
    };
    let ventanas: Ventanas = Arc::default();
    let contador = Arc::new(AtomicU64::new(1));
    let reserva: Reserva = Arc::default();
    if let Some(d) = o.tcp {
        let l = TcpListener::bind(d).unwrap_or_else(|e| {
            eprintln!("genesis-lanzador: no puedo escuchar en {d}: {e}");
            std::process::exit(1)
        });
        eprintln!("genesis-lanzador: escuchando en tcp://{d} (laboratorio)");
        for c in l.incoming().map_while(Result::ok) {
            let (o, r, v, n) = (
                o.clone(),
                reserva.clone(),
                ventanas.clone(),
                contador.clone(),
            );
            std::thread::spawn(move || atender(Box::new(c), o, r, v, n));
        }
    } else if let Some(p) = o.vsock {
        let l = vsock::escuchar(p).unwrap_or_else(|e| {
            eprintln!("genesis-lanzador: no puedo escuchar en vsock:{p}: {e}");
            std::process::exit(1)
        });
        eprintln!(
            "genesis-lanzador: escuchando en vsock://*:{p}; solo se acepta el CID {}",
            o.cid
        );
        // Producto (dentro de genesis-shell): vigilar el shell y preparar la
        // reserva cuando Windows ya haya arrancado.
        vigilar_shell(o.clone(), reserva.clone(), ventanas.clone());
        reponer_reserva(o.clone(), reserva.clone(), Duration::from_secs(30));
        loop {
            match l.aceptar() {
                Ok((f, cid)) if cid == o.cid => {
                    let (o, r, v, n) = (
                        o.clone(),
                        reserva.clone(),
                        ventanas.clone(),
                        contador.clone(),
                    );
                    std::thread::spawn(move || atender(Box::new(f), o, r, v, n));
                }
                Ok((_, cid)) => eprintln!("genesis-lanzador: conexión rechazada del CID {cid}"),
                Err(e) => {
                    eprintln!("genesis-lanzador: accept: {e}");
                    std::thread::sleep(Duration::from_millis(200));
                }
            }
        }
    }
}
