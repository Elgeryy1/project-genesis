using System.Text;
using Genesis.HardwareClient.Protocol;

namespace Genesis.HardwareClient.Tests.Unit;

/// <summary>Mismos casos que las pruebas de tramas de genesis-common, más los propios de .NET.</summary>
public sealed class FrameCodecTests
{
    [Fact]
    public void La_cabecera_es_u32_big_endian()
    {
        var f = FrameCodec.Encode(Encoding.UTF8.GetBytes("{\"a\":1}"));
        Assert.Equal(new byte[] { 0, 0, 0, 7 }, f[..4]);
        Assert.Equal("{\"a\":1}", Encoding.UTF8.GetString(f, 4, 7));

        var big = FrameCodec.Encode(new byte[0x0102]);
        Assert.Equal(new byte[] { 0, 0, 1, 2 }, big[..4]);
    }

    [Fact]
    public async Task Ida_y_vuelta_y_cierre_limpio()
    {
        using var ms = new MemoryStream();
        await FrameCodec.WriteAsync(ms, Encoding.UTF8.GetBytes("{\"a\":1}"), CancellationToken.None);
        await FrameCodec.WriteAsync(ms, Encoding.UTF8.GetBytes("{}"), CancellationToken.None);
        ms.Position = 0;
        Assert.Equal("{\"a\":1}", Encoding.UTF8.GetString((await FrameCodec.ReadAsync(ms, CancellationToken.None))!));
        Assert.Equal("{}", Encoding.UTF8.GetString((await FrameCodec.ReadAsync(ms, CancellationToken.None))!));
        Assert.Null(await FrameCodec.ReadAsync(ms, CancellationToken.None));
    }

    [Fact]
    public void Trama_vacia_rechazada_al_escribir_y_al_leer()
    {
        Assert.Equal(FrameError.Empty, Assert.Throws<FrameException>(() => FrameCodec.Encode([])).Kind);
        Assert.Equal(FrameError.Empty, Assert.Throws<FrameException>(() => FrameCodec.TryDecode(new byte[4], out _, out _)).Kind);
    }

    [Fact]
    public void El_maximo_exacto_cabe_y_uno_mas_no()
    {
        var f = FrameCodec.Encode(new byte[FrameCodec.MaxFrame]);
        Assert.True(FrameCodec.TryDecode(f, out var p, out var used));
        Assert.Equal(FrameCodec.MaxFrame, p.Length);
        Assert.Equal(f.Length, used);
        Assert.Equal(FrameError.TooLarge,
            Assert.Throws<FrameException>(() => FrameCodec.Encode(new byte[FrameCodec.MaxFrame + 1])).Kind);
    }

    [Fact]
    public async Task Trama_demasiado_grande_se_rechaza_sin_leer_el_contenido()
    {
        // Cabecera de 64 KiB + 1 y solo dos bytes detrás: debe fallar por tamaño, no por truncado.
        var data = new byte[] { 0, 1, 0, 1, (byte)'x', (byte)'x' };
        using var ms = new MemoryStream(data);
        var e = await Assert.ThrowsAsync<FrameException>(async () => await FrameCodec.ReadAsync(ms, CancellationToken.None));
        Assert.Equal(FrameError.TooLarge, e.Kind);
        Assert.Equal(4, ms.Position);
    }

    [Fact]
    public async Task Trama_truncada_es_un_error()
    {
        using var body = new MemoryStream([0, 0, 0, 10, (byte)'a', (byte)'b', (byte)'c']);
        Assert.Equal(FrameError.Truncated,
            (await Assert.ThrowsAsync<FrameException>(async () => await FrameCodec.ReadAsync(body, CancellationToken.None))).Kind);

        using var header = new MemoryStream([0, 0]);
        Assert.Equal(FrameError.Truncated,
            (await Assert.ThrowsAsync<FrameException>(async () => await FrameCodec.ReadAsync(header, CancellationToken.None))).Kind);
    }

    [Fact]
    public void TryDecode_espera_a_tener_la_trama_completa()
    {
        var f = FrameCodec.Encode("{\"x\":2}"u8);
        for (var n = 0; n < f.Length; n++)
        {
            Assert.False(FrameCodec.TryDecode(f.AsSpan(0, n), out _, out _));
        }

        var two = f.Concat(f).ToArray();
        Assert.True(FrameCodec.TryDecode(two, out _, out var used));
        Assert.Equal(f.Length, used);
    }
}
