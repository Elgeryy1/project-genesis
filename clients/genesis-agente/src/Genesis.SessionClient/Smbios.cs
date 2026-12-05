using System.Text;

namespace Genesis.SessionClient;

/// <summary>
/// Token de arranque que el anfitrión pone en las «OEM strings» (SMBIOS tipo 11)
/// de la VM: <c>genesis-token:&lt;64 hex&gt;</c>. En Windows se lee con
/// <c>GetSystemFirmwareTable('RSMB')</c>, que devuelve una cabecera de 8 bytes
/// (RawSMBIOSData) seguida de la tabla.
/// </summary>
public static class Smbios
{
    public const string Prefijo = "genesis-token:";

    /// <param name="rsmb">Lo que devuelve GetSystemFirmwareTable('RSMB', 0).</param>
    public static string? Token(ReadOnlySpan<byte> rsmb)
    {
        if (rsmb.Length < 8) return null;
        var largo = BitConverter.ToUInt32(rsmb.Slice(4, 4));
        var tabla = rsmb[8..];
        if (largo < (uint)tabla.Length) tabla = tabla[..(int)largo];
        var i = 0;
        while (i + 4 <= tabla.Length)
        {
            var tipo = tabla[i];
            var formateada = tabla[i + 1];
            if (formateada < 4 || i + formateada > tabla.Length) return null;
            // Cadenas: tras el área con formato, terminadas en 0 y la lista en 00.
            var j = i + formateada;
            var cadenas = new List<string>();
            while (j < tabla.Length)
            {
                var fin = tabla[j..].IndexOf((byte)0);
                if (fin < 0) return null;
                if (fin == 0)
                {
                    j++;
                    break;
                }
                cadenas.Add(Encoding.ASCII.GetString(tabla.Slice(j, fin)));
                j += fin + 1;
            }
            if (cadenas.Count == 0) j++; // estructura sin cadenas: termina en 00 00
            if (tipo == 11)
            {
                foreach (var c in cadenas)
                {
                    if (c.StartsWith(Prefijo, StringComparison.Ordinal) && Valido(c[Prefijo.Length..])) return c[Prefijo.Length..];
                }
            }
            if (tipo == 127) break;
            i = j;
        }
        return null;
    }

    public static bool Valido(string t) => t.Length == 64 && t.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');
}
