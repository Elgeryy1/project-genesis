using System.Security.Cryptography;
using System.Text;
using Genesis.SessionClient;

namespace Genesis.SessionClient.Tests;

public class DescargasTests
{
    private const string H = "cf04af86dc085268c5f4470fbae49b18afbc221b78096aab842d934a76bad0ab";

    private static DelAnfitrion? Leer(string json) => Protocolo.Interpretar(Encoding.UTF8.GetBytes(json));

    [Fact]
    public void Interpreta_los_mensajes_de_descarga()
    {
        // Tal como los serializa genesis-lanzador (serde).
        var d = Assert.IsType<DescargaLista>(Leer($"{{\"type\":\"download_ready\",\"id\":4,\"name\":\"hello-2.12.tar.gz\",\"size\":1017723,\"sha256\":\"{H}\",\"scan\":\"clean\"}}"));
        Assert.Equal(new DescargaLista(4, "hello-2.12.tar.gz", 1017723, H, true), d);
        Assert.False(Assert.IsType<DescargaLista>(Leer($"{{\"type\":\"download_ready\",\"id\":4,\"name\":\"a\",\"size\":1,\"sha256\":\"{H}\",\"scan\":\"unscanned\"}}")).Analizada);
        var t = Assert.IsType<TrozoDescarga>(Leer("{\"type\":\"download_chunk\",\"id\":4,\"offset\":0,\"data\":\"Zm9vYmFy\"}"));
        Assert.Equal("foobar", Encoding.ASCII.GetString(t.Datos));
        Assert.Equal(new FinDescarga(4), Leer("{\"type\":\"download_end\",\"id\":4}"));
        Assert.Equal(new DescargaAbortada(4), Leer("{\"type\":\"download_aborted\",\"id\":4}"));
        Assert.Equal(new DescargaBloqueada("eicar.com", "Eicar-Test-Signature"), Leer("{\"type\":\"download_blocked\",\"name\":\"eicar.com\",\"threat\":\"Eicar-Test-Signature\"}"));
        Assert.Equal("{\"type\":\"download_decision\",\"id\":4,\"accept\":true}", Encoding.UTF8.GetString(Protocolo.Decision(4, true)));
    }

    [Theory]
    [InlineData("{\"type\":\"download_ready\",\"id\":1,\"name\":\"a\",\"size\":1,\"sha256\":\"ABC\",\"scan\":\"clean\"}")]
    [InlineData("{\"type\":\"download_ready\",\"id\":1,\"name\":\"a\",\"size\":-1,\"sha256\":\"" + H + "\",\"scan\":\"clean\"}")]
    [InlineData("{\"type\":\"download_ready\",\"id\":1,\"name\":\"a\",\"size\":99999999999,\"sha256\":\"" + H + "\",\"scan\":\"clean\"}")]
    [InlineData("{\"type\":\"download_ready\",\"id\":1,\"name\":\"a\",\"size\":1,\"sha256\":\"" + H + "\",\"scan\":\"maybe\"}")]
    [InlineData("{\"type\":\"download_chunk\",\"id\":1,\"offset\":-5,\"data\":\"AA==\"}")]
    [InlineData("{\"type\":\"download_chunk\",\"id\":1,\"offset\":0,\"data\":\"no es base64!\"}")]
    [InlineData("{\"type\":\"download_end\"}")]
    public void Descargas_raras_se_ignoran(string json) => Assert.Null(Leer(json));

    [Fact]
    public void Trozo_demasiado_grande_se_ignora()
    {
        var b64 = Convert.ToBase64String(new byte[Protocolo.MaxTrozo + 3]);
        Assert.Null(Leer($"{{\"type\":\"download_chunk\",\"id\":1,\"offset\":0,\"data\":\"{b64}\"}}"));
        b64 = Convert.ToBase64String(new byte[45 * 1024]);
        Assert.IsType<TrozoDescarga>(Leer($"{{\"type\":\"download_chunk\",\"id\":1,\"offset\":0,\"data\":\"{b64}\"}}"));
    }

    [Theory]
    [InlineData("hello-2.12.tar.gz", "hello-2.12.tar.gz")]
    [InlineData("a<b>c:d\"e/f\\g|h?i*j", "a_b_c_d_e_f_g_h_i_j")]
    [InlineData("CON", "_CON")]
    [InlineData("con.txt", "_con.txt")]
    [InlineData("COM1.tar.gz", "_COM1.tar.gz")]
    [InlineData("COMMANDO.txt", "COMMANDO.txt")]
    [InlineData("factura.pdf. . ", "factura.pdf")]
    [InlineData(" ...", "descarga")]
    [InlineData("..\\..\\Windows\\System32\\x.dll", ".._.._Windows_System32_x.dll")]
    public void Nombres_como_el_anfitrion(string entrada, string esperado) => Assert.Equal(esperado, Descargas.NombreSeguro(entrada));

    [Fact]
    public void Nombre_libre_sin_pisar_nada()
    {
        var d = Directory.CreateTempSubdirectory("genesis").FullName;
        try
        {
            Assert.Equal(Path.Combine(d, "a.zip"), Descargas.Unico(d, "a.zip", ".parcial"));
            File.WriteAllText(Path.Combine(d, "a.zip"), "");
            File.WriteAllText(Path.Combine(d, "a (1).zip.parcial"), "");
            Assert.Equal(Path.Combine(d, "a (2).zip"), Descargas.Unico(d, "a.zip", ".parcial"));
        }
        finally
        {
            Directory.Delete(d, true);
        }
    }

    private static DescargaLista Lista(byte[] b) => new(1, "x", b.Length, Convert.ToHexStringLower(SHA256.HashData(b)), true);

    [Fact]
    public void Recepcion_correcta()
    {
        var datos = RandomNumberGenerator.GetBytes(100_000);
        using var ms = new MemoryStream();
        using var r = new Recepcion(Lista(datos), ms);
        for (var o = 0; o < datos.Length; o += 45 * 1024) r.Escribir(o, datos.AsSpan(o, Math.Min(45 * 1024, datos.Length - o)));
        Assert.True(r.Terminar());
        Assert.Equal(datos, ms.ToArray());
    }

    [Fact]
    public void Recepcion_rechaza_desorden_exceso_y_hash_malo()
    {
        var datos = Encoding.ASCII.GetBytes("foobar");
        using (var r = new Recepcion(Lista(datos), new MemoryStream()))
        {
            Assert.Throws<InvalidDataException>(() => r.Escribir(3, datos.AsSpan(3)));
            r.Escribir(0, datos);
            Assert.Throws<InvalidDataException>(() => r.Escribir(6, "x"u8));
        }
        using (var r = new Recepcion(Lista(datos), new MemoryStream()))
        {
            r.Escribir(0, "fooba"u8);
            Assert.False(r.Terminar()); // falta un byte
        }
        using (var r = new Recepcion(Lista(datos), new MemoryStream()))
        {
            r.Escribir(0, "foobaz"u8);
            Assert.False(r.Terminar()); // mismo tamaño, otro contenido
        }
    }
}
