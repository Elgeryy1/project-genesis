using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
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
/// <para>
/// Orden de apilado: el marco del anfitrión siempre queda por encima de
/// Windows. Si otra ventana de Windows tapa al testigo (la de delante lo pisa,
/// o cualquiera tapa al menos un 10 %), se manda <c>covered</c> y el anfitrión
/// esconde el marco; con <c>uncovered</c> vuelve a su sitio sin quitar el foco.
/// Mientras tanto se ve el testigo (nombre y color del dominio).
/// </para>
/// </summary>
internal sealed class Testigo : Form
{
    private readonly VentanaAbierta _v;
    private readonly Residente _r;
    private readonly Color _color;
    private readonly System.Windows.Forms.Timer _aviso = new() { Interval = 30 };
    private readonly System.Windows.Forms.Timer _vigia = new() { Interval = 250 };
    private static readonly HashSet<IntPtr> Testigos = [];
    private bool _tapado;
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
        _vigia.Tick += (_, _) => Vigilar();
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
        Testigos.Add(Handle);
        _vigia.Start();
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
            if (WindowState == FormWindowState.Minimized)
            {
                _ = _r.Enviar(Protocolo.Evento(_v.Id, "minimize"));
                _tapado = false;
            }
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

    private void Vigilar()
    {
        if (_cerrando || !_colocado || WindowState == FormWindowState.Minimized) return;
        var t = Tapado();
        if (t == _tapado) return;
        _tapado = t;
        _ = _r.Enviar(Protocolo.Evento(_v.Id, t ? "covered" : "uncovered"));
        Registro.Escribir($"testigo {_v.Id}: {(t ? "tapado por otra ventana" : "a la vista")}");
        if (!t)
        {
            _ultimo = Rectangle.Empty; // que el marco vuelva exactamente aquí
            Avisar();
        }
    }

    /// <summary>¿Lo tapa otra ventana de Windows que esté por encima?</summary>
    private bool Tapado()
    {
        var yo = Win32.Marco(Handle);
        var area = (long)yo.Width * yo.Height;
        if (area <= 0) return false;
        var delante = Win32.GetForegroundWindow();
        for (var h = Win32.GetWindow(Handle, Win32.GwHwndPrev); h != IntPtr.Zero; h = Win32.GetWindow(h, Win32.GwHwndPrev))
        {
            if (Testigos.Contains(h) || !Win32.IsWindowVisible(h) || Win32.IsIconic(h) || Win32.Encubierta(h)) continue;
            var i = Rectangle.Intersect(yo, Win32.Marco(h));
            if (i.Width <= 0 || i.Height <= 0) continue;
            if (h == delante || (long)i.Width * i.Height * 10 >= area) return true;
        }
        return false;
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
        _vigia.Stop();
        Testigos.Remove(Handle);
        Close();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _aviso.Dispose();
            _vigia.Dispose();
        }
        base.Dispose(disposing);
    }
}

internal static class Win32
{
    public const uint GwHwndPrev = 3;
    private const int DwmwaExtendedFrameBounds = 9;
    private const int DwmwaCloaked = 14;

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect32
    {
        public int Left, Top, Right, Bottom;
    }

    [DllImport("user32.dll")]
    public static extern IntPtr GetWindow(IntPtr h, uint orden);

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool IsWindowVisible(IntPtr h);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool IsIconic(IntPtr h);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowRect(IntPtr h, out Rect32 r);

    [DllImport("dwmapi.dll")]
    private static extern int DwmGetWindowAttribute(IntPtr h, int atributo, out Rect32 valor, int tamano);

    [DllImport("dwmapi.dll")]
    private static extern int DwmGetWindowAttribute(IntPtr h, int atributo, out int valor, int tamano);

    /// <summary>Ventanas que existen pero no se ven (aplicaciones de la Tienda ocultas, otros escritorios).</summary>
    public static bool Encubierta(IntPtr h) => DwmGetWindowAttribute(h, DwmwaCloaked, out int v, sizeof(int)) == 0 && v != 0;

    /// <summary>Rectángulo visible (sin los bordes invisibles de Windows 10/11).</summary>
    public static Rectangle Marco(IntPtr h)
    {
        if (DwmGetWindowAttribute(h, DwmwaExtendedFrameBounds, out Rect32 r, Marshal.SizeOf<Rect32>()) != 0 && !GetWindowRect(h, out r))
        {
            return Rectangle.Empty;
        }
        return Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom);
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
