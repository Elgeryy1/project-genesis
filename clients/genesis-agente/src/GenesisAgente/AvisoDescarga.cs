namespace GenesisAgente;

/// <summary>
/// Aviso de Windows para las descargas de Chrome (aislado): abajo a la derecha,
/// encima de todo y sin quitar el foco (como una notificación). El usuario
/// decide si la descarga, que ya está en la cuarentena del anfitrión y ha pasado
/// el antivirus, entra en su carpeta Descargas.
/// </summary>
internal sealed class AvisoDescarga : Form
{
    private static readonly List<AvisoDescarga> Abiertos = [];
    private static readonly Color Naranja = ColorTranslator.FromHtml("#e8590c");
    private readonly Label _texto;
    private readonly FlowLayoutPanel _botones;
    private readonly System.Windows.Forms.Timer _cierre = new();

    public AvisoDescarga(string titulo, string texto)
    {
        Text = titulo;
        Icon = Iconos.De(Naranja);
        FormBorderStyle = FormBorderStyle.FixedToolWindow;
        TopMost = true;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(460, 150);
        BackColor = Color.FromArgb(32, 32, 32);
        ForeColor = Color.Gainsboro;
        Padding = new Padding(18, 12, 12, 8);
        _texto = new Label { Dock = DockStyle.Fill, Text = texto, AutoEllipsis = true };
        _botones = new FlowLayoutPanel { Dock = DockStyle.Bottom, FlowDirection = FlowDirection.RightToLeft, Height = 40 };
        // Primero el que rellena y luego el de abajo: WinForms acopla en orden inverso.
        Controls.Add(_texto);
        Controls.Add(_botones);
        _cierre.Tick += (_, _) => Close();
    }

    protected override bool ShowWithoutActivation => true;

    /// <summary>Cambia el texto y los botones (el primero es el de Intro y el último el de Esc).</summary>
    public void Mostrar(string texto, params (string Texto, Action AlPulsar)[] botones)
    {
        _texto.Text = texto;
        _botones.Controls.Clear();
        AcceptButton = CancelButton = null;
        foreach (var (t, accion) in botones)
        {
            var b = new Button { Text = t, AutoSize = true, FlatStyle = FlatStyle.System, Margin = new Padding(6, 4, 0, 4) };
            b.Click += (_, _) => accion();
            _botones.Controls.Add(b);
            AcceptButton ??= b;
            CancelButton = b;
        }
    }

    public void CerrarEn(TimeSpan t)
    {
        _cierre.Interval = (int)t.TotalMilliseconds;
        _cierre.Start();
    }

    protected override void OnLoad(EventArgs e)
    {
        base.OnLoad(e);
        var area = Screen.PrimaryScreen!.WorkingArea;
        var y = area.Bottom - 12 - Abiertos.Sum(a => a.Height + 8) - Height;
        Location = new Point(area.Right - Width - 12, Math.Max(area.Top, y));
        Abiertos.Add(this);
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        Abiertos.Remove(this);
        _cierre.Dispose();
        base.OnFormClosed(e);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        using var b = new SolidBrush(Naranja);
        e.Graphics.FillRectangle(b, 0, 0, 6, ClientSize.Height);
    }
}
