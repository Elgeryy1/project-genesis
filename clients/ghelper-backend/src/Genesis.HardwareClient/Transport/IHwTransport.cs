namespace Genesis.HardwareClient.Transport;

/// <summary>
/// Transporte enchufable hacia el servicio de hardware. Solo abre un flujo
/// bidireccional; las tramas, el sobre y los reintentos son del cliente, que
/// es el mismo para TCP de laboratorio y para vsock.
/// </summary>
/// <remarks>
/// La identidad del invitado no viaja en los mensajes: la fija el anfitrión a
/// partir del transporte (CID de vsock + token de arranque, ADR-0005). Un
/// transporte no debe añadir campos al sobre.
/// </remarks>
public interface IHwTransport
{
    /// <summary>Descripción legible para registros (sin secretos).</summary>
    string Description { get; }

    /// <summary>Abre una conexión nueva. El llamante es dueño del flujo devuelto.</summary>
    ValueTask<Stream> ConnectAsync(CancellationToken ct);
}
