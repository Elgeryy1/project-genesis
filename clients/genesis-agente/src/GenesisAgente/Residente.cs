using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO.Pipes;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using Genesis.HardwareClient.Transport;
using Genesis.SessionClient;

namespace GenesisAgente;

/// <summary>
/// Proceso residente, sin ventana propia ni icono: conecta con genesis-lanzador
/// (vsock CID 2; respaldo de laboratorio por TCP 10.0.2.2), atiende la tubería
/// de los accesos de Inicio y mantiene las ventanas testigo.
/// </summary>
internal sealed class Residente : ApplicationContext
{
    private readonly Control _ui = new();
    private readonly CancellationTokenSource _fin = new();
    private readonly Dictionary<ulong, Testigo> _testigos = [];
    private readonly SemaphoreSlim _envio = new(1, 1);
    private readonly Dictionary<ulong, AvisoDescarga> _ofertas = [];
    private readonly ConcurrentDictionary<ulong, Entrada> _recepciones = new();
    private Stream? _flujo;

    private const string SufijoParcial = ".genesis-parcial";

    private sealed record Entrada(Recepcion R, string Parcial, string Final, AvisoDescarga Aviso);

    public Residente()
    {
        _ui.CreateControl(); // para volver al hilo de la interfaz con Invoke
        Registro.Escribir("agente iniciado");
        _ = Task.Run(() => Conexiones(_fin.Token));
        _ = Task.Run(() => Tuberia(_fin.Token));
    }

    internal async Task Enviar(byte[] json)
    {
        var f = _flujo;
        if (f is null) return;
        await _envio.WaitAsync().ConfigureAwait(false);
        try
        {
            await Protocolo.EscribirAsync(f, json, _fin.Token).ConfigureAwait(false);
        }
        catch (Exception e) when (e is IOException or ObjectDisposedException or SocketException)
        {
            Registro.Escribir($"no se pudo enviar: {e.Message}");
        }
        finally
        {
            _envio.Release();
        }
    }

    private static async Task<Stream> Conectar(CancellationToken ct)
    {
        try
        {
            return await new VirtioVsockTransport(Protocolo.PuertoVsock).ConnectAsync(ct).ConfigureAwait(false);
        }
        catch (Exception e) when (e is IOException or SocketException or PlatformNotSupportedException)
        {
            // Laboratorio: genesis-lanzador --tcp 127.0.0.1:47810 en el anfitrión,
            // visible como 10.0.2.2 con la red de usuario de QEMU.
            Registro.Escribir($"vsock no disponible ({e.GetType().Name}: {e.Message}); se prueba el laboratorio por TCP");
            var c = new TcpClient();
            await c.ConnectAsync("10.0.2.2", (int)Protocolo.PuertoVsock, ct).ConfigureAwait(false);
            return c.GetStream();
        }
    }

    private async Task Conexiones(CancellationToken ct)
    {
        var espera = 1;
        while (!ct.IsCancellationRequested)
        {
            try
            {
                var token = TokenDelArranque();
                if (token is null)
                {
                    Registro.Escribir("sin token de Genesis en el SMBIOS: esta VM no la ha arrancado genesis-windows");
                    await Task.Delay(TimeSpan.FromSeconds(30), ct).ConfigureAwait(false);
                    continue;
                }
                using var s = await Conectar(ct).ConfigureAwait(false);
                _flujo = s;
                var pantalla = Screen.PrimaryScreen!.Bounds;
                await Enviar(Protocolo.Hola(token, pantalla.Width, pantalla.Height)).ConfigureAwait(false);
                Registro.Escribir("conectado con el anfitrión");
                espera = 1;
                while (await Protocolo.LeerAsync(s, ct).ConfigureAwait(false) is { } trama)
                {
                    switch (Protocolo.Interpretar(trama))
                    {
                        // Los trozos se escriben aquí, en orden y fuera del hilo de la interfaz.
                        case TrozoDescarga t:
                            Trozo(t);
                            break;
                        case FinDescarga f:
                            Fin(f.Id);
                            break;
                        case DescargaAbortada a:
                            Abortar(a.Id, "el anfitrión no ha podido terminarla");
                            break;
                        case { } m:
                            _ui.BeginInvoke(() => Atender(m));
                            break;
                    }
                }
                Registro.Escribir("el anfitrión cerró la conexión");
            }
            catch (OperationCanceledException)
            {
                return;
            }
            catch (Exception e) when (e is IOException or SocketException or InvalidDataException or ObjectDisposedException)
            {
                Registro.Escribir($"sin conexión: {e.Message}");
            }
            _flujo = null;
            foreach (var id in _recepciones.Keys) Abortar(id, "se ha perdido la conexión con Project Genesis");
            _ui.BeginInvoke(CerrarTodos);
            await Task.Delay(TimeSpan.FromSeconds(espera), ct).ConfigureAwait(false);
            espera = Math.Min(espera * 2, 30);
        }
    }

    private void Atender(DelAnfitrion m)
    {
        switch (m)
        {
            case Bienvenida b:
                Accesos.Sincronizar(b.Apps);
                Registro.Escribir($"catálogo: {string.Join(", ", b.Apps.Select(a => a.Nombre))}");
                break;
            case VentanaAbierta v when !_testigos.ContainsKey(v.Id):
                var t = new Testigo(v, this);
                _testigos[v.Id] = t;
                t.Show();
                Registro.Escribir($"testigo {v.Id}: {v.App.Nombre} en {v.Rect}");
                break;
            case VentanaCerrada c when _testigos.Remove(c.Id, out var t2):
                t2.CerrarDesdeAnfitrion();
                break;
            case DescargaLista d:
                Ofrecer(d);
                break;
            case DescargaBloqueada b:
                Registro.Escribir($"descarga bloqueada: {b.Nombre} ({b.Amenaza})");
                var av = new AvisoDescarga("Chrome (aislado): descarga bloqueada", "");
                av.Mostrar($"El antivirus de Project Genesis ha encontrado «{b.Amenaza}» en «{b.Nombre}».\nNo se ha guardado en Windows.", ("Aceptar", av.Close));
                av.Show();
                break;
            case ErrorAnfitrion e:
                Registro.Escribir($"el anfitrión dice {e.Codigo}: {e.Mensaje}");
                if (e.Codigo is "rate_limited" or "too_many_windows" or "launch_failed")
                {
                    MessageBox.Show(e.Mensaje, "Project Genesis", MessageBoxButtons.OK, MessageBoxIcon.Information);
                }
                break;
        }
    }

    private void Ofrecer(DescargaLista d)
    {
        var aviso = new AvisoDescarga("Chrome (aislado): descarga", "");
        var aceptada = false;
        aviso.Mostrar(
            $"«{d.Nombre}» ({Descargas.Tamano(d.Bytes)})\n" +
            (d.Analizada ? "Analizada por Project Genesis: sin amenazas." : "Project Genesis no ha podido analizarla con antivirus."),
            ("Guardar en Descargas", () => aceptada = Aceptar(d, aviso)),
            ("Descartar", aviso.Close));
        // Cerrar el aviso sin guardar es descartar.
        aviso.FormClosed += (_, _) =>
        {
            _ofertas.Remove(d.Id);
            if (!aceptada) _ = Enviar(Protocolo.Decision(d.Id, false));
        };
        _ofertas[d.Id] = aviso;
        aviso.Show();
        Registro.Escribir($"descarga ofrecida: {d.Nombre} ({d.Bytes} bytes, {(d.Analizada ? "analizada" : "sin analizar")})");
    }

    private bool Aceptar(DescargaLista d, AvisoDescarga aviso)
    {
        try
        {
            var carpeta = CarpetaDescargas();
            Directory.CreateDirectory(carpeta);
            var final = Descargas.Unico(carpeta, d.Nombre, SufijoParcial);
            var parcial = final + SufijoParcial;
            var f = new FileStream(parcial, FileMode.CreateNew, FileAccess.Write, FileShare.None);
            _recepciones[d.Id] = new Entrada(new Recepcion(d, f), parcial, final, aviso);
            aviso.Mostrar($"Guardando «{Path.GetFileName(final)}» en Descargas…");
            _ = Enviar(Protocolo.Decision(d.Id, true));
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            Registro.Escribir($"no se pudo preparar la descarga {d.Nombre}: {e.Message}");
            aviso.Mostrar($"No se ha podido guardar «{d.Nombre}»: {e.Message}", ("Cerrar", aviso.Close));
            return false;
        }
    }

    private void Trozo(TrozoDescarga t)
    {
        if (!_recepciones.TryGetValue(t.Id, out var e)) return;
        try
        {
            e.R.Escribir(t.Offset, t.Datos);
        }
        catch (Exception ex) when (ex is InvalidDataException or IOException)
        {
            Abortar(t.Id, ex.Message);
        }
    }

    private void Fin(ulong id)
    {
        if (!_recepciones.TryRemove(id, out var e)) return;
        bool ok;
        try
        {
            ok = e.R.Terminar();
        }
        catch (IOException)
        {
            ok = false;
        }
        e.R.Dispose();
        if (!ok)
        {
            File.Delete(e.Parcial);
            Registro.Escribir($"descarga {e.R.Descarga.Nombre} descartada: tamaño o SHA-256 distintos");
            _ui.BeginInvoke(() => e.Aviso.Mostrar($"«{e.R.Descarga.Nombre}» no ha llegado bien y se ha descartado.", ("Cerrar", e.Aviso.Close)));
            return;
        }
        var final = e.Final;
        try
        {
            if (File.Exists(final)) final = Descargas.Unico(Path.GetDirectoryName(final)!, Path.GetFileName(final), SufijoParcial);
            File.Move(e.Parcial, final);
            // Marca de la Web: Windows la trata como venida de Internet (SmartScreen, Office en vista protegida).
            File.WriteAllText(final + ":Zone.Identifier", "[ZoneTransfer]\r\nZoneId=3\r\n");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Registro.Escribir($"no se pudo dejar {final}: {ex.Message}");
        }
        Registro.Escribir($"descarga guardada: {Path.GetFileName(final)} ({e.R.Recibidos} bytes)");
        _ui.BeginInvoke(() =>
        {
            e.Aviso.Mostrar($"Guardado en Descargas: «{Path.GetFileName(final)}».",
                ("Mostrar en la carpeta", () => { Process.Start("explorer.exe", $"/select,\"{final}\""); e.Aviso.Close(); }),
                ("Cerrar", e.Aviso.Close));
            e.Aviso.CerrarEn(TimeSpan.FromSeconds(30));
        });
    }

    private void Abortar(ulong id, string motivo)
    {
        if (!_recepciones.TryRemove(id, out var e)) return;
        e.R.Dispose();
        try
        {
            File.Delete(e.Parcial);
        }
        catch (IOException)
        {
        }
        Registro.Escribir($"descarga {e.R.Descarga.Nombre} cancelada: {motivo}");
        _ui.BeginInvoke(() => e.Aviso.Mostrar($"No se ha podido guardar «{e.R.Descarga.Nombre}»: {motivo}.", ("Cerrar", e.Aviso.Close)));
    }

    private static string CarpetaDescargas()
    {
        var descargas = new Guid("374DE290-123F-4565-9164-39C4925E467B"); // FOLDERID_Downloads
        return SHGetKnownFolderPath(descargas, 0, IntPtr.Zero, out var ruta) == 0
            ? ruta
            : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SHGetKnownFolderPath([MarshalAs(UnmanagedType.LPStruct)] Guid carpeta, uint opciones, IntPtr token, out string ruta);

    private void CerrarTodos()
    {
        foreach (var a in _ofertas.Values.ToList()) a.Close();
        _ofertas.Clear();
        foreach (var t in _testigos.Values) t.CerrarDesdeAnfitrion();
        _testigos.Clear();
    }

    private async Task Tuberia(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                using var p = new NamedPipeServerStream(Program.Tuberia, PipeDirection.In, 1,
                    PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await p.WaitForConnectionAsync(ct).ConfigureAwait(false);
                using var r = new StreamReader(p);
                var linea = await r.ReadLineAsync(ct).ConfigureAwait(false);
                if (linea is not null && Protocolo.EsAppId(linea))
                {
                    Registro.Escribir($"lanzar {linea}");
                    await Enviar(Protocolo.Lanzar(linea)).ConfigureAwait(false);
                }
            }
            catch (OperationCanceledException)
            {
                return;
            }
            catch (IOException e)
            {
                Registro.Escribir($"tubería: {e.Message}");
            }
        }
    }

    private static string? TokenDelArranque()
    {
        const uint Rsmb = 0x52534D42; // 'RSMB'
        var n = GetSystemFirmwareTable(Rsmb, 0, null, 0);
        if (n == 0 || n > 1 << 20) return null;
        var b = new byte[n];
        return GetSystemFirmwareTable(Rsmb, 0, b, n) == n ? Smbios.Token(b) : null;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint GetSystemFirmwareTable(uint proveedor, uint id, byte[]? buffer, uint tamano);

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _fin.Cancel();
            _ui.Dispose();
            _envio.Dispose();
            _fin.Dispose();
        }
        base.Dispose(disposing);
    }
}
