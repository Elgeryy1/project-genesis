using System.Text.Json.Serialization;

namespace Genesis.HardwareClient.Protocol;

/// <summary>
/// Los 15 códigos de error de <c>genesis.hw/v1</c> (<c>ErrorCode</c> en protocol.rs,
/// tabla §7 de HARDWARE_API.md).
/// </summary>
[JsonConverter(typeof(JsonStringEnumConverter<HwErrorCode>))]
public enum HwErrorCode
{
    /// <summary><c>v</c> distinta de <c>genesis.hw/v1</c>.</summary>
    [JsonStringEnumMemberName("unsupported_version")] UnsupportedVersion,
    /// <summary>El sobre no es JSON válido o tiene campos de más.</summary>
    [JsonStringEnumMemberName("malformed")] Malformed,
    /// <summary>Identificador fuera del formato.</summary>
    [JsonStringEnumMemberName("invalid_id")] InvalidId,
    /// <summary>Operación inexistente.</summary>
    [JsonStringEnumMemberName("unknown_op")] UnknownOp,
    /// <summary>El dominio no puede invocarla.</summary>
    [JsonStringEnumMemberName("unauthorized")] Unauthorized,
    /// <summary>Tipos, campos o coherencia.</summary>
    [JsonStringEnumMemberName("invalid_params")] InvalidParams,
    /// <summary>Fuera de la envolvente del modelo.</summary>
    [JsonStringEnumMemberName("out_of_range")] OutOfRange,
    /// <summary>El modelo o el kernel no lo tienen.</summary>
    [JsonStringEnumMemberName("unsupported_on_model")] UnsupportedOnModel,
    /// <summary>Demasiadas peticiones; <c>retry_after_ms</c> dice cuánto esperar.</summary>
    [JsonStringEnumMemberName("rate_limited")] RateLimited,
    /// <summary>Otra transición en curso o RTX arrendada.</summary>
    [JsonStringEnumMemberName("busy")] Busy,
    /// <summary>Existe pero no ahora.</summary>
    [JsonStringEnumMemberName("not_available")] NotAvailable,
    /// <summary>Mismo id con otros parámetros.</summary>
    [JsonStringEnumMemberName("idempotency_conflict")] IdempotencyConflict,
    /// <summary>Falta una condición del modelo (curva antes de límites).</summary>
    [JsonStringEnumMemberName("precondition_failed")] PreconditionFailed,
    /// <summary>El hardware o el kernel devolvieron un error.</summary>
    [JsonStringEnumMemberName("backend_failure")] BackendFailure,
    /// <summary>Fallo del servicio.</summary>
    [JsonStringEnumMemberName("internal")] Internal,
}

/// <summary>Error devuelto por el servicio.</summary>
/// <param name="Code">Código tipado.</param>
/// <param name="Message">Texto en español para el usuario. No debe analizarse.</param>
/// <param name="Field">Parámetro culpable, con notación de ruta.</param>
/// <param name="RetryAfterMs">Espera sugerida antes de reintentar.</param>
public sealed record HwError(HwErrorCode Code, string Message, string? Field, ulong? RetryAfterMs)
{
    /// <summary>
    /// Errores que el servidor no fija en la caché de idempotencia (service.rs):
    /// reintentar con el mismo id puede funcionar.
    /// </summary>
    public bool IsTransient => Code is HwErrorCode.Busy or HwErrorCode.BackendFailure
        or HwErrorCode.NotAvailable or HwErrorCode.Internal or HwErrorCode.RateLimited;

    public override string ToString() =>
        Field is null ? $"{Wire.Name(Code)}: {Message}" : $"{Wire.Name(Code)} ({Field}): {Message}";
}
