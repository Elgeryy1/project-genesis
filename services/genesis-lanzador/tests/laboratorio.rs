//! Prueba de integración en modo laboratorio (TCP en loopback): el binario
//! real con un `genesis-navegador` falso que avisa de su marco y termina.

use genesis_common::{read_frame, write_frame};
use std::io::Write;
use std::net::{TcpListener, TcpStream};
use std::os::unix::fs::PermissionsExt;
use std::process::{Command, Stdio};
use std::time::Duration;

const T: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

fn enviar(s: &mut TcpStream, j: &str) {
    write_frame(s, j.as_bytes()).unwrap();
}

fn recibir(s: &mut TcpStream) -> serde_json::Value {
    let t = read_frame(s)
        .unwrap()
        .expect("el anfitrión cerró la conexión");
    serde_json::from_slice(&t).unwrap()
}

#[test]
fn saludo_lanzar_y_cerrar_por_tcp() {
    let dir = std::env::temp_dir().join(format!("genesis-lanzador-prueba-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let token = dir.join("token");
    std::fs::write(&token, format!("{T}\n")).unwrap();
    let nav = dir.join("navegador-falso");
    let mut f = std::fs::File::create(&nav).unwrap();
    // Avisa del marco, espera a que lo cierren (SIGTERM) o 5 s, y termina.
    writeln!(f, "#!/bin/sh\nfin() {{ echo '{{\"evento\":\"fin\"}}'; exit 0; }}\ntrap fin TERM\necho '{{\"evento\":\"marco\",\"pid\":4242}}'\nsleep 5 & wait\nfin").unwrap();
    drop(f);
    std::fs::set_permissions(&nav, std::fs::Permissions::from_mode(0o755)).unwrap();

    let puerto = TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let mut srv = Command::new(env!("CARGO_BIN_EXE_genesis-lanzador"))
        .args([
            "--tcp",
            &format!("127.0.0.1:{puerto}"),
            "--espera-marco-ms",
            "100",
        ])
        .arg("--token")
        .arg(&token)
        .arg("--navegador")
        .arg(&nav)
        .arg("--shell-ipc")
        .arg(dir.join("no-hay-shell.sock"))
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    let mut s = None;
    for _ in 0..50 {
        if let Ok(c) = TcpStream::connect(("127.0.0.1", puerto)) {
            s = Some(c);
            break;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    let mut s = s.expect("el servicio no escucha");
    s.set_read_timeout(Some(Duration::from_secs(10))).unwrap();

    // Token malo: error y conexión cortada.
    let mut malo = TcpStream::connect(("127.0.0.1", puerto)).unwrap();
    malo.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
    enviar(
        &mut malo,
        &format!(
            r#"{{"type":"hello","version":"genesis.sesion/v1","token":"{}","screen":{{"w":1920,"h":1080}}}}"#,
            "f".repeat(64)
        ),
    );
    assert_eq!(recibir(&mut malo)["code"], "unauthorized");
    assert!(read_frame(&mut malo).unwrap().is_none());

    enviar(
        &mut s,
        &format!(
            r#"{{"type":"hello","version":"genesis.sesion/v1","token":"{T}","screen":{{"w":1920,"h":1080}}}}"#
        ),
    );
    let w = recibir(&mut s);
    assert_eq!(w["type"], "welcome");
    assert_eq!(w["apps"][0]["app_id"], "navegador");

    enviar(&mut s, r#"{"type":"launch_app","app_id":"navegador"}"#);
    let o = recibir(&mut s);
    assert_eq!(o["type"], "window_opened", "{o}");
    assert_eq!(o["name"], "Chrome (aislado)");
    // Sin genesis-shell: rectángulo por defecto, 2/3 de la pantalla centrado.
    assert_eq!(
        o["rect"],
        serde_json::json!({"x": 320, "y": 180, "w": 1280, "h": 720})
    );
    let id = o["id"].as_u64().unwrap();

    // «Cerrar ventana» desde la barra de tareas de Windows.
    enviar(
        &mut s,
        &format!(r#"{{"type":"window_event","id":{id},"event":"close"}}"#),
    );
    let c = recibir(&mut s);
    assert_eq!(c, serde_json::json!({"type": "window_closed", "id": id}));

    // Ya no existe: el evento se rechaza.
    enviar(
        &mut s,
        &format!(r#"{{"type":"window_event","id":{id},"event":"raise"}}"#),
    );
    assert_eq!(recibir(&mut s)["code"], "unknown_window");

    let _ = srv.kill();
    let _ = srv.wait();
    let _ = std::fs::remove_dir_all(&dir);
}
