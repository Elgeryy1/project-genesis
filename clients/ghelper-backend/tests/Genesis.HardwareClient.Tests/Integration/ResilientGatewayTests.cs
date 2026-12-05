using System.Diagnostics;
using Genesis.HardwareClient.Acpi;
using Genesis.HardwareClient.Tests.Support;
using Genesis.HardwareClient.Transport;
using Xunit;

namespace Genesis.HardwareClient.Tests.Integration;

/// <summary>
/// La costura de G-Helper no debe congelar la interfaz cuando el anfitrión no
/// responde (fallo de la primera ronda en el G14, 2026-12-04) y debe volver a
/// conectar sola cuando aparece.
/// </summary>
public class ResilientGatewayTests
{
    private const uint Dsts = 0x53545344;
    private const uint PerformanceMode = 0x00120075;

    /// <summary>Transporte que se puede «desenchufar»: abajo, cada conexión falla al momento.</summary>
    private sealed class SwitchableTransport(Func<IHwTransport?> inner) : IHwTransport
    {
        public volatile bool Up;
        public int Attempts;
        public string Description => "conmutado";

        public ValueTask<Stream> ConnectAsync(CancellationToken ct)
        {
            Interlocked.Increment(ref Attempts);
            var t = inner();
            if (!Up || t is null) throw new IOException("anfitrión desenchufado");
            return t.ConnectAsync(ct);
        }
    }

    private static ResilientAcpiOptions Rapidas => new()
    {
        ProbeInterval = TimeSpan.FromMilliseconds(150),
        ConnectedProbeInterval = TimeSpan.FromMilliseconds(300),
    };

    [Fact]
    public void Sin_anfitrion_las_llamadas_vuelven_al_momento_con_ceros()
    {
        var t = new SwitchableTransport(() => null);
        using var g = new ResilientAcpiGateway(t, Rapidas);
        Assert.False(g.WaitConnected(TimeSpan.FromMilliseconds(300)));

        var sw = Stopwatch.StartNew();
        for (var i = 0; i < 50; i++)
        {
            var o = g.Call(Dsts, AsusAcpiTranslator.Args(PerformanceMode), 16);
            Assert.All(o, b => Assert.Equal(0, b));
        }
        sw.Stop();

        Assert.True(sw.ElapsedMilliseconds < 500, $"50 llamadas tardaron {sw.ElapsedMilliseconds} ms");
        Assert.Equal(50, g.FastFailCount);
        Assert.False(g.Connected);
    }

    [Fact]
    [Trait("Categoria", "Integracion")]
    public async Task Conecta_cuando_aparece_el_anfitrion_y_se_desconecta_si_cae()
    {
        await using var lab = await LabServer.StartAsync();
        var t = new SwitchableTransport(lab.Transport);
        using var g = new ResilientAcpiGateway(t, Rapidas);
        var cambios = new List<bool>();
        g.ConnectionChanged += (_, c) => { lock (cambios) cambios.Add(c); };

        Assert.False(g.WaitConnected(TimeSpan.FromMilliseconds(400)));
        t.Up = true;
        Assert.True(g.WaitConnected(TimeSpan.FromSeconds(5)), "no reconectó al volver el anfitrión");

        var leido = BitConverter.ToInt32(g.Call(Dsts, AsusAcpiTranslator.Args(PerformanceMode), 16));
        Assert.True((leido & 0x10000) != 0, $"DSTS PerformanceMode = 0x{leido:X}");
        Assert.Equal("GA403WP", g.HostModel);

        t.Up = false;
        await lab.DisposeAsync();
        var sw = Stopwatch.StartNew();
        g.Call(Dsts, AsusAcpiTranslator.Args(PerformanceMode), 16);   // esta descubre la caída
        g.Call(Dsts, AsusAcpiTranslator.Args(PerformanceMode), 16);   // esta ya es inmediata
        sw.Stop();
        Assert.False(g.Connected);
        Assert.True(sw.Elapsed < TimeSpan.FromSeconds(6), $"tardó {sw.Elapsed}");
        lock (cambios) Assert.Equal(new[] { true, false }, cambios);
    }

    [Fact]
    [Trait("Categoria", "Integracion")]
    public async Task Nota_la_caida_sin_que_G_Helper_llame()
    {
        var lab = await LabServer.StartAsync();
        var t = new SwitchableTransport(lab.Transport) { Up = true };
        using var g = new ResilientAcpiGateway(t, Rapidas);
        Assert.True(g.WaitConnected(TimeSpan.FromSeconds(5)));

        t.Up = false;
        await lab.DisposeAsync();
        var hasta = DateTime.UtcNow.AddSeconds(5);
        while (g.Connected && DateTime.UtcNow < hasta) await Task.Delay(50);
        Assert.False(g.Connected, "no notó la caída del anfitrión sin llamadas");
        Assert.Equal(0, g.FastFailCount);
    }
}
