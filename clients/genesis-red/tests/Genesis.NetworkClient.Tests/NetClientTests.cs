using System.Diagnostics;
using System.Net;
using System.Net.Sockets;

namespace Genesis.NetworkClient.Tests;

/// <summary>genesis-netd de verdad (Python) con su backend simulado, en un puerto libre.</summary>
public sealed class NetdSimulado : IDisposable
{
    private readonly Process _p;
    public int Port { get; }

    public NetdSimulado()
    {
        Port = PuertoLibre();
        var script = Path.Combine(RaizRepo(), "services", "genesis-netd", "genesis_netd.py");
        var psi = new ProcessStartInfo(OperatingSystem.IsWindows() ? "python" : "python3")
        {
            UseShellExecute = false, RedirectStandardError = true, RedirectStandardOutput = true, CreateNoWindow = true,
        };
        foreach (var a in new[] { script, "--simulado", "--listen", $"127.0.0.1:{Port}" }) psi.ArgumentList.Add(a);
        _p = Process.Start(psi) ?? throw new InvalidOperationException("no arranca python");
        _p.BeginErrorReadLine();
        _p.BeginOutputReadLine();
        var hasta = DateTime.UtcNow.AddSeconds(10);
        while (DateTime.UtcNow < hasta)
        {
            try { using var c = new TcpClient("127.0.0.1", Port); return; }
            catch (SocketException) { Thread.Sleep(100); }
        }
        throw new InvalidOperationException("genesis-netd no escucha");
    }

    public NetClient Cliente() => new(new NetClientOptions { Host = "127.0.0.1", Port = Port });

    public void Dispose()
    {
        try { _p.Kill(true); } catch (InvalidOperationException) { }
        _p.Dispose();
    }

    public static int PuertoLibre()
    {
        var l = new TcpListener(IPAddress.Loopback, 0);
        l.Start();
        var p = ((IPEndPoint)l.LocalEndpoint).Port;
        l.Stop();
        return p;
    }

    private static string RaizRepo()
    {
        var d = new DirectoryInfo(AppContext.BaseDirectory);
        while (d is not null && !File.Exists(Path.Combine(d.FullName, "services", "genesis-netd", "genesis_netd.py"))) d = d.Parent;
        return d?.FullName ?? throw new InvalidOperationException("no encuentro la raíz del repositorio");
    }
}

public class NetClientTests : IClassFixture<NetdSimuladoFixture>
{
    private readonly NetdSimuladoFixture _f;
    public NetClientTests(NetdSimuladoFixture f) => _f = f;

    [Fact]
    [Trait("Categoria", "Integracion")]
    public async Task Flujo_completo_contra_genesis_netd()
    {
        using var netd = new NetdSimulado();
        var c = netd.Cliente();

        Assert.Equal("1.0.0", await c.VersionAsync());
        Assert.False((await c.StatusAsync()).IsConnected);

        var redes = await c.ScanAsync();
        Assert.Equal("Casa", redes[0].Ssid);
        Assert.Equal("wpa2-wpa3", redes[0].Security);
        Assert.Equal(4, redes[0].Bars);
        Assert.Equal("5 GHz", redes[0].Band);
        Assert.Contains(redes, r => r.IsEnterprise && r.Ssid == "Insti");

        var mal = await Assert.ThrowsAsync<NetApiException>(() => c.ConnectAsync("Casa", "incorrecta1"));
        Assert.Equal("auth_failed", mal.Code);

        var st = await c.ConnectAsync("Casa", "clave-de-prueba");
        Assert.True(st.IsConnected);
        Assert.Equal("Casa", st.Ssid);

        Assert.Single(await c.SavedAsync());
        await c.SetAutoconnectAsync("Casa", false);
        Assert.False((await c.SavedAsync())[0].Autoconnect);

        Assert.False((await c.DisconnectAsync()).IsConnected);
        Assert.True((await c.ConnectAsync("Casa")).IsConnected);   // guardada: sin contraseña

        await c.ForgetAsync("Casa");
        Assert.Empty(await c.SavedAsync());
        var noGuardada = await Assert.ThrowsAsync<NetApiException>(() => c.ForgetAsync("Casa"));
        Assert.Equal("not_found", noGuardada.Code);

        Assert.True((await c.ConnectAsync("Insti", "x", identity: "alumno")).IsConnected);
        Assert.False((await c.SetRadioAsync(false)).Radio);
    }
}

/// <summary>Sin servidor o con un servidor mudo, el cliente nunca se queda colgado.</summary>
public class NetClientPlazosTests
{
    [Fact]
    public async Task Sin_servidor_falla_rapido()
    {
        var c = new NetClient(new NetClientOptions { Host = "127.0.0.1", Port = NetdSimulado.PuertoLibre() });
        var sw = Stopwatch.StartNew();
        await Assert.ThrowsAsync<NetUnavailableException>(() => c.StatusAsync());
        Assert.True(sw.Elapsed < TimeSpan.FromSeconds(3), $"tardó {sw.Elapsed}");
    }

    [Fact]
    public async Task Servidor_mudo_respeta_el_plazo()
    {
        var l = new TcpListener(IPAddress.Loopback, 0);
        l.Start();
        var port = ((IPEndPoint)l.LocalEndpoint).Port;
        _ = Task.Run(async () => { using var s = await l.AcceptTcpClientAsync(); await Task.Delay(10_000); });
        try
        {
            var c = new NetClient(new NetClientOptions { Host = "127.0.0.1", Port = port, QuickTimeout = TimeSpan.FromMilliseconds(600) });
            var sw = Stopwatch.StartNew();
            var e = await Assert.ThrowsAsync<NetUnavailableException>(() => c.StatusAsync());
            Assert.True(sw.Elapsed < TimeSpan.FromSeconds(2), $"tardó {sw.Elapsed}");
            Assert.Contains("no ha respondido", e.Message);
        }
        finally { l.Stop(); }
    }

    [Fact]
    public async Task Respuesta_basura_no_rompe()
    {
        var l = new TcpListener(IPAddress.Loopback, 0);
        l.Start();
        var port = ((IPEndPoint)l.LocalEndpoint).Port;
        _ = Task.Run(async () =>
        {
            using var s = await l.AcceptTcpClientAsync();
            var w = new StreamWriter(s.GetStream()) { AutoFlush = true };
            await w.WriteLineAsync("esto no es json");
        });
        try
        {
            var c = new NetClient(new NetClientOptions { Host = "127.0.0.1", Port = port });
            await Assert.ThrowsAsync<NetUnavailableException>(() => c.StatusAsync());
        }
        finally { l.Stop(); }
    }
}

/// <summary>Sin estado compartido: cada prueba arranca su propio genesis-netd.</summary>
public sealed class NetdSimuladoFixture;
