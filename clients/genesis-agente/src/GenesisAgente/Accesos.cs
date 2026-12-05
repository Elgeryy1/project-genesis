using Genesis.SessionClient;

namespace GenesisAgente;

/// <summary>
/// Accesos del menú Inicio para las aplicaciones del catálogo del anfitrión
/// («Chrome (aislado).lnk» → GenesisAgente.exe --lanzar navegador). Solo toca
/// los accesos que ha creado él (lista en %LOCALAPPDATA%\Genesis\accesos.txt).
/// </summary>
internal static class Accesos
{
    private static string Carpeta => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Genesis");
    private static string Lista => Path.Combine(Carpeta, "accesos.txt");
    private static string Inicio => Environment.GetFolderPath(Environment.SpecialFolder.Programs);

    private static string NombreFichero(App a) =>
        string.Concat(a.Nombre.Where(c => Array.IndexOf(Path.GetInvalidFileNameChars(), c) < 0)) + ".lnk";

    public static void Sincronizar(IReadOnlyList<App> apps)
    {
        Directory.CreateDirectory(Carpeta);
        var antes = File.Exists(Lista) ? File.ReadAllLines(Lista).ToHashSet(StringComparer.OrdinalIgnoreCase) : [];
        var ahora = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var a in apps)
        {
            var lnk = Path.Combine(Inicio, NombreFichero(a));
            var ico = Path.Combine(Carpeta, a.AppId + ".ico");
            try
            {
                Iconos.Guardar(ColorTranslator.FromHtml(a.Color), ico);
                Crear(lnk, Environment.ProcessPath!, $"--lanzar {a.AppId}", ico, $"{a.Nombre}: se abre en un entorno aislado de Project Genesis");
                ahora.Add(lnk);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException)
            {
                Registro.Escribir($"no se pudo crear el acceso {lnk}: {e.Message}");
            }
        }
        foreach (var viejo in antes.Except(ahora))
        {
            if (Path.GetDirectoryName(viejo) == Inicio && viejo.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase)) File.Delete(viejo);
        }
        File.WriteAllLines(Lista, ahora);
    }

    private static void Crear(string lnk, string destino, string argumentos, string icono, string descripcion)
    {
        var tipo = Type.GetTypeFromProgID("WScript.Shell") ?? throw new IOException("WScript.Shell no disponible");
        dynamic shell = Activator.CreateInstance(tipo)!;
        try
        {
            dynamic a = shell.CreateShortcut(lnk);
            a.TargetPath = destino;
            a.Arguments = argumentos;
            a.IconLocation = icono + ",0";
            a.Description = descripcion;
            a.WorkingDirectory = Path.GetDirectoryName(destino);
            a.Save();
        }
        finally
        {
            System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shell);
        }
    }
}

internal static class Registro
{
    private static readonly object Cerrojo = new();

    public static void Escribir(string m)
    {
        try
        {
            var d = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Genesis");
            Directory.CreateDirectory(d);
            lock (Cerrojo)
            {
                File.AppendAllText(Path.Combine(d, "agente.log"), $"{DateTime.Now:s} {m}{Environment.NewLine}");
            }
        }
        catch (IOException)
        {
        }
    }
}
