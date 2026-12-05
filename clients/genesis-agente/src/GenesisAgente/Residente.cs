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
    private Stream? _flujo;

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
                    var m = Protocolo.Interpretar(trama);
                    if (m is not null) _ui.BeginInvoke(() => Atender(m));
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
            case ErrorAnfitrion e:
                Registro.Escribir($"el anfitrión dice {e.Codigo}: {e.Mensaje}");
                if (e.Codigo is "rate_limited" or "too_many_windows" or "launch_failed")
                {
                    MessageBox.Show(e.Mensaje, "Project Genesis", MessageBoxButtons.OK, MessageBoxIcon.Information);
                }
                break;
        }
    }

    private void CerrarTodos()
    {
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
