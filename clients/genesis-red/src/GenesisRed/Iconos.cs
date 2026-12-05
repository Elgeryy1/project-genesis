using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;

namespace GenesisRed;

/// <summary>Iconos dibujados en el momento: barras de señal, sin ficheros de recursos.</summary>
internal static class Iconos
{
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool DestroyIcon(IntPtr hIcon);

    /// <summary>Barras de 0 a 4; <paramref name="activo"/> = conectado; <paramref name="sinAnfitrion"/> = Ubuntu no responde.</summary>
    public static Bitmap Barras(int barras, bool activo, int tam, Color frente, bool sinAnfitrion = false)
    {
        var bmp = new Bitmap(tam, tam);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        var apagado = Color.FromArgb(90, frente);
        float ancho = tam / 6f, hueco = tam / 12f;
        for (var i = 0; i < 4; i++)
        {
            var alto = tam * (0.3f + 0.2f * i);
            var x = hueco + i * (ancho + hueco);
            using var b = new SolidBrush(activo && i < barras ? frente : apagado);
            g.FillRectangle(b, x, tam - alto - 1, ancho, alto);
        }
        if (sinAnfitrion)
        {
            using var p = new Pen(Color.FromArgb(220, 200, 40, 40), tam / 8f);
            g.DrawLine(p, tam * 0.55f, tam * 0.1f, tam * 0.95f, tam * 0.5f);
            g.DrawLine(p, tam * 0.95f, tam * 0.1f, tam * 0.55f, tam * 0.5f);
        }
        return bmp;
    }

    public static Icon IconoBandeja(int barras, bool activo, bool sinAnfitrion)
    {
        var claro = SystemInformation.HighContrast || EsTemaOscuro() ? Color.White : Color.FromArgb(30, 30, 30);
        using var bmp = Barras(barras, activo, 32, claro, sinAnfitrion);
        var h = bmp.GetHicon();
        try
        {
            return (Icon)Icon.FromHandle(h).Clone();
        }
        finally
        {
            DestroyIcon(h);
        }
    }

    public static bool EsTemaOscuro()
    {
        try
        {
            using var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return k?.GetValue("SystemUsesLightTheme") is int v && v == 0;
        }
        catch (System.Security.SecurityException)
        {
            return false;
        }
    }
}
