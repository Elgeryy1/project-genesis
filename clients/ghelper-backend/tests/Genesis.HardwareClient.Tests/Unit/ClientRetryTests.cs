using Genesis.HardwareClient.Protocol;
using Genesis.HardwareClient.Tests.Support;

namespace Genesis.HardwareClient.Tests.Unit;

/// <summary>Reintentos del cliente contra un servidor guionizado en memoria.</summary>
public sealed class ClientRetryTests
{
    private readonly List<TimeSpan> _delays = [];

    private GenesisHwClient Client(ScriptedTransport t, Action<HwClientOptions>? _ = null, TimeSpan? timeout = null, int attempts = 4) =>
        new(t, new HwClientOptions
        {
            RequestTimeout = timeout ?? TimeSpan.FromSeconds(2),
            MaxAttempts = attempts,
            Delay = (d, _) =>
            {
                lock (_delays)
                {
                    _delays.Add(d);
                }

                return Task.CompletedTask;
            },
        });

    private const string ChargeOk = """{"percent":80}""";

    [Fact]
    public async Task Busy_se_reintenta_con_el_mismo_id()
    {
        var t = new ScriptedTransport((r, i) => i < 2 ? ScriptedReply.Err(r.Id, "busy") : ScriptedReply.Ok(r.Id, ChargeOk));
        await using var c = Client(t);
        var retries = new List<HwRetryEventArgs>();
        c.Retrying += (_, e) => retries.Add(e);

        var r = await c.SendAsync(new SetChargeLimit(80));

        Assert.True(r.IsSuccess);
        Assert.Equal(3, r.Attempts);
        Assert.Equal((byte)80, r.Result!.Percent);
        Assert.Equal(3, t.Requests.Count);
        Assert.Single(t.Requests.Select(q => q.Id).Distinct());
        Assert.Equal(r.Id, t.Requests[0].Id);
        Assert.Equal(1, t.Connections); // errores de la API: misma conexión
        Assert.Equal([1, 2], retries.Select(e => e.Attempt));
        Assert.True(_delays[1] > _delays[0], "espera exponencial");
    }

    [Fact]
    public async Task Backend_failure_se_reintenta()
    {
        var t = new ScriptedTransport((r, i) => i == 0 ? ScriptedReply.Err(r.Id, "backend_failure") : ScriptedReply.Ok(r.Id, ChargeOk));
        await using var c = Client(t);
        var r = await c.SendAsync(new SetChargeLimit(80));
        Assert.True(r.IsSuccess);
        Assert.Equal(2, r.Attempts);
    }

    [Fact]
    public async Task Se_respeta_retry_after_ms()
    {
        var t = new ScriptedTransport((r, i) => i == 0 ? ScriptedReply.Err(r.Id, "rate_limited", 750) : ScriptedReply.Ok(r.Id, ChargeOk));
        await using var c = Client(t);
        var r = await c.SendAsync(new SetChargeLimit(80));
        Assert.True(r.IsSuccess);
        Assert.Equal([TimeSpan.FromMilliseconds(750)], _delays);
    }

    [Fact]
    public async Task No_se_reintenta_antes_de_lo_que_pide_el_servidor()
    {
        // La GPU admite una transición cada 15 s: si pide esperar más que MaxRetryDelay, se devuelve el error.
        var t = new ScriptedTransport((r, _) => ScriptedReply.Err(r.Id, "rate_limited", 14_000));
        await using var c = Client(t);
        var r = await c.SendAsync(new RequestGpuTransition(GpuMode.Eco));
        Assert.Equal(HwErrorCode.RateLimited, r.Error!.Code);
        Assert.Equal(14_000UL, r.Error.RetryAfterMs);
        Assert.Single(t.Requests);
        Assert.Empty(_delays);
    }

    [Theory]
    [InlineData("out_of_range")]
    [InlineData("precondition_failed")]
    [InlineData("idempotency_conflict")]
    [InlineData("unauthorized")]
    [InlineData("invalid_params")]
    public async Task Los_errores_definitivos_no_se_reintentan(string code)
    {
        var t = new ScriptedTransport((r, _) => ScriptedReply.Err(r.Id, code));
        await using var c = Client(t);
        var r = await c.SendAsync(new SetChargeLimit(70));
        Assert.False(r.IsSuccess);
        Assert.Equal(1, r.Attempts);
        Assert.Single(t.Requests);
    }

    [Fact]
    public async Task Tiempo_agotado_reconecta_y_repite_el_mismo_id()
    {
        var t = new ScriptedTransport((r, i) => i == 0 ? ScriptedReply.Silence : ScriptedReply.Ok(r.Id, ChargeOk));
        await using var c = Client(t, timeout: TimeSpan.FromMilliseconds(200));
        var r = await c.SendAsync(new SetChargeLimit(80));
        Assert.True(r.IsSuccess);
        Assert.Equal(2, t.Requests.Count);
        Assert.Equal(t.Requests[0].Id, t.Requests[1].Id);
        Assert.Equal(2, t.Connections); // el flujo con la respuesta pendiente se descarta
        Assert.Equal([1, 2], t.Requests.Select(q => q.Connection));
    }

    [Fact]
    public async Task Conexion_cerrada_se_reintenta()
    {
        var t = new ScriptedTransport((r, i) => i == 0 ? ScriptedReply.Close : ScriptedReply.Ok(r.Id, ChargeOk));
        await using var c = Client(t);
        var r = await c.SendAsync(new SetChargeLimit(80));
        Assert.True(r.IsSuccess);
        Assert.Equal(2, t.Connections);
    }

    [Fact]
    public async Task Sin_respuesta_en_ningun_intento_lanza_HwTransportException()
    {
        var t = new ScriptedTransport((_, _) => ScriptedReply.Silence);
        await using var c = Client(t, timeout: TimeSpan.FromMilliseconds(100), attempts: 3);
        var e = await Assert.ThrowsAsync<HwTransportException>(() => c.SendAsync(new GetTemperatures()));
        Assert.Equal(3, e.Attempts);
        Assert.Equal(3, t.Requests.Count);
        Assert.Single(t.Requests.Select(q => q.Id).Distinct());
    }

    [Fact]
    public async Task Busy_persistente_agota_los_intentos_y_devuelve_el_error()
    {
        var t = new ScriptedTransport((r, _) => ScriptedReply.Err(r.Id, "busy"));
        await using var c = Client(t, attempts: 3);
        var r = await c.SendAsync(new RequestGpuTransition(GpuMode.Eco));
        Assert.Equal(HwErrorCode.Busy, r.Error!.Code);
        Assert.Equal(3, r.Attempts);
    }

    [Fact]
    public async Task Una_respuesta_con_otro_id_es_un_error_de_protocolo()
    {
        var t = new ScriptedTransport((_, _) => ScriptedReply.Ok("otro", ChargeOk));
        await using var c = Client(t);
        await Assert.ThrowsAsync<HwProtocolException>(() => c.SendAsync(new SetChargeLimit(80)));
        Assert.Single(t.Requests);
    }

    [Fact]
    public async Task InvokeAsync_lanza_HwApiException_tipada()
    {
        var t = new ScriptedTransport((r, _) => ScriptedReply.Err(r.Id, "out_of_range"));
        await using var c = Client(t);
        var e = await Assert.ThrowsAsync<HwApiException>(() => c.SetChargeLimitAsync(70));
        Assert.Equal(HwErrorCode.OutOfRange, e.Code);
        Assert.Equal(HwOperation.SetChargeLimit, e.Operation);
    }

    [Fact]
    public async Task Cada_peticion_logica_tiene_un_id_nuevo()
    {
        var t = new ScriptedTransport((r, _) => ScriptedReply.Ok(r.Id, ChargeOk));
        await using var c = Client(t);
        await c.SendAsync(new SetChargeLimit(80));
        await c.SendAsync(new SetChargeLimit(80));
        Assert.Equal(2, t.Requests.Select(q => q.Id).Distinct().Count());
        Assert.Equal(1, t.Connections); // conexión persistente
    }
}
