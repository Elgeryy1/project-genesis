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
/// <summary>Descarga de la cuarentena del anfitrión que el usuario puede aceptar.</summary>
public sealed record DescargaLista(ulong Id, string Nombre, long Bytes, string Sha256, bool Analizada) : DelAnfitrion;
/// <summary>El antivirus del anfitrión la ha parado; se queda en la cuarentena.</summary>
public sealed record DescargaBloqueada(string Nombre, string Amenaza) : DelAnfitrion;
public sealed record TrozoDescarga(ulong Id, long Offset, byte[] Datos) : DelAnfitrion;
public sealed record FinDescarga(ulong Id) : DelAnfitrion;
public sealed record DescargaAbortada(ulong Id) : DelAnfitrion;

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

    public static readonly string[] Eventos = ["raise", "minimize", "restore", "close", "covered", "uncovered"];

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

    /// <summary>Respuesta del usuario a una descarga ofrecida.</summary>
    public static byte[] Decision(ulong id, bool aceptar) => Json(new { type = "download_decision", id, accept = aceptar });

    /// <summary>Mayor descarga que se acepta (igual que en el anfitrión).</summary>
    public const long MaxDescarga = 2L << 30;
    /// <summary>Mayor trozo que se acepta, ya decodificado.</summary>
    public const int MaxTrozo = 48 * 1024;

    [GeneratedRegex("^[0-9a-f]{64}$")]
    private static partial Regex Sha256Valido();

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
                "download_ready" => LeerDescarga(r),
                "download_blocked" when Texto(r, "name") is { } n => new DescargaBloqueada(Descargas.NombreSeguro(n), Corta(Texto(r, "threat"))),
                "download_chunk" => LeerTrozo(r),
                "download_end" when Id(r) is { } i => new FinDescarga(i),
                "download_aborted" when Id(r) is { } i => new DescargaAbortada(i),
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

    private static ulong? Id(JsonElement r) => r.TryGetProperty("id", out var id) && id.TryGetUInt64(out var v) ? v : null;

    private static DescargaLista? LeerDescarga(JsonElement r)
    {
        var nombre = Texto(r, "name");
        var sha = Texto(r, "sha256");
        var scan = Texto(r, "scan");
        if (Id(r) is not { } id || nombre is null || sha is null || !Sha256Valido().IsMatch(sha) || scan is not ("clean" or "unscanned")) return null;
        if (!r.TryGetProperty("size", out var t) || !t.TryGetInt64(out var bytes) || bytes is < 0 or > MaxDescarga) return null;
        return new DescargaLista(id, Descargas.NombreSeguro(nombre), bytes, sha, scan == "clean");
    }

    private static TrozoDescarga? LeerTrozo(JsonElement r)
    {
        if (Id(r) is not { } id || !r.TryGetProperty("offset", out var o) || !o.TryGetInt64(out var offset) || offset < 0) return null;
        var datos = Texto(r, "data");
        if (datos is null || datos.Length > (MaxTrozo + 2) / 3 * 4) return null;
        return new TrozoDescarga(id, offset, Convert.FromBase64String(datos));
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
