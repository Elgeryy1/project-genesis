using System.Buffers.Binary;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Genesis.SessionClient;

/// <summary>Rectángulo en píxeles de la pantalla de Windows.</summary>
public readonly record struct Rect(int X, int Y, int W, int H);

/// <summary>Aplicación del catálogo del anfitrión (Windows no puede ampliarlo).</summary>
public sealed record App(string AppId, string Nombre, string Dominio, string Color);

/// <summary>Mensaje recibido del anfitrión.</summary>
public abstract record DelAnfitrion;
public sealed record Bienvenida(IReadOnlyList<App> Apps) : DelAnfitrion;
public sealed record VentanaAbierta(ulong Id, App App, Rect Rect) : DelAnfitrion;
public sealed record VentanaCerrada(ulong Id) : DelAnfitrion;
public sealed record ErrorAnfitrion(string Codigo, string Mensaje) : DelAnfitrion;
public sealed record Pong : DelAnfitrion;

/// <summary>
/// <c>genesis.sesion/v1</c> (services/genesis-lanzador): tramas de longitud
/// u32 big-endian + JSON de como máximo 64 KiB. El anfitrión decide; aquí solo
/// se pide. Todo lo que llega se valida: un anfitrión no debería mandar nada
/// raro, pero el agente no se fía de longitudes ni de cadenas.
/// </summary>
public static partial class Protocolo
{
    public const string Version = "genesis.sesion/v1";
    public const uint PuertoVsock = 47810;
    public const int MaxTrama = 64 * 1024;

    public static readonly string[] Eventos = ["raise", "minimize", "restore", "close"];

    [GeneratedRegex("^#[0-9a-fA-F]{6}$")]
    private static partial Regex ColorValido();

    [GeneratedRegex("^[a-z0-9][a-z0-9-]{0,31}$")]
    private static partial Regex AppIdValido();

    public static bool EsAppId(string s) => AppIdValido().IsMatch(s);

    private static byte[] Json(object o) => JsonSerializer.SerializeToUtf8Bytes(o);

    public static byte[] Hola(string token, int ancho, int alto) =>
        Json(new { type = "hello", version = Version, token, screen = new { w = ancho, h = alto } });

    public static byte[] Lanzar(string appId) =>
        EsAppId(appId) ? Json(new { type = "launch_app", app_id = appId }) : throw new ArgumentException("app_id no válido", nameof(appId));

    public static byte[] Evento(ulong id, string evento) =>
        Array.IndexOf(Eventos, evento) >= 0 ? Json(new { type = "window_event", id, @event = evento }) : throw new ArgumentException("evento no válido", nameof(evento));

    /// <summary>Área de cliente del testigo tras moverlo o redimensionarlo (píxeles de Windows).</summary>
    public static byte[] Movida(ulong id, Rect r) =>
        r.W > 0 && r.H > 0
            ? Json(new { type = "window_moved", id, rect = new { x = r.X, y = r.Y, w = r.W, h = r.H } })
            : throw new ArgumentException("rectángulo vacío", nameof(r));

    public static byte[] Ping() => Json(new { type = "ping" });

    public static async Task EscribirAsync(Stream s, byte[] json, CancellationToken ct)
    {
        if (json.Length == 0 || json.Length > MaxTrama) throw new ArgumentException("trama vacía o demasiado grande");
        var cab = new byte[4];
        BinaryPrimitives.WriteUInt32BigEndian(cab, (uint)json.Length);
        await s.WriteAsync(cab, ct).ConfigureAwait(false);
        await s.WriteAsync(json, ct).ConfigureAwait(false);
        await s.FlushAsync(ct).ConfigureAwait(false);
    }

    /// <summary>Lee una trama; null si el anfitrión cerró la conexión.</summary>
    public static async Task<byte[]?> LeerAsync(Stream s, CancellationToken ct)
    {
        var cab = new byte[4];
        try
        {
            await s.ReadExactlyAsync(cab, ct).ConfigureAwait(false);
        }
        catch (EndOfStreamException)
        {
            return null;
        }
        var n = BinaryPrimitives.ReadUInt32BigEndian(cab);
        if (n == 0 || n > MaxTrama) throw new InvalidDataException($"trama de {n} bytes");
        var b = new byte[n];
        await s.ReadExactlyAsync(b, ct).ConfigureAwait(false);
        return b;
    }

    /// <summary>Interpreta un mensaje del anfitrión; null si no es válido.</summary>
    public static DelAnfitrion? Interpretar(ReadOnlySpan<byte> json)
    {
        try
        {
            using var d = JsonDocument.Parse(json.ToArray());
            var r = d.RootElement;
            return Texto(r, "type") switch
            {
                "welcome" when Texto(r, "version") == Version && r.TryGetProperty("apps", out var apps) && apps.ValueKind == JsonValueKind.Array
                    => new Bienvenida(apps.EnumerateArray().Take(32).Select(LeerApp).OfType<App>().ToList()),
                "window_opened" => LeerVentana(r),
                "window_closed" when r.TryGetProperty("id", out var id) && id.TryGetUInt64(out var v) => new VentanaCerrada(v),
                "error" => new ErrorAnfitrion(Corta(Texto(r, "code")), Corta(Texto(r, "message"))),
                "pong" => new Pong(),
                _ => null,
            };
        }
        // UTF-8 no válido da DecoderFallbackException (ArgumentException), no
        // JsonException: lo encontró el fuzzing de las pruebas.
        catch (Exception e) when (e is JsonException or ArgumentException or InvalidOperationException or FormatException)
        {
            return null;
        }
    }

    private static string? Texto(JsonElement e, string p) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(p, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static string Corta(string? s) => s is null ? "" : new string(s.Where(c => !char.IsControl(c)).Take(200).ToArray());

    private static App? LeerApp(JsonElement e)
    {
        var id = Texto(e, "app_id");
        var nombre = Texto(e, "name");
        var dominio = Texto(e, "domain");
        var color = Texto(e, "color");
        if (id is null || !EsAppId(id) || string.IsNullOrWhiteSpace(nombre) || nombre.Length > 64 || nombre.Any(char.IsControl)
            || dominio is null || !AppIdValido().IsMatch(dominio) || color is null || !ColorValido().IsMatch(color))
        {
            return null;
        }
        return new App(id, nombre, dominio, color);
    }

    private static VentanaAbierta? LeerVentana(JsonElement r)
    {
        var app = LeerApp(r);
        if (app is null || !r.TryGetProperty("id", out var id) || !id.TryGetUInt64(out var v)) return null;
        if (!r.TryGetProperty("rect", out var re)) return null;
        int Num(string p) => re.TryGetProperty(p, out var x) && x.TryGetInt32(out var n) ? n : int.MinValue;
        var rect = new Rect(Num("x"), Num("y"), Num("w"), Num("h"));
        if (rect.X is < -16384 or > 16384 || rect.Y is < -16384 or > 16384 || rect.W is < 1 or > 16384 || rect.H is < 1 or > 16384) return null;
        return new VentanaAbierta(v, app, rect);
    }
}
