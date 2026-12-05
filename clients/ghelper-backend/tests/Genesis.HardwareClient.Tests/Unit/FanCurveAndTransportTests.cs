using System.Net;
using System.Net.Sockets;
using Genesis.HardwareClient.Acpi;
using Genesis.HardwareClient.Protocol;
using Genesis.HardwareClient.Tests.Support;
using Genesis.HardwareClient.Transport;

namespace Genesis.HardwareClient.Tests.Unit;

public sealed class FanCurveAndTransportTests
{
    [Fact]
    public void Curva_ida_y_vuelta()
    {
        var pts = FanCurveCodec.Decode(TranslatorTests.OwnerTurboCurve);
        Assert.Equal(8, pts.Count);
        Assert.Equal(new CurvePoint(30, 17), pts[0]);
        Assert.Equal(new CurvePoint(100, 90), pts[7]);
        Assert.Equal(TranslatorTests.OwnerTurboCurve, FanCurveCodec.Encode(pts));
    }

    [Fact]
    public void Curva_de_tamano_incorrecto()
    {
        Assert.Throws<ArgumentException>(() => FanCurveCodec.Decode(new byte[15]));
        Assert.Throws<ArgumentException>(() => FanCurveCodec.Encode([new CurvePoint(30, 1)]));
    }

    [Fact]
    public void El_codec_no_corrige_valores_peligrosos()
    {
        // Duty 0 a 100 °C se transmite tal cual: lo rechaza el servidor contra la cota del modelo.
        var raw = new byte[16];
        raw[7] = 100;
        Assert.Equal(new CurvePoint(100, 0), FanCurveCodec.Decode(raw)[7]);
    }

    [Fact]
    public void El_transporte_de_laboratorio_solo_admite_bucle_local()
    {
        Assert.Throws<ArgumentException>(() => new TcpLabTransport(new IPEndPoint(IPAddress.Parse("192.168.1.10"), 47800)));
        Assert.Equal("tcp-lab://127.0.0.1:47800", new TcpLabTransport(47800).Description);
        _ = new TcpLabTransport(new IPEndPoint(IPAddress.IPv6Loopback, 47800));
    }

    [Fact]
    public void Direccion_vsock_serializada_como_sockaddr_vm()
    {
        var ep = new VsockEndPoint(40, VirtioVsockTransport.HostCid, 0x1234);
        var sa = ep.Serialize();
        Assert.Equal(VsockEndPoint.SerializedSize, sa.Size);
        Assert.Equal((AddressFamily)40, sa.Family);
        Assert.Equal(new byte[] { 0, 0, 0x34, 0x12, 0, 0, 2, 0, 0, 0 }, Enumerable.Range(2, 10).Select(i => sa[i]));
        var back = Assert.IsType<VsockEndPoint>(ep.Create(sa));
        Assert.Equal((2u, 0x1234u), (back.Cid, back.Port));
    }

    [Fact]
    public void Sin_viosock_la_consulta_de_familia_falla_con_claridad()
    {
        // En este equipo no hay controlador viosock: debe fallar con un mensaje, no colgarse.
        if (OperatingSystem.IsWindows())
        {
            var e = Assert.Throws<IOException>(() => VirtioVsockTransport.QueryAddressFamily());
            Assert.Contains("Viosock", e.Message, StringComparison.Ordinal);
        }
        else
        {
            Assert.Throws<PlatformNotSupportedException>(() => VirtioVsockTransport.QueryAddressFamily());
        }
    }

    [Fact]
    public void La_matriz_del_README_coincide_con_la_tabla_del_codigo()
    {
        var readme = File.ReadAllText(Path.Combine(LabServer.RepoRoot, "clients", "ghelper-backend", "README.md"));
        var expected = TranslationTable.ToMarkdown().ReplaceLineEndings("\n").Trim();
        Assert.Contains(expected, readme.ReplaceLineEndings("\n"), StringComparison.Ordinal);
    }
}
