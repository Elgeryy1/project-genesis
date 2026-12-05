using Genesis.HardwareClient.Protocol;

namespace Genesis.HardwareClient.Acpi;

/// <summary>
/// Formato de curva de G-Helper / firmware ASUS: 16 bytes, primero las 8
/// temperaturas en °C y después los 8 ciclos de trabajo en % (tabla §1.3,
/// <c>DevsCPUFanCurve</c>). Se convierte a los 8 puntos de <c>SetFanCurve</c>.
/// </summary>
/// <remarks>
/// El códec no valida rangos ni monotonía: eso lo hace el servicio contra el
/// perfil del modelo (cota de seguridad incluida). Aquí solo se comprueba la
/// forma, para no inventar ni recortar valores en el invitado.
/// </remarks>
public static class FanCurveCodec
{
    public const int Points = 8;
    public const int Size = Points * 2;

    public static IReadOnlyList<CurvePoint> Decode(ReadOnlySpan<byte> raw)
    {
        if (raw.Length != Size)
        {
            throw new ArgumentException($"una curva de G-Helper ocupa {Size} bytes, no {raw.Length}", nameof(raw));
        }

        var pts = new CurvePoint[Points];
        for (var i = 0; i < Points; i++)
        {
            pts[i] = new CurvePoint(raw[i], raw[Points + i]);
        }

        return pts;
    }

    public static byte[] Encode(IReadOnlyList<CurvePoint> points)
    {
        ArgumentNullException.ThrowIfNull(points);
        if (points.Count != Points)
        {
            throw new ArgumentException($"el formato de G-Helper tiene {Points} puntos, no {points.Count}", nameof(points));
        }

        var raw = new byte[Size];
        for (var i = 0; i < Points; i++)
        {
            raw[i] = points[i].TempC;
            raw[Points + i] = points[i].DutyPct;
        }

        return raw;
    }
}
