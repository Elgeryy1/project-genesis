using System.Net.Sockets;
using Genesis.HardwareClient.Protocol;
using Genesis.HardwareClient.Transport;

namespace Genesis.HardwareClient;

/// <summary>
/// Cliente de <c>genesis.hw/v1</c>.
/// <list type="bullet">
/// <item>Una conexión persistente, una petición en vuelo cada vez (el servidor
/// responde en orden por conexión).</item>
/// <item>Cada petición lógica lleva un id único que se repite tal cual en
/// todos sus reintentos: el servidor guarda la respuesta de las escrituras y,
/// ante una repetición, la devuelve sin repetir el efecto.</item>
/// <item>Se reintenta ante <c>busy</c>, <c>backend_failure</c>, <c>rate_limited</c>
/// (configurable) y ante tiempo agotado o conexión caída, respetando
/// <c>retry_after_ms</c>.</item>
/// </list>
/// </summary>
/// <remarks>
/// Tras un tiempo agotado el flujo puede contener una respuesta tardía, así que
/// se cierra la conexión y se abre otra. El servidor de laboratorio da a todas
/// sus conexiones el mismo <c>boot_id</c> (<c>--boot-id</c>), así que un
/// reintento tras reconexión con el mismo id se reconoce y no repite el efecto.
/// Ver README, «Discrepancias», punto 1.
/// </remarks>
public sealed class GenesisHwClient : IAsyncDisposable, IDisposable
{
    private readonly IHwTransport _transport;
    private readonly HwClientOptions _options;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private Stream? _stream;
    private bool _disposed;

    public GenesisHwClient(IHwTransport transport, HwClientOptions? options = null)
    {
        ArgumentNullException.ThrowIfNull(transport);
        _transport = transport;
        _options = options ?? new HwClientOptions();
        if (_options.MaxAttempts < 1)
        {
            throw new ArgumentException("MaxAttempts debe ser al menos 1", nameof(options));
        }
    }

    /// <summary>Se dispara antes de cada reintento.</summary>
    public event EventHandler<HwRetryEventArgs>? Retrying;

    public IHwTransport Transport => _transport;

    public HwClientOptions Options => _options;

    /// <summary>Envía una petición con un id nuevo. No lanza ante errores de la API: los devuelve.</summary>
    public Task<HwResponse<T>> SendAsync<T>(HwRequest<T> request, CancellationToken ct = default) =>
        SendAsync(request, _options.IdGenerator(), ct);

    /// <summary>
    /// Envía una petición con un id dado. Útil para reanudar una operación
    /// lógica (p. ej. tras reiniciar el fork) con el mismo id.
    /// </summary>
    public async Task<HwResponse<T>> SendAsync<T>(HwRequest<T> request, string id, CancellationToken ct = default)
    {
        var raw = await SendRawAsync(request, id, ct).ConfigureAwait(false);
        var typed = raw.Response.IsSuccess ? raw.Response.ResultAs<T>() : default;
        return new HwResponse<T>(raw.Response, typed) { Attempts = raw.Attempts };
    }

    /// <summary>Envía y devuelve el resultado; lanza <see cref="HwApiException"/> si hay error.</summary>
    public async Task<T> InvokeAsync<T>(HwRequest<T> request, CancellationToken ct = default)
    {
        var r = await SendAsync(request, ct).ConfigureAwait(false);
        if (r.Error is { } e)
        {
            throw new HwApiException(request.Operation, r.Id, e);
        }

        return r.Result ?? throw new HwProtocolException($"{request.Operation.WireName()} sin resultado");
    }

    // ------------------------------------------------------------ atajos tipados

    public Task<CapabilitiesInfo> GetCapabilitiesAsync(CancellationToken ct = default) => InvokeAsync(new GetCapabilities(), ct);

    public Task<PowerProfileInfo> GetPowerProfileAsync(CancellationToken ct = default) => InvokeAsync(new GetPowerProfile(), ct);

    public Task<ProfileResult> SetPowerProfileAsync(ProfileId profile, CancellationToken ct = default) =>
        InvokeAsync(new SetPowerProfile(profile), ct);

    public Task<GpuStateInfo> GetGpuStateAsync(CancellationToken ct = default) => InvokeAsync(new GetGpuState(), ct);

    public Task<HwResponse<GpuTransitionInfo>> RequestGpuTransitionAsync(GpuMode target, CancellationToken ct = default) =>
        SendAsync(new RequestGpuTransition(target), ct);

    public Task<GpuTransitionInfo> GetTransitionAsync(string transitionId, CancellationToken ct = default) =>
        InvokeAsync(new GetTransition(transitionId), ct);

    public Task<BatteryInfo> GetBatteryStatusAsync(CancellationToken ct = default) => InvokeAsync(new GetBatteryStatus(), ct);

    public Task<ChargeLimitResult> SetChargeLimitAsync(byte percent, CancellationToken ct = default) =>
        InvokeAsync(new SetChargeLimit(percent), ct);

    public Task<FanTelemetryInfo> GetFanTelemetryAsync(CancellationToken ct = default) => InvokeAsync(new GetFanTelemetry(), ct);

    public Task<FanCurvesInfo> GetFanCurvesAsync(ProfileId profile, CancellationToken ct = default) =>
        InvokeAsync(new GetFanCurves(profile), ct);

    public Task<FanCurveResult> SetFanCurveAsync(ProfileId profile, FanId fan, IEnumerable<CurvePoint> points, CancellationToken ct = default) =>
        InvokeAsync(new SetFanCurve(profile, fan, points), ct);

    public Task<ResetFanCurvesResult> ResetFanCurvesAsync(ProfileId profile, CancellationToken ct = default) =>
        InvokeAsync(new ResetFanCurves(profile), ct);

    public Task<TemperatureInfo> GetTemperaturesAsync(CancellationToken ct = default) => InvokeAsync(new GetTemperatures(), ct);

    public Task<PowerConsumptionInfo> GetPowerConsumptionAsync(CancellationToken ct = default) =>
        InvokeAsync(new GetPowerConsumption(), ct);

    public Task<PowerLimitsInfo> GetPowerLimitsAsync(ProfileId profile, CancellationToken ct = default) =>
        InvokeAsync(new GetPowerLimits(profile), ct);

    public Task<PowerLimitsResult> SetPowerLimitsAsync(SetPowerLimits request, CancellationToken ct = default) =>
        InvokeAsync(request, ct);

    public Task<DisplayModeInfo> GetDisplayModeAsync(CancellationToken ct = default) => InvokeAsync(new GetDisplayMode(), ct);

    public Task<DisplayModeInfo> SetDisplayModeAsync(ushort refreshHz, bool? overdrive = null, CancellationToken ct = default) =>
        InvokeAsync(new SetDisplayMode(refreshHz, overdrive), ct);

    public Task<KeyboardBacklightResult> SetKeyboardBacklightAsync(byte level, CancellationToken ct = default) =>
        InvokeAsync(new SetKeyboardBacklight(level), ct);

    public Task<AutoPolicyInfo> GetAutoPolicyAsync(CancellationToken ct = default) => InvokeAsync(new GetAutoPolicy(), ct);

    public Task<AutoPolicyInfo> SetAutoPolicyAsync(AutoPolicy policy, CancellationToken ct = default) =>
        InvokeAsync(new SetAutoPolicy(policy), ct);

    /// <summary>
    /// Consulta <c>GetTransition</c> hasta que la transición deje de estar
    /// <c>pending</c> o se agote <paramref name="timeout"/>.
    /// </summary>
    public async Task<GpuTransitionInfo> WaitForTransitionAsync(
        string transitionId, TimeSpan timeout, TimeSpan? pollInterval = null, CancellationToken ct = default)
    {
        var poll = pollInterval ?? TimeSpan.FromMilliseconds(250);
        var deadline = DateTime.UtcNow + timeout;
        while (true)
        {
            var t = await GetTransitionAsync(transitionId, ct).ConfigureAwait(false);
            if (t.State != TransitionState.Pending || DateTime.UtcNow >= deadline)
            {
                return t;
            }

            await Task.Delay(poll, ct).ConfigureAwait(false);
        }
    }

    // ------------------------------------------------------------ núcleo

    internal readonly record struct RawResult(HwResponse Response, int Attempts);

    internal async Task<RawResult> SendRawAsync(HwRequest request, string id, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(request);
        ObjectDisposedException.ThrowIf(_disposed, this);
        var payload = Envelope.SerializeRequest(id, request);

        for (var attempt = 1; ; attempt++)
        {
            HwResponse response;
            try
            {
                response = await RoundTripAsync(payload, id, ct).ConfigureAwait(false);
            }
            catch (Exception e) when (IsTransportFailure(e) && !ct.IsCancellationRequested)
            {
                if (!_options.RetryOnTransportFailure || attempt >= _options.MaxAttempts)
                {
                    throw new HwTransportException(
                        $"{request.Operation.WireName()} (id {id}): sin respuesta tras {attempt} intento(s): {e.Message}",
                        attempt, e);
                }

                var wait = Backoff(attempt);
                Retrying?.Invoke(this, new HwRetryEventArgs(request.Operation, id, attempt, wait, e.Message));
                await _options.Delay(wait, ct).ConfigureAwait(false);
                continue;
            }

            if (response.Error is { } err && _options.RetryOn.Contains(err.Code) && attempt < _options.MaxAttempts)
            {
                var wait = err.RetryAfterMs is { } ms ? TimeSpan.FromMilliseconds(ms) : Backoff(attempt);
                if (wait <= _options.MaxRetryDelay)
                {
                    Retrying?.Invoke(this, new HwRetryEventArgs(request.Operation, id, attempt, wait, Wire.Name(err.Code)));
                    await _options.Delay(wait, ct).ConfigureAwait(false);
                    continue;
                }
            }

            return new RawResult(response, attempt);
        }
    }

    private TimeSpan Backoff(int attempt)
    {
        var ms = _options.BaseRetryDelay.TotalMilliseconds * Math.Pow(2, attempt - 1);
        ms *= 1.0 + (Random.Shared.NextDouble() * 0.2); // dispersión para no sincronizar clientes
        return TimeSpan.FromMilliseconds(Math.Min(ms, _options.MaxRetryDelay.TotalMilliseconds));
    }

    private static bool IsTransportFailure(Exception e) =>
        e is TimeoutException or IOException or SocketException or ObjectDisposedException;

    private async Task<HwResponse> RoundTripAsync(byte[] payload, string id, CancellationToken ct)
    {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(_options.RequestTimeout);
            try
            {
                _stream ??= await _transport.ConnectAsync(cts.Token).ConfigureAwait(false);
                await FrameCodec.WriteAsync(_stream, payload, cts.Token).ConfigureAwait(false);
                var frame = await FrameCodec.ReadAsync(_stream, cts.Token).ConfigureAwait(false)
                    ?? throw new IOException("el servidor cerró la conexión sin responder");
                var response = Envelope.ParseResponse(frame);
                if (response.Id is not null && response.Id != id)
                {
                    throw new HwProtocolException($"respuesta con id {response.Id} para la petición {id}");
                }

                return response;
            }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested)
            {
                await ResetAsync().ConfigureAwait(false);
                throw new TimeoutException($"sin respuesta en {_options.RequestTimeout.TotalMilliseconds:0} ms");
            }
            catch
            {
                // Cualquier fallo deja el flujo en un estado desconocido: se descarta.
                await ResetAsync().ConfigureAwait(false);
                throw;
            }
        }
        finally
        {
            _gate.Release();
        }
    }

    private async ValueTask ResetAsync()
    {
        var s = _stream;
        _stream = null;
        if (s is not null)
        {
            await s.DisposeAsync().ConfigureAwait(false);
        }
    }

    public async ValueTask DisposeAsync()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        await ResetAsync().ConfigureAwait(false);
        _gate.Dispose();
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        _stream?.Dispose();
        _stream = null;
        _gate.Dispose();
    }
}
