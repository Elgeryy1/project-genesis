using Genesis.NetworkClient;

namespace GenesisRed;

/// <summary>
/// Panel de Wi-Fi junto a la bandeja, como el de Windows: estado, interruptor
/// del Wi-Fi, redes con sus barras y, al elegir una, contraseña (o usuario y
/// contraseña en redes de empresa), «Conectar automáticamente» y Conectar.
/// Todas las llamadas son asíncronas y con plazo; mientras tanto se puede seguir
/// usando Windows y el panel avisa de lo que pasa.
/// </summary>
internal sealed class PanelRed : Form
{
    private readonly NetClient _red;
    private readonly TrayContext _bandeja;
    private readonly Label _estado = new() { AutoSize = false, Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft };
    private readonly CheckBox _wifi = new() { Text = "Wi-Fi", Appearance = Appearance.Button, AutoSize = true };
    private readonly Button _actualizar = new() { Text = "⟳", Width = 34 };
    private readonly FlowLayoutPanel _lista = new()
    {
        Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoScroll = true,
    };
    private readonly Label _aviso = new() { Dock = DockStyle.Bottom, Height = 34, TextAlign = ContentAlignment.MiddleLeft };
    private IReadOnlyList<WifiNetwork> _redes = [];
    private string? _abierta;
    private bool _ocupado;

    public PanelRed(NetClient red, TrayContext bandeja)
    {
        _red = red;
        _bandeja = bandeja;
        Text = "Genesis Red";
        FormBorderStyle = FormBorderStyle.FixedToolWindow;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        TopMost = true;
        Font = new Font("Segoe UI", 10f);
        Size = new Size(380, 520);
        KeyPreview = true;
        KeyDown += (_, e) => { if (e.KeyCode == Keys.Escape) Hide(); };
        Deactivate += (_, _) => { if (!_ocupado) Hide(); };

        var cabecera = new TableLayoutPanel { Dock = DockStyle.Top, Height = 44, ColumnCount = 3, Padding = new Padding(6) };
        cabecera.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        cabecera.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        cabecera.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        cabecera.Controls.Add(_estado, 0, 0);
        cabecera.Controls.Add(_wifi, 1, 0);
        cabecera.Controls.Add(_actualizar, 2, 0);
        var pie = new LinkLabel { Text = "Redes guardadas…", Dock = DockStyle.Bottom, Height = 26, Padding = new Padding(8, 4, 0, 0) };
        pie.LinkClicked += (_, _) => new Guardadas(_red).Show();

        Controls.Add(_lista);
        Controls.Add(cabecera);
        Controls.Add(_aviso);
        Controls.Add(pie);
        _aviso.Padding = new Padding(8, 0, 8, 0);

        _actualizar.Click += async (_, _) => await EscanearAsync(true);
        _wifi.Click += async (_, _) => await Hacer(async () => { await _red.SetRadioAsync(_wifi.Checked); await EscanearAsync(true); },
                                                   _wifi.Checked ? "Encendiendo el Wi-Fi…" : "Apagando el Wi-Fi…");
        _bandeja.EstadoCambiado += (_, _) => PintarEstado();
        ColoresTema();
    }

    private void ColoresTema()
    {
        if (!Iconos.EsTemaOscuro()) return;
        BackColor = Color.FromArgb(32, 32, 32);
        ForeColor = Color.White;
        _lista.BackColor = BackColor;
    }

    public void Alternar()
    {
        if (Visible) Hide(); else Mostrar();
    }

    public void Mostrar()
    {
        var zona = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1280, 800);
        Location = new Point(zona.Right - Width - 12, zona.Bottom - Height - 12);
        Show();
        Activate();
        PintarEstado();
        _ = EscanearAsync(false);
    }

    private void PintarEstado()
    {
        if (IsDisposed) return;
        var e = _bandeja.Estado;
        if (e is null)
        {
            _estado.Text = "Ubuntu no responde (reintentando)";
            _wifi.Enabled = false;
            return;
        }
        _wifi.Enabled = !_ocupado;
        _wifi.Checked = e.Radio;
        _estado.Text = e.IsConnected ? $"Conectado a {e.Ssid}" + (e.Internet == "completa" ? "" : $" ({TextoInternet(e.Internet)})")
            : e.Wired ? "Conectado por cable" : e.Radio ? "Sin conexión" : "Wi-Fi apagado";
    }

    private static string TextoInternet(string i) => i switch
    {
        "limitada" => "sin Internet",
        "portal" => "falta iniciar sesión en la red",
        "sin-internet" => "sin Internet",
        _ => "comprobando Internet",
    };

    private async Task EscanearAsync(bool reescanear)
    {
        await Hacer(async () =>
        {
            _redes = await _red.ScanAsync(reescanear);
            PintarLista();
        }, reescanear ? "Buscando redes…" : null);
    }

    /// <summary>Ejecuta una orden sin bloquear: deshabilita lo que haga falta y enseña el resultado.</summary>
    private async Task Hacer(Func<Task> orden, string? mientras)
    {
        if (_ocupado) return;
        _ocupado = true;
        _actualizar.Enabled = false;
        if (mientras is not null) _aviso.Text = mientras;
        try
        {
            await orden();
            if (mientras is not null) _aviso.Text = "";
        }
        catch (NetApiException e)
        {
            _aviso.Text = e.Code switch
            {
                "auth_failed" => "Contraseña o usuario incorrectos.",
                "not_found" => "Esa red ya no se ve.",
                "timeout" => "La red no ha respondido a tiempo.",
                _ => e.Message,
            };
        }
        catch (NetUnavailableException e)
        {
            _aviso.Text = "Ubuntu no responde: " + e.Message;
        }
        finally
        {
            _ocupado = false;
            _actualizar.Enabled = true;
            await _bandeja.ActualizarAsync();
            PintarEstado();
        }
    }

    private void PintarLista()
    {
        _lista.SuspendLayout();
        foreach (Control c in _lista.Controls) c.Dispose();
        _lista.Controls.Clear();
        if (_redes.Count == 0)
        {
            _lista.Controls.Add(new Label { Text = "No se ve ninguna red.", AutoSize = true, Padding = new Padding(8) });
        }
        foreach (var r in _redes)
        {
            _lista.Controls.Add(Fila(r));
        }
        _lista.ResumeLayout();
    }

    private Control Fila(WifiNetwork r)
    {
        var ancho = _lista.ClientSize.Width - SystemInformation.VerticalScrollBarWidth - 8;
        var fila = new TableLayoutPanel { Width = ancho, AutoSize = true, ColumnCount = 1, Margin = new Padding(2), Padding = new Padding(4) };
        var cab = new Button
        {
            FlatStyle = FlatStyle.Flat, TextAlign = ContentAlignment.MiddleLeft, ImageAlign = ContentAlignment.MiddleLeft,
            TextImageRelation = TextImageRelation.ImageBeforeText, Width = ancho - 10, Height = 46,
            Image = Iconos.Barras(r.Bars, true, 24, ForeColor),
            Text = $"  {r.Ssid}{(r.NeedsPassword ? "  🔒" : "")}\n  {Detalle(r)}",
        };
        cab.FlatAppearance.BorderSize = 0;
        cab.Click += (_, _) => { _abierta = _abierta == r.Ssid ? null : r.Ssid; PintarLista(); };
        fila.Controls.Add(cab);
        if (_abierta == r.Ssid)
        {
            fila.Controls.Add(Detalles(r, ancho - 10));
        }
        return fila;
    }

    private static string Detalle(WifiNetwork r)
    {
        var partes = new List<string>();
        if (r.InUse) partes.Add("Conectada");
        else if (r.Saved) partes.Add("Guardada");
        partes.Add(r.Security switch
        {
            "empresa" => "WPA2-Enterprise", "wpa3" => "WPA3", "wpa2-wpa3" => "WPA2/WPA3", "wpa2" => "WPA2",
            "abierta" => "Abierta", var s => s,
        });
        if (r.Band != "") partes.Add(r.Band);
        return string.Join(" · ", partes);
    }

    private Control Detalles(WifiNetwork r, int ancho)
    {
        var p = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, Width = ancho, WrapContents = false };
        if (r.InUse)
        {
            var desconectar = new Button { Text = "Desconectar", AutoSize = true };
            desconectar.Click += async (_, _) => await Hacer(async () => { await _red.DisconnectAsync(); await EscanearAsync(false); }, "Desconectando…");
            p.Controls.Add(desconectar);
            return p;
        }
        TextBox? usuario = null;
        TextBox? clave = null;
        if (!r.Saved && r.IsEnterprise)
        {
            p.Controls.Add(new Label { Text = "Usuario", AutoSize = true });
            usuario = new TextBox { Width = ancho - 20 };
            p.Controls.Add(usuario);
        }
        if (!r.Saved && r.NeedsPassword)
        {
            p.Controls.Add(new Label { Text = "Contraseña", AutoSize = true });
            clave = new TextBox { Width = ancho - 20, UseSystemPasswordChar = true };
            p.Controls.Add(clave);
        }
        if (r.IsEnterprise && !r.Saved)
        {
            p.Controls.Add(new Label
            {
                AutoSize = true, MaximumSize = new Size(ancho - 20, 0), ForeColor = Color.DarkOrange,
                Text = "Red de empresa (PEAP): no se comprueba el certificado del servidor. Úsela solo donde está la red de verdad.",
            });
        }
        var auto = new CheckBox { Text = "Conectar automáticamente", Checked = true, AutoSize = true, Visible = !r.Saved };
        p.Controls.Add(auto);
        var conectar = new Button { Text = "Conectar", AutoSize = true };
        conectar.Click += async (_, _) =>
        {
            var c = clave?.Text;
            var u = usuario?.Text;
            if (clave is not null) clave.Text = "";
            await Hacer(async () =>
            {
                await _red.ConnectAsync(r.Ssid, string.IsNullOrEmpty(c) ? null : c, string.IsNullOrEmpty(u) ? null : u,
                    autoconnect: auto.Checked);
                _abierta = null;
                await EscanearAsync(false);
            }, $"Conectando a {r.Ssid}…");
        };
        if (clave is not null) clave.KeyDown += (_, e) => { if (e.KeyCode == Keys.Enter) conectar.PerformClick(); };
        p.Controls.Add(conectar);
        if (r.Saved)
        {
            var olvidar = new LinkLabel { Text = "Olvidar esta red", AutoSize = true };
            olvidar.LinkClicked += async (_, _) => await Hacer(async () => { await _red.ForgetAsync(r.Ssid); await EscanearAsync(false); }, "Olvidando la red…");
            p.Controls.Add(olvidar);
        }
        return p;
    }
}
