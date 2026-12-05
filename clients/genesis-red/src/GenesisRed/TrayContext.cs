using Genesis.NetworkClient;

namespace GenesisRed;

/// <summary>
/// Icono de la bandeja: muestra el estado del Wi-Fi del portátil y abre el panel.
/// Consulta el estado cada 5 s en segundo plano; si Ubuntu no responde lo dice
/// en el icono y sigue intentándolo, sin bloquear nada.
/// </summary>
internal sealed class TrayContext : ApplicationContext
{
    private readonly NetClient _red;
    private readonly NotifyIcon _icono;
    private readonly System.Windows.Forms.Timer _reloj = new() { Interval = 5000 };
    private readonly PanelRed _panel;
    private bool _consultando;
    private Icon? _iconoActual;

    public TrayContext(NetClient red)
    {
        _red = red;
        _panel = new PanelRed(red, this);
        var menu = new ContextMenuStrip();
        menu.Items.Add("Abrir Genesis Red", null, (_, _) => _panel.Mostrar());
        menu.Items.Add("Redes guardadas…", null, (_, _) => new Guardadas(_red).Show());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Salir", null, (_, _) => Salir());
        _icono = new NotifyIcon
        {
            Text = "Genesis Red",
            ContextMenuStrip = menu,
            Visible = true,
        };
        _icono.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) _panel.Alternar(); };
        PonerIcono(0, false, true);
        _reloj.Tick += async (_, _) => await ActualizarAsync();
        _reloj.Start();
        _ = ActualizarAsync();
    }

    /// <summary>Estado conocido más reciente (null = Ubuntu no responde).</summary>
    public NetStatus? Estado { get; private set; }

    public event EventHandler? EstadoCambiado;

    public async Task ActualizarAsync()
    {
        if (_consultando) return;
        _consultando = true;
        try
        {
            Estado = await _red.StatusAsync();
            var e = Estado;
            var barras = e.Signal is int s ? (s >= 75 ? 4 : s >= 50 ? 3 : s >= 30 ? 2 : 1) : 0;
            PonerIcono(barras, e.IsConnected || e.Wired, false);
            _icono.Text = Recortar(e.IsConnected ? $"Genesis Red: {e.Ssid} ({e.Signal} %)"
                : e.Wired ? "Genesis Red: cable" : e.Radio ? "Genesis Red: sin conexión" : "Genesis Red: Wi-Fi apagado");
        }
        catch (Exception ex) when (ex is NetUnavailableException or NetApiException)
        {
            Estado = null;
            PonerIcono(0, false, true);
            _icono.Text = "Genesis Red: Ubuntu no responde (reintentando)";
        }
        finally
        {
            _consultando = false;
            EstadoCambiado?.Invoke(this, EventArgs.Empty);
        }
    }

    private void PonerIcono(int barras, bool activo, bool sinAnfitrion)
    {
        var nuevo = Iconos.IconoBandeja(barras, activo, sinAnfitrion);
        _icono.Icon = nuevo;
        _iconoActual?.Dispose();
        _iconoActual = nuevo;
    }

    private static string Recortar(string s) => s.Length <= 63 ? s : s[..62] + "…";

    private void Salir()
    {
        _reloj.Stop();
        _icono.Visible = false;
        _panel.Dispose();
        ExitThread();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _reloj.Dispose();
            _icono.Dispose();
            _iconoActual?.Dispose();
        }
        base.Dispose(disposing);
    }
}
