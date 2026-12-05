using Genesis.HardwareClient.Protocol;

namespace Genesis.HardwareClient;

/// <summary>Ajustes del cliente. Los valores por defecto sirven para G-Helper.</summary>
public sealed record HwClientOptions
{
    /// <summary>Tiempo máximo de un intento (escribir la petición y leer la respuesta).</summary>
    public TimeSpan RequestTimeout { get; init; } = TimeSpan.FromSeconds(5);

    /// <summary>Intentos totales por petición lógica, con el mismo id.</summary>
    public int MaxAttempts { get; init; } = 4;

    /// <summary>Primera espera de la espera exponencial (sin <c>retry_after_ms</c>).</summary>
    public TimeSpan BaseRetryDelay { get; init; } = TimeSpan.FromMilliseconds(200);

    /// <summary>
    /// Espera máxima entre intentos. Si el servidor pide esperar más
    /// (<c>retry_after_ms</c> mayor), no se reintenta y se devuelve el error:
    /// nunca se reintenta antes de lo que pide el servidor.
    /// </summary>
    public TimeSpan MaxRetryDelay { get; init; } = TimeSpan.FromSeconds(5);

    /// <summary>
    /// Códigos que se reintentan con el mismo id. Por defecto los del encargo
    /// (<c>busy</c>, <c>backend_failure</c>) más <c>rate_limited</c>, que la
    /// especificación (§7) marca como «sí, tras esperar». <c>not_available</c> e
    /// <c>internal</c> también son transitorios en el servidor, pero suelen
    /// indicar un estado que no cambia en segundos (MUX en dGPU, GPU apagada);
    /// se pueden añadir aquí.
    /// </summary>
    public IReadOnlySet<HwErrorCode> RetryOn { get; init; } =
        new HashSet<HwErrorCode> { HwErrorCode.Busy, HwErrorCode.BackendFailure, HwErrorCode.RateLimited };

    /// <summary>¿Se reintenta si se agota el tiempo o se cae la conexión?</summary>
    public bool RetryOnTransportFailure { get; init; } = true;

    /// <summary>Generador de identificadores de operación.</summary>
    public Func<string> IdGenerator { get; init; } = () => OperationIds.NewId();

    /// <summary>Espera entre intentos (inyectable en pruebas).</summary>
    public Func<TimeSpan, CancellationToken, Task> Delay { get; init; } = Task.Delay;
}
