using System.Text;
using System.Text.Json;
using Genesis.SessionClient;

namespace Genesis.SessionClient.Tests;

public class ProtocoloTests
{
    private const string T = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    private static DelAnfitrion? Leer(string json) => Protocolo.Interpretar(Encoding.UTF8.GetBytes(json));

    [Fact]
    public void Hola_tiene_el_formato_del_anfitrion()
    {
        using var d = JsonDocument.Parse(Protocolo.Hola(T, 1920, 1080));
        var r = d.RootElement;
        Assert.Equal("hello", r.GetProperty("type").GetString());
        Assert.Equal("genesis.sesion/v1", r.GetProperty("version").GetString());
        Assert.Equal(T, r.GetProperty("token").GetString());
        Assert.Equal(1920, r.GetProperty("screen").GetProperty("w").GetInt32());
        Assert.Equal(4, r.EnumerateObject().Count());
    }

    [Fact]
    public void Lanzar_y_eventos_validan_lo_que_mandan()
    {
        Assert.Equal("{\"type\":\"launch_app\",\"app_id\":\"navegador\"}", Encoding.UTF8.GetString(Protocolo.Lanzar("navegador")));
        Assert.Throws<ArgumentException>(() => Protocolo.Lanzar("../../bin/sh"));
        Assert.Equal("{\"type\":\"window_event\",\"id\":7,\"event\":\"close\"}", Encoding.UTF8.GetString(Protocolo.Evento(7, "close")));
        Assert.Throws<ArgumentException>(() => Protocolo.Evento(7, "rm"));
        Assert.Equal("{\"type\":\"window_moved\",\"id\":7,\"rect\":{\"x\":-8,\"y\":0,\"w\":800,\"h\":600}}",
            Encoding.UTF8.GetString(Protocolo.Movida(7, new Rect(-8, 0, 800, 600))));
        Assert.Throws<ArgumentException>(() => Protocolo.Movida(7, new Rect(0, 0, 0, 600)));
    }

    [Fact]
    public void Interpreta_los_mensajes_del_anfitrion()
    {
        // Tal como los serializa genesis-lanzador (serde).
        var b = Assert.IsType<Bienvenida>(Leer("{\"type\":\"welcome\",\"version\":\"genesis.sesion/v1\",\"apps\":[{\"app_id\":\"navegador\",\"name\":\"Chrome (aislado)\",\"domain\":\"disposable\",\"color\":\"#e8590c\"}]}"));
        Assert.Equal(new App("navegador", "Chrome (aislado)", "disposable", "#e8590c"), Assert.Single(b.Apps));
        var v = Assert.IsType<VentanaAbierta>(Leer("{\"type\":\"window_opened\",\"id\":3,\"app_id\":\"navegador\",\"name\":\"Chrome (aislado)\",\"domain\":\"disposable\",\"color\":\"#e8590c\",\"rect\":{\"x\":320,\"y\":180,\"w\":1280,\"h\":720}}"));
        Assert.Equal(new Rect(320, 180, 1280, 720), v.Rect);
        Assert.Equal(new VentanaCerrada(3), Leer("{\"type\":\"window_closed\",\"id\":3}"));
        Assert.IsType<Pong>(Leer("{\"type\":\"pong\"}"));
        Assert.Equal(new ErrorAnfitrion("rate_limited", "x"), Leer("{\"type\":\"error\",\"code\":\"rate_limited\",\"message\":\"x\"}"));
    }

    [Theory]
    [InlineData("no es json")]
    [InlineData("{\"type\":\"welcome\",\"version\":\"genesis.sesion/v2\",\"apps\":[]}")]
    [InlineData("{\"type\":\"window_opened\",\"id\":1,\"app_id\":\"navegador\",\"name\":\"x\",\"domain\":\"disposable\",\"color\":\"red\",\"rect\":{\"x\":0,\"y\":0,\"w\":1,\"h\":1}}")]
    [InlineData("{\"type\":\"window_opened\",\"id\":1,\"app_id\":\"navegador\",\"name\":\"x\",\"domain\":\"disposable\",\"color\":\"#ffffff\",\"rect\":{\"x\":0,\"y\":0,\"w\":0,\"h\":1}}")]
    [InlineData("{\"type\":\"window_opened\",\"id\":-1,\"app_id\":\"navegador\",\"name\":\"x\",\"domain\":\"disposable\",\"color\":\"#ffffff\",\"rect\":{\"x\":0,\"y\":0,\"w\":1,\"h\":1}}")]
    [InlineData("{\"type\":\"otra_cosa\"}")]
    [InlineData("[]")]
    public void Lo_raro_se_ignora(string json) => Assert.Null(Leer(json));

    [Fact]
    public async Task Tramas_ida_y_vuelta_y_limites()
    {
        using var m = new MemoryStream();
        await Protocolo.EscribirAsync(m, Protocolo.Ping(), CancellationToken.None);
        m.Position = 0;
        Assert.Equal(Protocolo.Ping(), await Protocolo.LeerAsync(m, CancellationToken.None));
        Assert.Null(await Protocolo.LeerAsync(m, CancellationToken.None));
        using var grande = new MemoryStream([0x00, 0x01, 0x00, 0x01]); // 65537 bytes
        await Assert.ThrowsAsync<InvalidDataException>(() => Protocolo.LeerAsync(grande, CancellationToken.None));
    }

    [Fact]
    public void Fuzz_no_lanza_excepciones()
    {
        var azar = new Random(4242);
        var base_ = Encoding.UTF8.GetBytes("{\"type\":\"window_opened\",\"id\":3,\"app_id\":\"navegador\",\"name\":\"Chrome (aislado)\",\"domain\":\"disposable\",\"color\":\"#e8590c\",\"rect\":{\"x\":320,\"y\":180,\"w\":1280,\"h\":720}}");
        for (var i = 0; i < 20000; i++)
        {
            var m = (byte[])base_.Clone();
            for (var k = azar.Next(6); k > 0; k--) m[azar.Next(m.Length)] = (byte)azar.Next(256);
            _ = Protocolo.Interpretar(m);
            var r = new byte[azar.Next(64)];
            azar.NextBytes(r);
            _ = Smbios.Token(r);
        }
    }
}

public class SmbiosTests
{
    private const string T = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    private static byte[] Estructura(byte tipo, byte[] formateada, params string[] cadenas)
    {
        var b = new List<byte> { tipo, (byte)(4 + formateada.Length), 0x00, 0x10 };
        b.AddRange(formateada);
        if (cadenas.Length == 0)
        {
            b.AddRange(new byte[] { 0, 0 });
        }
        else
        {
            foreach (var c in cadenas)
            {
                b.AddRange(Encoding.ASCII.GetBytes(c));
                b.Add(0);
            }
            b.Add(0);
        }
        return b.ToArray();
    }

    private static byte[] Rsmb(params byte[][] estructuras)
    {
        var tabla = estructuras.SelectMany(x => x).ToArray();
        var cab = new byte[8];
        BitConverter.GetBytes((uint)tabla.Length).CopyTo(cab, 4);
        return [.. cab, .. tabla];
    }

    [Fact]
    public void Encuentra_el_token_en_las_cadenas_oem()
    {
        var raw = Rsmb(
            Estructura(1, [1, 2, 3, 0], "ASUSTeK", "GA403WP"),
            Estructura(11, [2], "otra cosa", Smbios.Prefijo + T),
            Estructura(127, []));
        Assert.Equal(T, Smbios.Token(raw));
    }

    [Fact]
    public void Sin_token_o_con_token_malo_no_hay_token()
    {
        Assert.Null(Smbios.Token(Rsmb(Estructura(11, [1], Smbios.Prefijo + "corto"), Estructura(127, []))));
        Assert.Null(Smbios.Token(Rsmb(Estructura(11, [1], Smbios.Prefijo + T.ToUpperInvariant()), Estructura(127, []))));
        // El token solo cuenta en el tipo 11.
        Assert.Null(Smbios.Token(Rsmb(Estructura(1, [1], Smbios.Prefijo + T), Estructura(127, []))));
        Assert.Null(Smbios.Token([1, 2, 3]));
    }
}
