using Genesis.NetworkClient;

namespace GenesisRed;

/// <summary>Redes guardadas en el anfitrión: conexión automática y olvidar.</summary>
internal sealed class Guardadas : Form
{
    private readonly NetClient _red;
    private readonly ListView _lista = new()
    {
        Dock = DockStyle.Fill, View = View.Details, FullRowSelect = true, CheckBoxes = true, MultiSelect = false,
    };
    private readonly Label _aviso = new() { Dock = DockStyle.Bottom, Height = 28, TextAlign = ContentAlignment.MiddleLeft };
    private bool _cargando;

    public Guardadas(NetClient red)
    {
        _red = red;
        Text = "Genesis Red: redes guardadas";
        Font = new Font("Segoe UI", 10f);
        Size = new Size(520, 380);
        StartPosition = FormStartPosition.CenterScreen;
        _lista.Columns.Add("Red (marcada = conexión automática)", 300);
        _lista.Columns.Add("Seguridad", 160);
        var olvidar = new Button { Text = "Olvidar la red elegida", Dock = DockStyle.Bottom, Height = 34 };
        olvidar.Click += async (_, _) => await OlvidarAsync();
        Controls.Add(_lista);
        Controls.Add(olvidar);
        Controls.Add(_aviso);
        _lista.ItemChecked += async (_, e) => await AutoAsync(e.Item);
        Shown += async (_, _) => await CargarAsync();
    }

    private async Task CargarAsync()
    {
        _cargando = true;
        _aviso.Text = "Cargando…";
        try
        {
            _lista.Items.Clear();
            foreach (var s in await _red.SavedAsync())
            {
                _lista.Items.Add(new ListViewItem([s.Ssid, s.Security]) { Checked = s.Autoconnect, Tag = s });
            }
            _aviso.Text = _lista.Items.Count == 0 ? "No hay redes guardadas." : "";
        }
        catch (Exception e) when (e is NetUnavailableException or NetApiException)
        {
            _aviso.Text = "Ubuntu no responde: " + e.Message;
        }
        finally
        {
            _cargando = false;
        }
    }

    private async Task AutoAsync(ListViewItem i)
    {
        if (_cargando || i.Tag is not SavedNetwork s) return;
        try
        {
            await _red.SetAutoconnectAsync(s.Ssid, i.Checked);
            _aviso.Text = i.Checked ? $"{s.Ssid}: se conectará sola." : $"{s.Ssid}: ya no se conectará sola.";
        }
        catch (Exception e) when (e is NetUnavailableException or NetApiException)
        {
            _aviso.Text = e.Message;
        }
    }

    private async Task OlvidarAsync()
    {
        if (_lista.SelectedItems.Count == 0 || _lista.SelectedItems[0].Tag is not SavedNetwork s) return;
        if (MessageBox.Show($"¿Olvidar «{s.Ssid}»? Habrá que volver a escribir la contraseña.", Text,
                MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
        try
        {
            await _red.ForgetAsync(s.Ssid);
            await CargarAsync();
        }
        catch (Exception e) when (e is NetUnavailableException or NetApiException)
        {
            _aviso.Text = e.Message;
        }
    }
}
