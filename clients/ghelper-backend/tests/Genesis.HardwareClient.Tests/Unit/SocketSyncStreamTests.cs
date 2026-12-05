using System.Net;
using System.Net.Sockets;
using Genesis.HardwareClient.Transport;
using Xunit;

namespace Genesis.HardwareClient.Tests.Unit;

/// <summary>
/// <see cref="SocketSyncStream"/> sobre TCP de loopback (en Linux no hay
/// viosock): ida y vuelta, lectura pendiente mientras se escribe y cancelación.
/// </summary>
public sealed class SocketSyncStreamTests
{
    private static (Socket cliente, Socket servidor) Par()
    {
        using var l = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
        l.Bind(new IPEndPoint(IPAddress.Loopback, 0));
        l.Listen(1);
        var c = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
        c.Connect(l.LocalEndPoint!);
        return (c, l.Accept());
    }

    [Fact]
    public async Task IdaYVuelta()
    {
        var (c, s) = Par();
        await using var a = new SocketSyncStream(c);
        await using var b = new SocketSyncStream(s);
        await a.WriteAsync("hola"u8.ToArray());
        var buf = new byte[4];
        await b.ReadExactlyAsync(buf);
        Assert.Equal("hola"u8.ToArray(), buf);
    }

    [Fact]
    public async Task EscribeConUnaLecturaPendiente()
    {
        var (c, s) = Par();
        await using var a = new SocketSyncStream(c);
        await using var b = new SocketSyncStream(s);
        var pendiente = a.ReadAsync(new byte[16]).AsTask();   // nadie escribe hacia a todavía
        var escritura = a.WriteAsync("x"u8.ToArray()).AsTask();
        Assert.Same(escritura, await Task.WhenAny(escritura, Task.Delay(5000)));
        Assert.False(pendiente.IsCompleted);
        await b.WriteAsync("y"u8.ToArray());
        Assert.Equal(1, await pendiente.WaitAsync(TimeSpan.FromSeconds(5)));
    }

    [Fact]
    public async Task CancelarSueltaLaLectura()
    {
        var (c, s) = Par();
        using var srv = s;
        var a = new SocketSyncStream(c);
        using var cts = new CancellationTokenSource();
        var pendiente = a.ReadAsync(new byte[16], cts.Token).AsTask();
        cts.CancelAfter(100);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => pendiente.WaitAsync(TimeSpan.FromSeconds(5)));
        await a.DisposeAsync();
    }

    [Fact]
    public void RechazaSocketSinConectar()
    {
        using var s = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
        Assert.Throws<ArgumentException>(() => new SocketSyncStream(s));
    }
}
