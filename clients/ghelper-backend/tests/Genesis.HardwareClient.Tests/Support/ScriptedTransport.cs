using System.Text;
using System.Text.Json.Nodes;
using System.Threading.Channels;
using Genesis.HardwareClient.Protocol;
using Genesis.HardwareClient.Transport;

namespace Genesis.HardwareClient.Tests.Support;

/// <summary>Respuesta del servidor simulado a una petición.</summary>
public abstract record ScriptedReply
{
    public static ScriptedReply Json(string json) => new JsonReply(json);

    public static ScriptedReply Ok(string id, string resultJson) =>
        Json($$"""{"v":"genesis.hw/v1","id":"{{id}}","status":"ok","result":{{resultJson}}}""");

    public static ScriptedReply Err(string id, string code, ulong? retryAfterMs = null) =>
        Json("{\"v\":\"genesis.hw/v1\",\"id\":\"" + id + "\",\"status\":\"error\",\"error\":{\"code\":\"" + code
             + "\",\"message\":\"x\"" + (retryAfterMs is { } ms ? ",\"retry_after_ms\":" + ms : string.Empty) + "}}");

    /// <summary>No contesta nunca: provoca un tiempo agotado en el cliente.</summary>
    public static ScriptedReply Silence { get; } = new SilenceReply();

    /// <summary>Cierra la conexión sin contestar.</summary>
    public static ScriptedReply Close { get; } = new CloseReply();
}

public sealed record JsonReply(string Body) : ScriptedReply;

public sealed record SilenceReply : ScriptedReply;

public sealed record CloseReply : ScriptedReply;

/// <summary>Petición recibida por el servidor simulado.</summary>
public sealed record ScriptedRequest(int Connection, JsonObject Body)
{
    public string Id => Body["id"]!.GetValue<string>();

    public string Op => Body["op"]!.GetValue<string>();
}

/// <summary>
/// Transporte en memoria con un servidor guionizado: sirve para probar el
/// cliente (reintentos, tiempos agotados, reconexión) sin red.
/// </summary>
public sealed class ScriptedTransport : IHwTransport
{
    private readonly Func<ScriptedRequest, int, ScriptedReply> _responder;
    private readonly List<ScriptedRequest> _requests = [];
    private int _connections;

    /// <param name="responder">Recibe la petición y su índice global (desde 0).</param>
    public ScriptedTransport(Func<ScriptedRequest, int, ScriptedReply> responder) => _responder = responder;

    public string Description => "scripted://memoria";

    public int Connections => Volatile.Read(ref _connections);

    public IReadOnlyList<ScriptedRequest> Requests
    {
        get
        {
            lock (_requests)
            {
                return [.. _requests];
            }
        }
    }

    public ValueTask<Stream> ConnectAsync(CancellationToken ct)
    {
        var n = Interlocked.Increment(ref _connections);
        return ValueTask.FromResult<Stream>(new ScriptedStream(this, n));
    }

    private ScriptedReply Handle(int connection, byte[] payload)
    {
        var body = JsonNode.Parse(payload)!.AsObject();
        var req = new ScriptedRequest(connection, body);
        int index;
        lock (_requests)
        {
            index = _requests.Count;
            _requests.Add(req);
        }

        return _responder(req, index);
    }

    private sealed class ScriptedStream(ScriptedTransport owner, int connection) : Stream
    {
        private readonly Channel<byte[]> _out = Channel.CreateUnbounded<byte[]>();
        private readonly List<byte> _in = [];
        private byte[] _current = [];
        private int _offset;

        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => true;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }

        public override void Flush() { }

        public override int Read(byte[] buffer, int offset, int count) =>
            ReadAsync(buffer.AsMemory(offset, count)).AsTask().GetAwaiter().GetResult();

        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
        {
            if (_offset >= _current.Length)
            {
                if (!await _out.Reader.WaitToReadAsync(cancellationToken).ConfigureAwait(false))
                {
                    return 0;
                }

                _current = await _out.Reader.ReadAsync(cancellationToken).ConfigureAwait(false);
                _offset = 0;
            }

            var n = Math.Min(buffer.Length, _current.Length - _offset);
            _current.AsMemory(_offset, n).CopyTo(buffer);
            _offset += n;
            return n;
        }

        public override void Write(byte[] buffer, int offset, int count) => WriteCore(buffer.AsSpan(offset, count));

        public override ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, CancellationToken cancellationToken = default)
        {
            WriteCore(buffer.Span);
            return ValueTask.CompletedTask;
        }

        private void WriteCore(ReadOnlySpan<byte> data)
        {
            _in.AddRange(data.ToArray());
            while (FrameCodec.TryDecode(_in.ToArray(), out var payload, out var consumed))
            {
                _in.RemoveRange(0, consumed);
                switch (owner.Handle(connection, payload))
                {
                    case JsonReply j:
                        _out.Writer.TryWrite(FrameCodec.Encode(Encoding.UTF8.GetBytes(j.Body)));
                        break;
                    case CloseReply:
                        _out.Writer.TryComplete();
                        break;
                    case SilenceReply:
                        break;
                }
            }
        }

        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();

        public override void SetLength(long value) => throw new NotSupportedException();

        protected override void Dispose(bool disposing)
        {
            _out.Writer.TryComplete();
            base.Dispose(disposing);
        }
    }
}
