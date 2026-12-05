using System.Net.Sockets;

namespace Genesis.HardwareClient.Transport;

/// <summary>
/// <see cref="Stream"/> sobre un <see cref="Socket"/> conectado que usa solo
/// llamadas síncronas (<c>send</c>/<c>recv</c>), para proveedores Winsock sin
/// E/S solapada como <c>viosocklib</c> (virtio-vsock en Windows).
/// <para>
/// Las versiones asíncronas ejecutan la llamada síncrona en el grupo de hilos.
/// Lectura y escritura son independientes: se puede tener una lectura pendiente
/// y escribir a la vez (la implementación base de <see cref="Stream"/> las
/// serializa y eso bloquearía a quien lee siempre y escribe de vez en cuando).
/// Cancelar cierra el socket, que es la única forma de soltar un <c>recv</c>
/// bloqueado; después el flujo ya no sirve.
/// </para>
/// </summary>
public sealed class SocketSyncStream : Stream
{
    private readonly Socket _s;
    private int _cerrado;

    public SocketSyncStream(Socket socket)
    {
        ArgumentNullException.ThrowIfNull(socket);
        if (!socket.Connected) throw new ArgumentException("el socket no está conectado", nameof(socket));
        _s = socket;
    }

    public override bool CanRead => true;
    public override bool CanWrite => true;
    public override bool CanSeek => false;
    public override long Length => throw new NotSupportedException();
    public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
    public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
    public override void SetLength(long value) => throw new NotSupportedException();
    public override void Flush() { }
    public override Task FlushAsync(CancellationToken cancellationToken) => Task.CompletedTask;

    public override int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));

    public override int Read(Span<byte> buffer)
    {
        try
        {
            return _s.Receive(buffer, SocketFlags.None);
        }
        catch (SocketException e)
        {
            throw new IOException($"no se pudo leer del socket: {e.Message}", e);
        }
    }

    public override void Write(byte[] buffer, int offset, int count) => Write(buffer.AsSpan(offset, count));

    public override void Write(ReadOnlySpan<byte> buffer)
    {
        try
        {
            while (!buffer.IsEmpty)
            {
                var n = _s.Send(buffer, SocketFlags.None);
                buffer = buffer[n..];
            }
        }
        catch (SocketException e)
        {
            throw new IOException($"no se pudo escribir en el socket: {e.Message}", e);
        }
    }

    public override Task<int> ReadAsync(byte[] buffer, int offset, int count, CancellationToken cancellationToken) =>
        ReadAsync(buffer.AsMemory(offset, count), cancellationToken).AsTask();

    public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        using var _ = cancellationToken.Register(Cerrar);
        try
        {
            return await Task.Run(() => Read(buffer.Span), CancellationToken.None).ConfigureAwait(false);
        }
        catch (Exception e) when (cancellationToken.IsCancellationRequested && e is IOException or ObjectDisposedException)
        {
            throw new OperationCanceledException(cancellationToken);
        }
    }

    public override Task WriteAsync(byte[] buffer, int offset, int count, CancellationToken cancellationToken) =>
        WriteAsync(buffer.AsMemory(offset, count), cancellationToken).AsTask();

    public override async ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        using var _ = cancellationToken.Register(Cerrar);
        try
        {
            await Task.Run(() => Write(buffer.Span), CancellationToken.None).ConfigureAwait(false);
        }
        catch (Exception e) when (cancellationToken.IsCancellationRequested && e is IOException or ObjectDisposedException)
        {
            throw new OperationCanceledException(cancellationToken);
        }
    }

    private void Cerrar()
    {
        if (Interlocked.Exchange(ref _cerrado, 1) != 0) return;
        try
        {
            _s.Shutdown(SocketShutdown.Both);
        }
        catch (SocketException)
        {
        }
        catch (ObjectDisposedException)
        {
        }
        _s.Dispose();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) Cerrar();
        base.Dispose(disposing);
    }
}
