using System.Net;
using System.Net.Sockets;

namespace Genesis.HardwareClient.Transport;

/// <summary>
/// Transporte de <b>laboratorio</b>: TCP de bucle local hacia
/// <c>genesis-hwmgr --listen 127.0.0.1:puerto</c>.
/// </summary>
/// <remarks>
/// TCP no autentica a nadie: el servidor de laboratorio atribuye todas las
/// conexiones al dominio de <c>--principal</c> y al arranque de <c>--boot-id</c>.
/// Por eso este transporte se niega a salir de 127.0.0.1/::1, igual que el
/// servidor.
/// </remarks>
public sealed class TcpLabTransport : IHwTransport
{
    public TcpLabTransport(IPEndPoint endPoint)
    {
        ArgumentNullException.ThrowIfNull(endPoint);
        if (!IPAddress.IsLoopback(endPoint.Address))
        {
            throw new ArgumentException("el transporte de laboratorio solo habla con el bucle local", nameof(endPoint));
        }

        EndPoint = endPoint;
    }

    public TcpLabTransport(int port) : this(new IPEndPoint(IPAddress.Loopback, port)) { }

    public IPEndPoint EndPoint { get; }

    public string Description => $"tcp-lab://{EndPoint}";

    public async ValueTask<Stream> ConnectAsync(CancellationToken ct)
    {
        var socket = new Socket(EndPoint.AddressFamily, SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
        try
        {
            await socket.ConnectAsync(EndPoint, ct).ConfigureAwait(false);
            return new NetworkStream(socket, ownsSocket: true);
        }
        catch
        {
            socket.Dispose();
            throw;
        }
    }
}
