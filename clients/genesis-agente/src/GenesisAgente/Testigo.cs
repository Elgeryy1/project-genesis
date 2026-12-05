using System.Drawing.Drawing2D;
using Genesis.SessionClient;

namespace GenesisAgente;

/// <summary>
/// Ventana testigo (WINDOWS_INTEGRATION.md §4): una ventana normal de Windows,
/// con su barra de título, en la barra de tareas y en Alt+Tab. El anfitrión
/// dibuja la ventana verdadera del otro dominio (Chrome aislado, con su borde de
/// color) exactamente sobre el área de cliente de esta ventana.
/// <para>
/// Así minimizar, maximizar, cerrar, mover, redimensionar y Snap son los de
/// Windows de verdad (principio D-A4: nunca parece que cambias de sistema). Cada
/// vez que el área de cliente cambia se manda window_moved y el anfitrión lleva
/// el marco allí. Si alguna vez se ve el área de cliente (el anfitrión aún no la
/// ha cubierto), muestra el nombre y el color del dominio.
/// </para>
/// </summary>
internal sealed class Testigo : Form
{
    private readonly VentanaAbierta _v;
    private readonly Residente _r;
    private readonly Color _color;
    private readonly System.Windows.Forms.Timer _aviso = new() { Interval = 30 };
    private bool _cerrando;
    private bool _colocado;
    private FormWindowState _antes = FormWindowState.Normal;
    private Rectangle _ultimo;

    public Testigo(VentanaAbierta v, Residente r)
    {
        _v = v;
        _r = r;
        _color = ColorTranslator.FromHtml(v.App.Color);
        Text = v.App.Nombre;
        Icon = Iconos.De(_color);
        FormBorderStyle = FormBorderStyle.Sizable;
        MinimizeBox = true;
        MaximizeBox = true;
        ShowInTaskbar = true;
        StartPosition = FormStartPosition.Manual;
        MinimumSize = new Size(320, 240);
        Bounds = new Rectangle(v.Rect.X, v.Rect.Y, v.Rect.W, v.Rect.H);
        BackColor = Color.FromArgb(24, 24, 24);
        DoubleBuffered = true;
        _aviso.Tick += (_, _) => { _aviso.Stop(); Avisar(); };
    }

    protected override void OnLoad(EventArgs e)
    {
        base.OnLoad(e);
        // Que el ÁREA DE CLIENTE quede donde el anfitrión ha puesto el marco:
        // la barra de título y los bordes van por fuera.
        var c = RectangleToScreen(ClientRectangle);
        Location = new Point(_v.Rect.X - (c.X - Left), _v.Rect.Y - (c.Y - Top));
        ClientSize = new Size(_v.Rect.W, _v.Rect.H);
        _colocado = true;
        Activate();
        Avisar();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        using var borde = new Pen(_color, 6) { Alignment = PenAlignment.Inset };
        e.Graphics.DrawRectangle(borde, ClientRectangle);
        TextRenderer.DrawText(e.Graphics, $"{_v.App.Nombre}\nSe abre en un entorno aislado de Project Genesis",
            Font, ClientRectangle, Color.Gainsboro, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.WordBreak);
    }

    protected override void OnActivated(EventArgs e)
    {
        base.OnActivated(e);
        if (!_cerrando) _ = _r.Enviar(Protocolo.Evento(_v.Id, "raise"));
    }

    protected override void OnMove(EventArgs e)
    {
        base.OnMove(e);
        Programar();
    }

    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);
        Invalidate();
        if (!_cerrando && WindowState != _antes)
        {
            if (WindowState == FormWindowState.Minimized) _ = _r.Enviar(Protocolo.Evento(_v.Id, "minimize"));
            else if (_antes == FormWindowState.Minimized)
            {
                _ = _r.Enviar(Protocolo.Evento(_v.Id, "restore"));
                _ultimo = Rectangle.Empty; // el anfitrión lo recoloca al restaurar: hay que volver a decirle dónde
            }
            _antes = WindowState;
        }
        Programar();
    }

    /// <summary>Agrupa los WM_MOVE/WM_SIZE de un arrastre en avisos cada 30 ms.</summary>
    private void Programar()
    {
        if (_colocado && !_cerrando && WindowState != FormWindowState.Minimized && !_aviso.Enabled) _aviso.Start();
    }

    private void Avisar()
    {
        if (_cerrando || WindowState == FormWindowState.Minimized || !IsHandleCreated) return;
        var c = RectangleToScreen(ClientRectangle);
        if (c == _ultimo || c.Width <= 0 || c.Height <= 0) return;
        _ultimo = c;
        _ = _r.Enviar(Protocolo.Movida(_v.Id, new Rect(c.X, c.Y, c.Width, c.Height)));
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (!_cerrando)
        {
            // La X de la barra de título, «Cerrar ventana» en la barra de tareas
            // o Alt+F4: lo decide el anfitrión, que cierra la sesión y avisa con
            // window_closed.
            e.Cancel = true;
            _ = _r.Enviar(Protocolo.Evento(_v.Id, "close"));
        }
        base.OnFormClosing(e);
    }

    public void CerrarDesdeAnfitrion()
    {
        _cerrando = true;
        _aviso.Stop();
        Close();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) _aviso.Dispose();
        base.Dispose(disposing);
    }
}

internal static class Iconos
{
    private static readonly Dictionary<int, Icon> Cache = [];

    /// <summary>Icono sencillo del dominio: un círculo de su color con un anillo blanco.</summary>
    public static Icon De(Color c)
    {
        if (Cache.TryGetValue(c.ToArgb(), out var i)) return i;
        using var bmp = new Bitmap(64, 64);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using var relleno = new SolidBrush(c);
            g.FillEllipse(relleno, 4, 4, 56, 56);
            using var anillo = new Pen(Color.White, 5);
            g.DrawEllipse(anillo, 18, 18, 28, 28);
            g.DrawLine(anillo, 32, 18, 32, 46);
            g.DrawLine(anillo, 18, 32, 46, 32);
        }
        i = Icon.FromHandle(bmp.GetHicon());
        Cache[c.ToArgb()] = i;
        return i;
    }

    /// <summary>Guarda el icono como .ico (PNG dentro) para los accesos de Inicio.</summary>
    public static void Guardar(Color c, string ruta)
    {
        using var bmp = new Bitmap(64, 64);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using var relleno = new SolidBrush(c);
            g.FillEllipse(relleno, 4, 4, 56, 56);
            using var anillo = new Pen(Color.White, 5);
            g.DrawEllipse(anillo, 18, 18, 28, 28);
            g.DrawLine(anillo, 32, 18, 32, 46);
            g.DrawLine(anillo, 18, 32, 46, 32);
        }
        using var png = new MemoryStream();
        bmp.Save(png, System.Drawing.Imaging.ImageFormat.Png);
        using var f = File.Create(ruta);
        using var w = new BinaryWriter(f);
        w.Write((short)0); w.Write((short)1); w.Write((short)1);           // ICONDIR
        w.Write((byte)64); w.Write((byte)64); w.Write((byte)0); w.Write((byte)0);
        w.Write((short)1); w.Write((short)32); w.Write((int)png.Length); w.Write(22); // ICONDIRENTRY
        w.Write(png.ToArray());
    }
}
