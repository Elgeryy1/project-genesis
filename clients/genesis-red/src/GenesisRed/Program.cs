using System.Text.Json;
using Genesis.NetworkClient;

namespace GenesisRed;

/// <summary>
/// Genesis Red: el Wi-Fi del portátil desde el Windows de la VM de Project
/// Genesis. Un icono en la bandeja con un panel como el de Windows; quien maneja
/// la tarjeta Wi-Fi es el anfitrión Ubuntu (genesis-netd, 10.0.2.2:47801).
///
///   GenesisRed.exe                    bandeja (una sola instancia)
///   GenesisRed.exe --probar FICHERO   escribe versión, estado y redes en FICHERO
///                                     (JSON) y sale; código 0 si el anfitrión responde
/// GENESIS_RED=host:puerto cambia la dirección del anfitrión (solo para pruebas).
/// </summary>
internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        var opciones = Opciones();
        if (args.Length == 2 && args[0] == "--probar")
        {
            return Probar(args[1], opciones).GetAwaiter().GetResult();
        }

        using var unico = new Mutex(true, @"Local\GenesisRed", out var primero);
        if (!primero)
        {
            return 0;
        }
        ApplicationConfiguration.Initialize();
        Application.Run(new TrayContext(new NetClient(opciones)));
        return 0;
    }

    private static NetClientOptions Opciones()
    {
        var e = Environment.GetEnvironmentVariable("GENESIS_RED");
        if (string.IsNullOrWhiteSpace(e) || !e.Contains(':')) return new NetClientOptions();
        var i = e.LastIndexOf(':');
        return new NetClientOptions { Host = e[..i], Port = int.Parse(e[(i + 1)..]) };
    }

    private static async Task<int> Probar(string fichero, NetClientOptions opciones)
    {
        var c = new NetClient(opciones);
        object salida;
        int rc;
        try
        {
            var version = await c.VersionAsync();
            var estado = await c.StatusAsync();
            var redes = await c.ScanAsync(rescan: false);
            salida = new { ok = true, version, estado, redes = redes.Count, primera = redes.FirstOrDefault()?.Ssid };
            rc = 0;
        }
        catch (Exception e) when (e is NetUnavailableException or NetApiException)
        {
            salida = new { ok = false, error = e.Message };
            rc = 1;
        }
        await File.WriteAllTextAsync(fichero, JsonSerializer.Serialize(salida));
        return rc;
    }
}
