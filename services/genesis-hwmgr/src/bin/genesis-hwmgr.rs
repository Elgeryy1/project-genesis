//! Servidor de laboratorio del Hardware Management Service.
//!
//! **Solo laboratorio.** Escucha en TCP de bucle local y atribuye todas las
//! conexiones al dominio indicado con `--principal`, porque TCP no autentica a
//! nadie. En el producto el transporte es vsock y la identidad sale del CID que
//! asigna el anfitrión (ADR-0005); este binario no debe exponerse fuera de
//! 127.0.0.1.
//!
//! Uso:
//!   genesis-hwmgr --profile configs/hardware/ga403wp.json [--listen 127.0.0.1:47800]
//!                 [--principal personal] [--boot-id 1] [--state estado.json]
//!                 [--backend sim | --backend sysfs --sysfs-root /sys (--allow-hardware-writes | --read-only)]
//!
//! Con `--read-only`, el backend sysfs solo lee: las escrituras se rechazan
//! (`not_available`) y el firmware no se toca.

use genesis_common::{read_frame, write_frame, Domain, FrameError, Principal};
use genesis_hwmgr::audit::JsonLinesAudit;
use genesis_hwmgr::backend::{
    readonly::ReadOnlyBackend, sim::SimBackend, sysfs::SysfsBackend, HardwareBackend,
};
use genesis_hwmgr::profile::HardwareProfile;
use genesis_hwmgr::service::{HardwareManager, Settings};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

struct Args {
    profile: PathBuf,
    listen: SocketAddr,
    principal: Domain,
    boot_id: u64,
    state: Option<PathBuf>,
    backend: String,
    sysfs_root: PathBuf,
    allow_writes: bool,
    read_only: bool,
}

fn usage(msg: &str) -> ! {
    eprintln!("genesis-hwmgr: {msg}");
    eprintln!("uso: genesis-hwmgr --profile <perfil.json> [--listen 127.0.0.1:47800] [--principal personal] [--boot-id 1] [--state <fichero>] [--backend sim|sysfs] [--sysfs-root /sys] [--allow-hardware-writes | --read-only]");
    std::process::exit(2)
}

fn parse_args() -> Args {
    let mut a = Args {
        profile: PathBuf::new(),
        listen: "127.0.0.1:47800".parse().unwrap(),
        principal: Domain::Personal,
        boot_id: 1,
        state: None,
        backend: "sim".into(),
        sysfs_root: PathBuf::from("/sys"),
        allow_writes: false,
        read_only: false,
    };
    let mut it = std::env::args().skip(1);
    while let Some(k) = it.next() {
        let mut val = || {
            it.next()
                .unwrap_or_else(|| usage(&format!("falta el valor de {k}")))
        };
        match k.as_str() {
            "--profile" => a.profile = val().into(),
            "--listen" => {
                a.listen = val()
                    .parse()
                    .unwrap_or_else(|_| usage("dirección no válida"))
            }
            "--principal" => {
                let v = val();
                a.principal = serde_json::from_value(serde_json::Value::String(v.clone()))
                    .unwrap_or_else(|_| usage(&format!("dominio desconocido {v}")))
            }
            "--boot-id" => {
                a.boot_id = val()
                    .parse()
                    .unwrap_or_else(|_| usage("--boot-id debe ser un entero"))
            }
            "--state" => a.state = Some(val().into()),
            "--backend" => a.backend = val(),
            "--sysfs-root" => a.sysfs_root = val().into(),
            "--allow-hardware-writes" => a.allow_writes = true,
            "--read-only" => a.read_only = true,
            "-h" | "--help" => usage("ayuda"),
            other => usage(&format!("argumento desconocido {other}")),
        }
    }
    if a.profile.as_os_str().is_empty() {
        usage("falta --profile");
    }
    if !a.listen.ip().is_loopback() {
        usage("el servidor de laboratorio solo escucha en bucle local");
    }
    a
}

fn load_settings(path: &Option<PathBuf>) -> Option<Settings> {
    let p = path.as_ref()?;
    let s = std::fs::read_to_string(p).ok()?;
    match serde_json::from_str(&s) {
        Ok(v) => Some(v),
        Err(e) => {
            eprintln!(
                "genesis-hwmgr: ajustes ilegibles en {}: {e}; se usan los de fábrica",
                p.display()
            );
            None
        }
    }
}

/// Escritura atómica: fichero temporal y renombrado.
fn save_settings(path: &PathBuf, s: &Settings) {
    let tmp = path.with_extension("tmp");
    let ok = serde_json::to_vec_pretty(s)
        .ok()
        .map(|b| std::fs::write(&tmp, b).is_ok() && std::fs::rename(&tmp, path).is_ok())
        .unwrap_or(false);
    if !ok {
        eprintln!(
            "genesis-hwmgr: no se pudieron guardar los ajustes en {}",
            path.display()
        );
    }
}

fn serve<B: HardwareBackend + 'static>(args: Args, profile: HardwareProfile, backend: B) {
    let audit = JsonLinesAudit(std::io::stderr());
    let mut settings = load_settings(&args.state);
    // Unos ajustes fuera de los límites del perfil (perfil anterior más amplio
    // o fichero manipulado) no dejan el equipo sin servicio: se descartan, se
    // avisa y se arranca con los de fábrica (HARDWARE_API.md §12).
    if let Some(s) = &settings {
        if let Err(e) = s.check(&profile) {
            eprintln!(
                "genesis-hwmgr: ajustes guardados fuera de los límites del perfil ({}); se usan los de fábrica",
                e.message
            );
            settings = None;
        }
    }
    let mut mgr = match HardwareManager::new(profile, backend, Box::new(audit), settings) {
        Ok(m) => m,
        Err(e) => usage(&format!("no se pudo iniciar el servicio: {}", e.message)),
    };
    let t0 = Instant::now();
    let now = move || t0.elapsed().as_millis() as u64;
    if args.read_only {
        mgr.startup_read_only(now());
    } else if let Err(e) = mgr.startup(now()) {
        eprintln!("genesis-hwmgr: al aplicar los ajustes: {}", e.message);
    }
    let mgr = Arc::new(Mutex::new(mgr));

    {
        let mgr = Arc::clone(&mgr);
        let state = args.state.clone();
        std::thread::spawn(move || loop {
            std::thread::sleep(Duration::from_secs(1));
            let mut m = mgr.lock().expect("estado envenenado");
            m.tick(now());
            if m.take_dirty() {
                if let Some(p) = &state {
                    save_settings(p, m.settings());
                }
            }
        });
    }

    let listener = TcpListener::bind(args.listen)
        .unwrap_or_else(|e| usage(&format!("no se pudo escuchar: {e}")));
    eprintln!(
        "genesis-hwmgr: escuchando en {} como dominio {} (solo laboratorio)",
        args.listen, args.principal
    );
    // Todas las conexiones son del mismo «arranque» simulado, como las de una VM
    // que reconecta: un reintento tras reconectar con el mismo `id` se reconoce
    // y no se ejecuta dos veces. En el producto, `boot_id` sale del token que el
    // anfitrión entrega a la VM en cada arranque, nunca de la conexión.
    for stream in listener.incoming().flatten() {
        let who = Principal::new(args.principal, "lab", args.boot_id);
        let mgr = Arc::clone(&mgr);
        std::thread::spawn(move || handle_conn(stream, who, mgr, now));
    }
}

fn handle_conn<B: HardwareBackend>(
    mut s: TcpStream,
    who: Principal,
    mgr: Arc<Mutex<HardwareManager<B>>>,
    now: impl Fn() -> u64,
) {
    let _ = s.set_read_timeout(Some(Duration::from_secs(300)));
    loop {
        let frame = match read_frame(&mut s) {
            Ok(Some(f)) => f,
            Ok(None) => return,
            Err(FrameError::TooLarge(_)) | Err(FrameError::Empty) | Err(FrameError::Io(_)) => {
                return
            }
        };
        let reply = mgr
            .lock()
            .expect("estado envenenado")
            .handle_bytes(&who, &frame, now());
        if write_frame(&mut s, &reply).is_err() {
            return;
        }
    }
}

fn main() {
    let args = parse_args();
    let text = std::fs::read_to_string(&args.profile)
        .unwrap_or_else(|e| usage(&format!("no se pudo leer el perfil: {e}")));
    let profile = HardwareProfile::from_json(&text)
        .unwrap_or_else(|e| usage(&format!("perfil no válido: {}", e.0)));
    match args.backend.as_str() {
        "sim" => serve(args, profile, SimBackend::default()),
        "sysfs" => {
            if args.allow_writes && args.read_only {
                usage("--allow-hardware-writes y --read-only se excluyen");
            }
            let b = SysfsBackend::new(&args.sysfs_root, &profile);
            if args.read_only {
                eprintln!("genesis-hwmgr: backend sysfs en SOLO LECTURA: no se escribe nada en el hardware");
                serve(args, profile, ReadOnlyBackend::new(b))
            } else if args.allow_writes {
                serve(args, profile, b)
            } else {
                usage("el backend sysfs escribe en el hardware: añade --allow-hardware-writes si es lo que quieres, o --read-only para solo leer");
            }
        }
        other => usage(&format!("backend desconocido {other}")),
    }
}
