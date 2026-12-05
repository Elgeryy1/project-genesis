using Genesis.HardwareClient.Protocol;
using Genesis.HardwareClient.Transport;

namespace Genesis.HardwareClient.Acpi;

/// <summary>Ajustes de <see cref="ResilientAcpiGateway"/>.</summary>
public sealed record ResilientAcpiOptions
{
    /// <summary>
    /// Cliente para las llamadas de G-Helper. Pocos intentos y tiempo corto: la
    /// interfaz de G-Helper llama de forma síncrona desde el hilo de WinForms y
    /// no debe quedarse congelada (fallo de la primera ronda en el G14,
    /// 2026-12-04: 4 intentos × 5 s por clic).
    /// </summary>
    public HwClientOptions Client { get; init; } = new()
    {
        RequestTimeout = TimeSpan.FromSeconds(2),
        MaxAttempts = 2,
        MaxRetryDelay = TimeSpan.FromSeconds(1),
    };

    /// <summary>Cliente de la sonda de reconexión: un solo intento.</summary>
    public HwClientOptions Probe { get; init; } = new()
    {
        RequestTimeout = TimeSpan.FromSeconds(2),
        MaxAttempts = 1,
        RetryOnTransportFailure = false,
    };

    /// <summary>Cada cuánto se reintenta conectar mientras no hay anfitrión.</summary>
    public TimeSpan ProbeInterval { get; init; } = TimeSpan.FromSeconds(5);

    /// <summary>
    /// Cada cuánto se comprueba, estando conectado, que el anfitrión sigue ahí.
    /// Sin esto, la caída solo se notaba en la siguiente llamada de G-Helper y el
    /// estado mostrado podía quedarse viejo (segunda ronda, 2026-12-05).
    /// </summary>
    public TimeSpan ConnectedProbeInterval { get; init; } = TimeSpan.FromSeconds(10);

    /// <summary>Opciones del traductor (perfiles, tamaño de salida…).</summary>
    public AsusAcpiTranslatorOptions? Translator { get; init; }
}

/// <summary>
/// La costura ACPI de G-Helper que nunca bloquea: mientras el anfitrión no
/// responde, cada llamada devuelve al momento ceros («no soportado»; en
/// escrituras, «no aplicado») sin tocar la red, y una sonda en segundo plano
/// reconecta cada <see cref="ResilientAcpiOptions.ProbeInterval"/> (y, conectado,
/// comprueba cada <see cref="ResilientAcpiOptions.ConnectedProbeInterval"/> que
/// sigue ahí). Cuando hay
/// conexión, la llamada pasa por <see cref="AsusAcpiTranslator"/> con el cliente
/// de tiempo corto; si el transporte falla, se marca desconectado y vuelve la sonda.
/// </summary>
public sealed class ResilientAcpiGateway : IDisposable
{
    private readonly ResilientAcpiOptions _options;
    private readonly GenesisHwClient _client;
    private readonly GenesisHwClient _probeClient;
    private readonly AsusAcpiTranslator _translator;
    private readonly CancellationTokenSource _stop = new();
    private readonly SemaphoreSlim _wake = new(0);
    private readonly Task _loop;
    private volatile bool _connected;
    private long _fastFails;

    public ResilientAcpiGateway(IHwTransport transport, ResilientAcpiOptions? options = null)
    {
        _options = options ?? new ResilientAcpiOptions();
        _client = new GenesisHwClient(transport, _options.Client);
        _probeClient = new GenesisHwClient(transport, _options.Probe);
        _translator = new AsusAcpiTranslator(_client, _options.Translator);
        _translator.Rejected += (s, r) => Rejected?.Invoke(this, r);
        _loop = Task.Run(ProbeLoopAsync);
    }

    /// <summary>¿Respondió el anfitrión a la última llamada o sonda?</summary>
    public bool Connected => _connected;

    /// <summary>Descripción del transporte (para el registro).</summary>
    public string Description => _client.Transport.Description;

    /// <summary>Modelo que anunció el anfitrión en la última sonda correcta.</summary>
    public string? HostModel { get; private set; }

    /// <summary>Llamadas respondidas al momento por falta de anfitrión.</summary>
    public long FastFailCount => Interlocked.Read(ref _fastFails);

    /// <summary>Cambio de conexión (true = conectado).</summary>
    public event EventHandler<bool>? ConnectionChanged;

    /// <summary>Llamada rechazada por la lista cerrada (sin salir de la VM).</summary>
    public event EventHandler<AcpiRejected>? Rejected;

    /// <summary>Espera hasta <paramref name="timeout"/> a que haya conexión.</summary>
    public bool WaitConnected(TimeSpan timeout)
    {
        var until = DateTime.UtcNow + timeout;
        while (!_connected && DateTime.UtcNow < until)
        {
            _wake.Release();
            Thread.Sleep(100);
        }
        return _connected;
    }

    /// <summary>Equivalente a <c>AsusACPI.CallMethod</c>: nunca tarda más que el cliente corto.</summary>
    public byte[] Call(uint methodId, byte[] args, int outSize = 16)
    {
        var size = Math.Max(4, outSize);
        if (!_connected)
        {
            Interlocked.Increment(ref _fastFails);
            _wake.Release();
            return new byte[size];
        }
        var r = Task.Run(() => _translator.CallAsync(methodId, args, outSize)).GetAwaiter().GetResult();
        if (r.Disposition == AcpiDisposition.TransportFailed)
        {
            SetConnected(false);
            _wake.Release();
        }
        return r.Output;
    }

    /// <summary>Una sonda (GetCapabilities); true si el anfitrión respondió.</summary>
    public async Task<bool> ProbeAsync(CancellationToken ct = default)
    {
        try
        {
            var caps = await _probeClient.GetCapabilitiesAsync(ct).ConfigureAwait(false);
            HostModel = caps.Model;
            SetConnected(true);
            return true;
        }
        catch (Exception e) when (e is HwTransportException or HwApiException or HwProtocolException
                                       or TimeoutException or IOException)
        {
            SetConnected(false);
            return false;
        }
    }

    private async Task ProbeLoopAsync()
    {
        var ct = _stop.Token;
        while (!ct.IsCancellationRequested)
        {
            await ProbeAsync(ct).ConfigureAwait(false);
            try
            {
                await _wake.WaitAsync(_connected ? _options.ConnectedProbeInterval : _options.ProbeInterval, ct)
                    .ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                return;
            }
        }
    }

    private void SetConnected(bool value)
    {
        if (_connected == value) return;
        _connected = value;
        ConnectionChanged?.Invoke(this, value);
    }

    public void Dispose()
    {
        _stop.Cancel();
        try { _loop.Wait(TimeSpan.FromSeconds(3)); } catch (AggregateException) { }
        _client.Dispose();
        _probeClient.Dispose();
        _stop.Dispose();
        _wake.Dispose();
    }
}
