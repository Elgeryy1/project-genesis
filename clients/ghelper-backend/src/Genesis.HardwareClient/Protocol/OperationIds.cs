using System.Security.Cryptography;

namespace Genesis.HardwareClient.Protocol;

/// <summary>
/// Identificadores de operación: 1–64 caracteres <c>[A-Za-z0-9_-]</c>. El
/// identificador es la clave de idempotencia del servidor, así que debe ser
/// único por petición lógica y repetirse tal cual en cada reintento.
/// </summary>
public static class OperationIds
{
    /// <summary>Longitud máxima admitida por el servidor.</summary>
    public const int MaxLength = 64;

    private static long _counter;

    /// <summary>Misma regla que <c>valid_op_id</c> en <c>genesis-common</c>.</summary>
    public static bool IsValid(string? id)
    {
        if (string.IsNullOrEmpty(id) || id.Length > MaxLength)
        {
            return false;
        }

        foreach (var c in id)
        {
            var ok = c is (>= 'a' and <= 'z') or (>= 'A' and <= 'Z') or (>= '0' and <= '9') or '-' or '_';
            if (!ok)
            {
                return false;
            }
        }

        return true;
    }

    /// <summary>
    /// Genera un identificador nuevo: prefijo, 64 bits aleatorios y un contador
    /// del proceso. El contador garantiza unicidad local; la parte aleatoria
    /// evita choques entre arranques del invitado.
    /// </summary>
    public static string NewId(string prefix = "gh")
    {
        if (!IsValid(prefix) || prefix.Length > 24)
        {
            throw new ArgumentException("prefijo no válido: 1–24 caracteres [A-Za-z0-9_-]", nameof(prefix));
        }

        Span<byte> random = stackalloc byte[8];
        RandomNumberGenerator.Fill(random);
        var n = Interlocked.Increment(ref _counter);
        return $"{prefix}-{Convert.ToHexStringLower(random)}-{n:x}";
    }
}
