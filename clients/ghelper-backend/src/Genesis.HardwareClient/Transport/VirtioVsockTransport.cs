using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Genesis.HardwareClient.Transport;

/// <summary>
/// <b>Hueco para el transporte de producto</b>: virtio-vsock desde un invitado
/// Windows en KVM/QEMU con el controlador <c>viosock</c> de virtio-win.
/// <para>
/// <b>Estado: probado en la VM de Windows 11 25H2 de Genesis</b> (virtio-win,
/// 2026-12-05) [MEDIDO]: <c>viosocklib</c> solo admite E/S <b>síncrona</b>.
/// <c>ConnectAsync</c> da <c>ProtocolNotSupported</c> (no hay ConnectEx) y las
/// lecturas y escrituras asíncronas de <see cref="NetworkStream"/> dan «operación
/// no compatible con el tipo de objeto» (no hay E/S solapada). Por eso se conecta
/// con <see cref="Socket.Connect(EndPoint)"/> y se devuelve un
/// <see cref="SocketSyncStream"/>.
/// </para>
/// </summary>
/// <remarks>
/// Lo que sigue se ha leído en el código de virtio-win
/// (github.com/virtio-win/kvm-guest-drivers-windows, commit 54e1cb60, 2026-12-03) [DOC]:
/// <list type="bullet">
/// <item><c>viosock/inc/vio_sockets.h</c>: la familia de direcciones <b>no es fija</b>.
/// <c>ViosockGetAF()</c> abre <c>\\??\Viosock</c> y pide la familia con
/// <c>DeviceIoControl(IOCTL_GET_AF = 0x0801300C)</c>; si falla devuelve AF_UNSPEC.
/// <c>IOCTL_GET_CONFIG = 0x08013004</c> devuelve <c>guest_cid</c>.</item>
/// <item><c>sockaddr_vm</c> = <c>{ USHORT svm_family; USHORT svm_reserved1; UINT svm_port; UINT svm_cid; }</c>,
/// puerto y CID en orden de bytes del equipo (little-endian en x64).
/// <c>VMADDR_CID_HOST = 2</c>.</item>
/// <item><c>viosock/lib/install.c</c>: el proveedor Winsock (<c>%SystemRoot%\System32\viosocklib.dll</c>,
/// «Virtio Vsock STREAM») se registra con <c>WSCInstallProvider</c> para
/// <c>AF_VSOCK</c> (40 por defecto en <c>sys/public.h</c>) y <b>solo SOCK_STREAM</b>.
/// El servicio <c>VirtioSocketWSP</c> (<c>wspsvc</c>) lo mantiene.</item>
/// </list>
/// Inferencias [INF], pendientes de verificar en una VM real:
/// <list type="bullet">
/// <item>.NET admite familias que no conoce: <c>new Socket((AddressFamily)af, Stream, 0)</c> llama a
/// <c>WSASocketW</c> con ese valor, y un <see cref="EndPoint"/> propio serializa la dirección.
/// Es el mismo patrón que se usa con AF_HYPERV (34).</item>
/// <item><b>AF_HYPERV no sirve en KVM</b>: son sockets de VMBus de Hyper-V y QEMU no emula
/// <c>hv_sock</c> [PREV]. En Genesis el invitado usa virtio-vsock.</item>
/// <item>El destino en el producto es <c>genesis-broker</c> (CID 2, anfitrión), no
/// <c>genesis-hwmgr</c> directamente (HARDWARE_API.md §2). El puerto del broker aún no está
/// fijado en la documentación: se pasa por parámetro.</item>
/// <item>El broker identifica al invitado por CID + token de arranque. Si el token viaja
/// en un saludo previo, ese saludo pertenece a este transporte, no al sobre de <c>genesis.hw/v1</c>.
/// Su formato está pendiente (SECURE_BROKER.md).</item>
/// </list>
/// </remarks>
public sealed class VirtioVsockTransport : IHwTransport
{
    /// <summary>CID del anfitrión (<c>VMADDR_CID_HOST</c>).</summary>
    public const uint HostCid = 2;

    /// <summary>Valor por defecto de <c>AF_VSOCK</c> en viosock (sys/public.h).</summary>
    public const int DefaultAddressFamily = 40;

    internal const uint IoctlGetAf = 0x0801300C;

    public VirtioVsockTransport(uint port, uint cid = HostCid, int? addressFamily = null)
    {
        Port = port;
        Cid = cid;
        AddressFamilyOverride = addressFamily;
    }

    public uint Port { get; }

    public uint Cid { get; }

    /// <summary>Familia fija (pruebas). Si es null se pregunta al controlador.</summary>
    public int? AddressFamilyOverride { get; }

    public string Description => $"vsock://{Cid}:{Port}";

    public async ValueTask<Stream> ConnectAsync(CancellationToken ct)
    {
        var af = AddressFamilyOverride ?? QueryAddressFamily();
        var socket = new Socket((AddressFamily)af, SocketType.Stream, ProtocolType.Unspecified);
        try
        {
            // Síncrono en un hilo aparte: viosock no tiene ConnectEx.
            await Task.Run(() => socket.Connect(new VsockEndPoint(af, Cid, Port)), ct).ConfigureAwait(false);
            return new SocketSyncStream(socket);
        }
        catch
        {
            socket.Dispose();
            throw;
        }
    }

    /// <summary>
    /// Equivalente de <c>ViosockGetAF()</c>: pregunta la familia al controlador.
    /// </summary>
    /// <exception cref="PlatformNotSupportedException">Fuera de Windows.</exception>
    /// <exception cref="IOException">Sin controlador viosock o sin respuesta.</exception>
    public static int QueryAddressFamily()
    {
        if (!OperatingSystem.IsWindows())
        {
            throw new PlatformNotSupportedException("viosock solo existe en invitados Windows");
        }

        using var h = Native.CreateFileW(@"\\.\Viosock", 0x80000000 /* GENERIC_READ */, 1 /* FILE_SHARE_READ */,
            IntPtr.Zero, 3 /* OPEN_EXISTING */, 0x80 /* FILE_ATTRIBUTE_NORMAL */, IntPtr.Zero);
        if (h.IsInvalid)
        {
            throw new IOException($"no se pudo abrir \\\\.\\Viosock (error {Marshal.GetLastPInvokeError()}): ¿está instalado el controlador viosock?");
        }

        if (!Native.DeviceIoControl(h, IoctlGetAf, IntPtr.Zero, 0, out var af, sizeof(uint), out _, IntPtr.Zero)
            || af == 0 /* AF_UNSPEC */)
        {
            throw new IOException($"IOCTL_GET_AF falló (error {Marshal.GetLastPInvokeError()})");
        }

        return (int)af;
    }

    private static class Native
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        public static extern SafeFileHandle CreateFileW(
            string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll", SetLastError = true)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool DeviceIoControl(
            SafeFileHandle h, uint code, IntPtr inBuf, uint inSize, out uint outBuf, uint outSize, out uint returned, IntPtr overlapped);
    }
}

/// <summary>Dirección <c>sockaddr_vm</c> para un <see cref="Socket"/> de .NET.</summary>
public sealed class VsockEndPoint : EndPoint
{
    /// <summary>Tamaño serializado: 16 bytes (sockaddr_vm ocupa 12; el proveedor declara iMaxSockAddr = sizeof(sockaddr_in)).</summary>
    public const int SerializedSize = 16;

    private readonly int _family;

    public VsockEndPoint(int addressFamily, uint cid, uint port)
    {
        _family = addressFamily;
        Cid = cid;
        Port = port;
    }

    public uint Cid { get; }

    public uint Port { get; }

    public override AddressFamily AddressFamily => (AddressFamily)_family;

    public override SocketAddress Serialize()
    {
        // [0..1] familia (la escribe SocketAddress), [2..3] svm_reserved1,
        // [4..7] svm_port LE, [8..11] svm_cid LE, resto a cero.
        var sa = new SocketAddress(AddressFamily, SerializedSize);
        Span<byte> tmp = stackalloc byte[4];
        BinaryPrimitives.WriteUInt32LittleEndian(tmp, Port);
        for (var i = 0; i < 4; i++) sa[4 + i] = tmp[i];
        BinaryPrimitives.WriteUInt32LittleEndian(tmp, Cid);
        for (var i = 0; i < 4; i++) sa[8 + i] = tmp[i];
        return sa;
    }

    public override EndPoint Create(SocketAddress socketAddress)
    {
        ArgumentNullException.ThrowIfNull(socketAddress);
        Span<byte> tmp = stackalloc byte[4];
        for (var i = 0; i < 4; i++) tmp[i] = socketAddress[4 + i];
        var port = BinaryPrimitives.ReadUInt32LittleEndian(tmp);
        for (var i = 0; i < 4; i++) tmp[i] = socketAddress[8 + i];
        var cid = BinaryPrimitives.ReadUInt32LittleEndian(tmp);
        return new VsockEndPoint((int)socketAddress.Family, cid, port);
    }

    public override string ToString() => $"vsock:{Cid}:{Port}";
}
