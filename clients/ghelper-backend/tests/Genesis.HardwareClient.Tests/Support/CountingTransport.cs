using Genesis.HardwareClient.Transport;

namespace Genesis.HardwareClient.Tests.Support;

/// <summary>
/// Decorador que cuenta conexiones y bytes escritos hacia el servidor. Sirve
/// para demostrar que una llamada rechazada no envía ni un byte.
/// </summary>
public sealed class CountingTransport(IHwTransport inner) : IHwTransport
{
    private int _connections;
    private long _bytesWritten;
    private long _writes;

    public string Description => $"contador({inner.Description})";

    public int Connections => Volatile.Read(ref _connections);

    public long BytesWritten => Interlocked.Read(ref _bytesWritten);

    public long Writes => Interlocked.Read(ref _writes);

    public async ValueTask<Stream> ConnectAsync(CancellationToken ct)
    {
        Interlocked.Increment(ref _connections);
        return new CountingStream(await inner.ConnectAsync(ct).ConfigureAwait(false), this);
    }

    private sealed class CountingStream(Stream inner, CountingTransport owner) : Stream
    {
        public override bool CanRead => inner.CanRead;
        public override bool CanSeek => false;
        public override bool CanWrite => inner.CanWrite;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }

        public override void Flush() => inner.Flush();

        public override Task FlushAsync(CancellationToken cancellationToken) => inner.FlushAsync(cancellationToken);

        public override int Read(byte[] buffer, int offset, int count) => inner.Read(buffer, offset, count);

        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default) =>
            inner.ReadAsync(buffer, cancellationToken);

        public override void Write(byte[] buffer, int offset, int count)
        {
            Count(count);
            inner.Write(buffer, offset, count);
        }

        public override ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, CancellationToken cancellationToken = default)
        {
            Count(buffer.Length);
            return inner.WriteAsync(buffer, cancellationToken);
        }

        private void Count(int n)
        {
            Interlocked.Increment(ref owner._writes);
            Interlocked.Add(ref owner._bytesWritten, n);
        }

        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();

        public override void SetLength(long value) => throw new NotSupportedException();

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                inner.Dispose();
            }

            base.Dispose(disposing);
        }
    }
}
