using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Genesis.HardwareClient.Protocol;

/// <summary>La respuesta no respeta el protocolo (versión, estado, id o JSON).</summary>
public sealed class HwProtocolException : Exception
{
    public HwProtocolException(string message, Exception? inner = null) : base(message, inner) { }
}

/// <summary>Sobre de petición y respuesta de <c>genesis.hw/v1</c>.</summary>
public static class Envelope
{
    /// <summary>
    /// Serializa <c>{"v","id","op","params"}</c>. <c>params</c> se omite en las
    /// operaciones sin parámetros (el servidor acepta ausente, null o {}).
    /// </summary>
    public static byte[] SerializeRequest(string id, HwRequest request)
    {
        ArgumentNullException.ThrowIfNull(request);
        if (!OperationIds.IsValid(id))
        {
            throw new ArgumentException("id: 1–64 caracteres [A-Za-z0-9_-]", nameof(id));
        }

        var o = new JsonObject
        {
            ["v"] = Wire.ApiVersion,
            ["id"] = id,
            ["op"] = request.Operation.WireName(),
        };
        var p = request.BuildParams();
        if (p is not null)
        {
            o["params"] = p;
        }

        var bytes = Encoding.UTF8.GetBytes(o.ToJsonString(Wire.Options));
        if (bytes.Length > FrameCodec.MaxFrame)
        {
            throw new FrameException(FrameError.TooLarge, "la petición no cabe en una trama");
        }

        return bytes;
    }

    /// <summary>Interpreta una respuesta. Lanza <see cref="HwProtocolException"/> si no es válida.</summary>
    public static HwResponse ParseResponse(ReadOnlySpan<byte> payload)
    {
        JsonDocument doc;
        try
        {
            var reader = new Utf8JsonReader(payload);
            doc = JsonDocument.ParseValue(ref reader);
        }
        catch (JsonException e)
        {
            throw new HwProtocolException("respuesta que no es JSON", e);
        }

        using (doc)
        {
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object)
            {
                throw new HwProtocolException("la respuesta no es un objeto JSON");
            }

            var v = Str(root, "v");
            if (v != Wire.ApiVersion)
            {
                throw new HwProtocolException($"versión de respuesta inesperada: {v ?? "(ausente)"}");
            }

            var id = Str(root, "id");
            var statusText = Str(root, "status") ?? throw new HwProtocolException("respuesta sin status");
            if (!Wire.TryParse<ResponseStatus>(statusText, out var status))
            {
                throw new HwProtocolException($"status desconocido: {statusText}");
            }

            JsonElement? result = root.TryGetProperty("result", out var r) && r.ValueKind != JsonValueKind.Null
                ? r.Clone()
                : null;

            HwError? error = null;
            if (root.TryGetProperty("error", out var e) && e.ValueKind == JsonValueKind.Object)
            {
                var codeText = Str(e, "code") ?? throw new HwProtocolException("error sin code");
                if (!Wire.TryParse<HwErrorCode>(codeText, out var code))
                {
                    throw new HwProtocolException($"código de error desconocido: {codeText}");
                }

                ulong? retry = null;
                if (e.TryGetProperty("retry_after_ms", out var ra) && ra.ValueKind != JsonValueKind.Null)
                {
                    // Un valor negativo, decimal o de otro tipo es una respuesta fuera de protocolo,
                    // nunca una FormatException que llegue sin capturar a G-Helper.
                    if (ra.ValueKind != JsonValueKind.Number || !ra.TryGetUInt64(out var ms))
                    {
                        throw new HwProtocolException("retry_after_ms no es un entero sin signo");
                    }

                    retry = ms;
                }
                error = new HwError(code, Str(e, "message") ?? string.Empty, Str(e, "field"), retry);
            }

            if (status == ResponseStatus.Error && error is null)
            {
                throw new HwProtocolException("status error sin objeto error");
            }

            if (status != ResponseStatus.Error && result is null)
            {
                throw new HwProtocolException($"status {statusText} sin result");
            }

            return new HwResponse(id, status, result, error, Encoding.UTF8.GetString(payload));
        }
    }

    private static string? Str(JsonElement o, string name) =>
        o.TryGetProperty(name, out var p) && p.ValueKind == JsonValueKind.String ? p.GetString() : null;
}

/// <summary>Respuesta sin tipar, tal como llegó.</summary>
/// <param name="Id">Ausente solo si la petición no tenía un id legible.</param>
/// <param name="Status">ok, pending o error.</param>
/// <param name="Result">Resultado (ok/pending).</param>
/// <param name="Error">Error (status error).</param>
/// <param name="RawJson">Texto exacto recibido, para diagnóstico y para comparar repeticiones.</param>
public sealed record HwResponse(string? Id, ResponseStatus Status, JsonElement? Result, HwError? Error, string RawJson)
{
    public bool IsSuccess => Status != ResponseStatus.Error;

    /// <summary>Deserializa el resultado con las opciones del protocolo.</summary>
    public T? ResultAs<T>()
    {
        if (Result is not { } r)
        {
            return default;
        }

        try
        {
            return r.Deserialize<T>(Wire.Options);
        }
        catch (JsonException e)
        {
            throw new HwProtocolException($"resultado que no encaja en {typeof(T).Name}: {e.Message}", e);
        }
    }
}

/// <summary>Respuesta con el resultado ya tipado.</summary>
public sealed record HwResponse<T>(HwResponse Raw, T? Result)
{
    public string? Id => Raw.Id;

    public ResponseStatus Status => Raw.Status;

    public HwError? Error => Raw.Error;

    public bool IsSuccess => Raw.IsSuccess;

    /// <summary>Número de intentos que hicieron falta (1 si no hubo reintentos).</summary>
    public int Attempts { get; init; } = 1;
}
