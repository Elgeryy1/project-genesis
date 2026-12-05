using Genesis.HardwareClient.Protocol;

namespace Genesis.HardwareClient;

/// <summary>El servicio respondió con un error de la API.</summary>
public sealed class HwApiException : Exception
{
    public HwApiException(HwOperation operation, string? requestId, HwError error)
        : base($"{operation.WireName()} falló: {error}")
    {
        Operation = operation;
        RequestId = requestId;
        Error = error;
    }

    public HwOperation Operation { get; }

    public string? RequestId { get; }

    public HwError Error { get; }

    public HwErrorCode Code => Error.Code;
}

/// <summary>No se pudo obtener respuesta: conexión caída o tiempo agotado en todos los intentos.</summary>
public sealed class HwTransportException : Exception
{
    public HwTransportException(string message, int attempts, Exception? inner) : base(message, inner) =>
        Attempts = attempts;

    public int Attempts { get; }
}

/// <summary>Aviso de reintento (diagnóstico).</summary>
public sealed class HwRetryEventArgs : EventArgs
{
    public HwRetryEventArgs(HwOperation operation, string requestId, int attempt, TimeSpan delay, string reason)
    {
        Operation = operation;
        RequestId = requestId;
        Attempt = attempt;
        Delay = delay;
        Reason = reason;
    }

    public HwOperation Operation { get; }

    /// <summary>El mismo id en todos los intentos.</summary>
    public string RequestId { get; }

    /// <summary>Intento que acaba de fallar (desde 1).</summary>
    public int Attempt { get; }

    public TimeSpan Delay { get; }

    public string Reason { get; }
}
