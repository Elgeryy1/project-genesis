using System.Security.Cryptography;

namespace Genesis.SessionClient;

/// <summary>
/// Descargas que llegan del anfitrión (cuarentena + antivirus + «Guardar» del
/// usuario). El agente las escribe con los permisos del propio usuario y no se
/// fía del anfitrión: nombre saneado, trozos en orden, tamaño y SHA-256
/// comprobados antes de dejar el fichero con su nombre final.
/// </summary>
public static class Descargas
{
    private static readonly string[] Reservados = ["CON", "PRN", "AUX", "NUL"];

    /// <summary>Nombre válido en Windows (mismas reglas que genesis-lanzador).</summary>
    public static string NombreSeguro(string nombre)
    {
        var n = new string(nombre.Select(c => char.IsControl(c) || "<>:\"/\\|?*".Contains(c) ? '_' : c).Take(120).ToArray());
        n = n.TrimEnd('.', ' ').TrimStart();
        if (n.Length == 0) return "descarga";
        var b = n.Split('.')[0].TrimEnd().ToUpperInvariant();
        var reservado = Reservados.Contains(b) || (b.Length == 4 && (b.StartsWith("COM", StringComparison.Ordinal) || b.StartsWith("LPT", StringComparison.Ordinal)) && char.IsAsciiDigit(b[3]));
        return reservado ? "_" + n : n;
    }

    /// <summary>Ruta libre en <paramref name="carpeta"/>: «a.zip», «a (1).zip»...</summary>
    public static string Unico(string carpeta, string nombre, string sufijoParcial)
    {
        var ext = Path.GetExtension(nombre);
        var b = Path.GetFileNameWithoutExtension(nombre);
        for (var i = 0; i < 1000; i++)
        {
            var r = Path.Combine(carpeta, i == 0 ? nombre : $"{b} ({i}){ext}");
            if (!File.Exists(r) && !Directory.Exists(r) && !File.Exists(r + sufijoParcial)) return r;
        }
        throw new IOException("no hay nombre libre");
    }

    /// <summary>Formato corto para el usuario: «1,0 MB».</summary>
    public static string Tamano(long b) => b switch
    {
        < 1024 => $"{b} bytes",
        < 1024 * 1024 => $"{b / 1024.0:0.#} KB",
        < 1024L * 1024 * 1024 => $"{b / (1024.0 * 1024):0.#} MB",
        _ => $"{b / (1024.0 * 1024 * 1024):0.##} GB",
    };
}

/// <summary>Recepción de una descarga aceptada: trozos en orden, sin pasarse
/// del tamaño anunciado; al final, tamaño y SHA-256 tienen que cuadrar.</summary>
public sealed class Recepcion : IDisposable
{
    private readonly Stream _destino;
    private readonly IncrementalHash _hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
    private readonly string _sha256;

    public Recepcion(DescargaLista d, Stream destino)
    {
        Descarga = d;
        _sha256 = d.Sha256;
        _destino = destino;
    }

    public DescargaLista Descarga { get; }
    public long Recibidos { get; private set; }

    public void Escribir(long offset, ReadOnlySpan<byte> datos)
    {
        if (offset != Recibidos) throw new InvalidDataException($"trozo fuera de orden ({offset}, se esperaba {Recibidos})");
        if (Recibidos + datos.Length > Descarga.Bytes) throw new InvalidDataException("más datos de los anunciados");
        _destino.Write(datos);
        _hash.AppendData(datos);
        Recibidos += datos.Length;
    }

    /// <summary>true si ha llegado todo y el SHA-256 es el anunciado.</summary>
    public bool Terminar()
    {
        _destino.Flush();
        return Recibidos == Descarga.Bytes && Convert.ToHexStringLower(_hash.GetHashAndReset()) == _sha256;
    }

    public void Dispose()
    {
        _destino.Dispose();
        _hash.Dispose();
    }
}
