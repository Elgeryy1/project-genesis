using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace Genesis.NetworkClient;

/// <summary>Estado de la red del anfitrión (lo que comparte con Windows y las demás VM).</summary>
public sealed record NetStatus(
    bool Radio, string State, string? Ssid, int? Signal, string? Ipv4, bool Wired, string Internet)
{
    public bool IsConnected => State == "conectado";
}

/// <summary>Red Wi-Fi vista en el último escaneo.</summary>
public sealed record WifiNetwork(
    string Ssid, int Signal, string Security, int FrequencyMhz, bool InUse, bool Saved)
{
    /// <summary>¿Pide contraseña? (abierta, no).</summary>
    public bool NeedsPassword => Security != "abierta";

    /// <summary>¿Pide usuario y contraseña (WPA2-Enterprise)?</summary>
    public bool IsEnterprise => Security == "empresa";

    /// <summary>Barras de 0 a 4 según la señal.</summary>
    public int Bars => Signal switch { >= 75 => 4, >= 50 => 3, >= 30 => 2, >= 10 => 1, _ => 0 };

    public string Band => FrequencyMhz >= 5925 ? "6 GHz" : FrequencyMhz >= 4900 ? "5 GHz" : FrequencyMhz > 0 ? "2,4 GHz" : "";
}

/// <summary>Red guardada en el anfitrión.</summary>
public sealed record SavedNetwork(string Ssid, string Name, bool Autoconnect, string Security);

/// <summary>El anfitrión respondió con un error de la API (contraseña mala, red no guardada…).</summary>
public sealed class NetApiException(string code, string message) : Exception(message)
{
    public string Code { get; } = code;
}

/// <summary>No hay respuesta del anfitrión (no escucha, tiempo agotado o conexión caída).</summary>
public sealed class NetUnavailableException(string message, Exception? inner = null) : Exception(message, inner);

/// <summary>Plazos del cliente. Ninguna llamada espera más que su plazo.</summary>
public sealed record NetClientOptions
{
    public string Host { get; init; } = "10.0.2.2";
    public int Port { get; init; } = 47801;
    public TimeSpan ConnectTimeout { get; init; } = TimeSpan.FromSeconds(2);
    public TimeSpan QuickTimeout { get; init; } = TimeSpan.FromSeconds(6);
    public TimeSpan ScanTimeout { get; init; } = TimeSpan.FromSeconds(35);
    public TimeSpan ConnectNetworkTimeout { get; init; } = TimeSpan.FromSeconds(75);
}

/// <summary>
/// Cliente de <c>genesis.net/v1</c>: una conexión TCP corta por petición, una
/// línea JSON de ida y otra de vuelta. Desde la VM, el anfitrión es 10.0.2.2
/// (red de usuario de QEMU; no hace falta Internet). Todo es asíncrono y con
/// plazo: la interfaz de Windows nunca se queda esperando a un anfitrión mudo.
/// </summary>
public sealed class NetClient(NetClientOptions? options = null)
{
    public const string Api = "genesis.net/v1";

    internal static readonly JsonSerializerOptions Json = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    private long _next;

    public NetClientOptions Options { get; } = options ?? new NetClientOptions();

    public Task<NetStatus> StatusAsync(CancellationToken ct = default) =>
        CallAsync<NetStatus>("status", null, Options.QuickTimeout, ct);

    public async Task<IReadOnlyList<WifiNetwork>> ScanAsync(bool rescan = true, CancellationToken ct = default) =>
        (await CallAsync<ScanResult>("scan", new { rescan }, Options.ScanTimeout, ct).ConfigureAwait(false)).Networks;

    public async Task<IReadOnlyList<SavedNetwork>> SavedAsync(CancellationToken ct = default) =>
        (await CallAsync<SavedResult>("saved", null, Options.QuickTimeout, ct).ConfigureAwait(false)).Saved;

    /// <summary>
    /// Conecta. Sin contraseña ni usuario, si la red está guardada usa lo guardado.
    /// La contraseña viaja una vez al anfitrión por el canal local y no se guarda en Windows.
    /// </summary>
    public Task<NetStatus> ConnectAsync(string ssid, string? password = null, string? identity = null,
        string? security = null, bool autoconnect = true, bool hidden = false, CancellationToken ct = default) =>
        CallAsync<NetStatus>("connect", new { ssid, password, identity, security, autoconnect, hidden },
            Options.ConnectNetworkTimeout, ct);

    public Task<NetStatus> DisconnectAsync(CancellationToken ct = default) =>
        CallAsync<NetStatus>("disconnect", null, Options.QuickTimeout, ct);

    public Task ForgetAsync(string ssid, CancellationToken ct = default) =>
        CallAsync<JsonObject>("forget", new { ssid }, Options.QuickTimeout, ct);

    public Task SetAutoconnectAsync(string ssid, bool on, CancellationToken ct = default) =>
        CallAsync<JsonObject>("autoconnect", new { ssid, on }, Options.QuickTimeout, ct);

    public Task<NetStatus> SetRadioAsync(bool on, CancellationToken ct = default) =>
        CallAsync<NetStatus>("radio", new { on }, Options.QuickTimeout, ct);

    public async Task<string> VersionAsync(CancellationToken ct = default) =>
        (await CallAsync<JsonObject>("version", null, Options.QuickTimeout, ct).ConfigureAwait(false))["version"]?.GetValue<string>() ?? "?";

    /// <summary>Una petición con su plazo total (conectar + enviar + esperar la respuesta).</summary>
    public async Task<T> CallAsync<T>(string op, object? parameters, TimeSpan timeout, CancellationToken ct = default)
    {
        var id = $"red-{Environment.ProcessId:x}-{Interlocked.Increment(ref _next)}";
        var req = new JsonObject { ["v"] = Api, ["id"] = id, ["op"] = op };
        if (parameters is not null)
        {
            req["params"] = JsonSerializer.SerializeToNode(parameters, Json);
        }

        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(timeout);
        string line;
        var conectado = false;
        try
        {
            using var tcp = new TcpClient { NoDelay = true };
            using (var cc = CancellationTokenSource.CreateLinkedTokenSource(cts.Token))
            {
                cc.CancelAfter(Options.ConnectTimeout);
                await tcp.ConnectAsync(Options.Host, Options.Port, cc.Token).ConfigureAwait(false);
            }
            conectado = true;
            var stream = tcp.GetStream();
            var bytes = Encoding.UTF8.GetBytes(req.ToJsonString() + "\n");
            await stream.WriteAsync(bytes, cts.Token).ConfigureAwait(false);
            using var reader = new StreamReader(stream, Encoding.UTF8);
            line = await reader.ReadLineAsync(cts.Token).ConfigureAwait(false)
                   ?? throw new NetUnavailableException("el anfitrión cerró la conexión sin responder");
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new NetUnavailableException(conectado
                ? $"Ubuntu no ha respondido en {timeout.TotalSeconds:0} s ({op})"
                : $"no se puede conectar con Ubuntu ({Options.Host}:{Options.Port}) en {Options.ConnectTimeout.TotalSeconds:0} s");
        }
        catch (SocketException e)
        {
            throw new NetUnavailableException($"no se puede hablar con Ubuntu ({Options.Host}:{Options.Port}): {e.SocketErrorCode}", e);
        }
        catch (IOException e)
        {
            throw new NetUnavailableException($"se cortó la conexión con Ubuntu: {e.Message}", e);
        }

        JsonNode? resp;
        try
        {
            resp = JsonNode.Parse(line);
        }
        catch (JsonException e)
        {
            throw new NetUnavailableException("respuesta no válida del anfitrión", e);
        }
        if (resp?["v"]?.GetValue<string>() != Api)
        {
            throw new NetUnavailableException("respuesta de otra versión de la API");
        }
        if (resp["ok"]?.GetValue<bool>() != true)
        {
            var err = resp["error"];
            throw new NetApiException(err?["code"]?.GetValue<string>() ?? "internal",
                err?["message"]?.GetValue<string>() ?? "error del anfitrión");
        }
        return resp["result"].Deserialize<T>(Json)
               ?? throw new NetUnavailableException($"{op} sin resultado");
    }

    private sealed record ScanResult(IReadOnlyList<WifiNetwork> Networks);
    private sealed record SavedResult(IReadOnlyList<SavedNetwork> Saved);
}
