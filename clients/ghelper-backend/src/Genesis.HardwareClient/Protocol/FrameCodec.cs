using System.Buffers.Binary;

namespace Genesis.HardwareClient.Protocol;

/// <summary>Motivo por el que una trama no es válida.</summary>
public enum FrameError
{
    /// <summary>Longitud cero: el servidor la trata como error y cierra.</summary>
    Empty,
    /// <summary>Más de <see cref="FrameCodec.MaxFrame"/> bytes de contenido.</summary>
    TooLarge,
    /// <summary>La conexión se cerró a mitad de la cabecera o del contenido.</summary>
    Truncated,
}

/// <summary>Trama no válida o incompleta. Tras ella hay que cerrar la conexión.</summary>
public sealed class FrameException : IOException
{
    public FrameException(FrameError kind, string message) : base(message) => Kind = kind;

    public FrameError Kind { get; }
}

/// <summary>
/// Tramas de los canales de Genesis (ADR-0005, <c>genesis-common</c>): longitud
/// <c>u32</c> big-endian seguida de un JSON UTF-8 de 1 a 65 536 bytes.
/// </summary>
public static class FrameCodec
{
    /// <summary>Tamaño máximo del contenido de una trama (64 KiB).</summary>
    public const int MaxFrame = 64 * 1024;

    /// <summary>Tamaño de la cabecera de longitud.</summary>
    public const int HeaderSize = 4;

    /// <summary>Codifica una trama completa (cabecera + contenido).</summary>
    public static byte[] Encode(ReadOnlySpan<byte> payload)
    {
        Check(payload.Length);
        var frame = new byte[HeaderSize + payload.Length];
        BinaryPrimitives.WriteUInt32BigEndian(frame, (uint)payload.Length);
        payload.CopyTo(frame.AsSpan(HeaderSize));
        return frame;
    }

    /// <summary>
    /// Intenta decodificar una trama al principio de <paramref name="buffer"/>.
    /// Devuelve <c>false</c> si aún faltan bytes. Lanza <see cref="FrameException"/>
    /// si la cabecera anuncia una longitud no válida, sin mirar el contenido.
    /// </summary>
    public static bool TryDecode(ReadOnlySpan<byte> buffer, out byte[] payload, out int consumed)
    {
        payload = [];
        consumed = 0;
        if (buffer.Length < HeaderSize)
        {
            return false;
        }

        var n = BinaryPrimitives.ReadUInt32BigEndian(buffer);
        CheckAnnounced(n);
        if (buffer.Length < HeaderSize + (int)n)
        {
            return false;
        }

        payload = buffer.Slice(HeaderSize, (int)n).ToArray();
        consumed = HeaderSize + (int)n;
        return true;
    }

    /// <summary>Escribe una trama en el flujo.</summary>
    public static async ValueTask WriteAsync(Stream stream, ReadOnlyMemory<byte> payload, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(stream);
        var frame = Encode(payload.Span);
        await stream.WriteAsync(frame, ct).ConfigureAwait(false);
        await stream.FlushAsync(ct).ConfigureAwait(false);
    }

    /// <summary>
    /// Lee una trama. Devuelve <c>null</c> si el otro extremo cerró la conexión
    /// antes de empezar una trama nueva (igual que <c>read_frame</c> en Rust).
    /// </summary>
    public static async ValueTask<byte[]?> ReadAsync(Stream stream, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(stream);
        var header = new byte[HeaderSize];
        var got = await ReadUpToAsync(stream, header, ct).ConfigureAwait(false);
        if (got == 0)
        {
            return null;
        }

        if (got < HeaderSize)
        {
            throw new FrameException(FrameError.Truncated, "conexión cerrada a mitad de la cabecera de trama");
        }

        var n = BinaryPrimitives.ReadUInt32BigEndian(header);
        // Se valida antes de reservar memoria: una cabecera hostil no puede pedir 4 GiB.
        CheckAnnounced(n);
        var body = new byte[n];
        if (await ReadUpToAsync(stream, body, ct).ConfigureAwait(false) < body.Length)
        {
            throw new FrameException(FrameError.Truncated, $"conexión cerrada a mitad de una trama de {n} bytes");
        }

        return body;
    }

    private static async ValueTask<int> ReadUpToAsync(Stream stream, byte[] buffer, CancellationToken ct)
    {
        var total = 0;
        while (total < buffer.Length)
        {
            var n = await stream.ReadAsync(buffer.AsMemory(total), ct).ConfigureAwait(false);
            if (n == 0)
            {
                break;
            }

            total += n;
        }

        return total;
    }

    private static void Check(int length)
    {
        if (length == 0)
        {
            throw new FrameException(FrameError.Empty, "trama vacía");
        }

        if (length > MaxFrame)
        {
            throw new FrameException(FrameError.TooLarge, $"trama de {length} bytes supera el máximo de {MaxFrame}");
        }
    }

    private static void CheckAnnounced(uint n)
    {
        if (n == 0)
        {
            throw new FrameException(FrameError.Empty, "trama vacía");
        }

        if (n > MaxFrame)
        {
            throw new FrameException(FrameError.TooLarge, $"trama de {n} bytes supera el máximo de {MaxFrame}");
        }
    }
}
