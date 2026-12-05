using System.Text.Json;
using System.Text.Json.Serialization;

namespace Genesis.HardwareClient.Protocol;

/// <summary>Opciones JSON del protocolo y utilidades de nombres en el cable.</summary>
public static class Wire
{
    /// <summary>Versión de la API.</summary>
    public const string ApiVersion = "genesis.hw/v1";

    /// <summary>
    /// snake_case para propiedades; los enumerados llevan sus nombres explícitos.
    /// Los campos de respuesta desconocidos se ignoran: según HARDWARE_API.md §3,
    /// añadir campos de respuesta es un cambio compatible.
    /// </summary>
    public static JsonSerializerOptions Options { get; } = CreateOptions();

    private static JsonSerializerOptions CreateOptions()
    {
        var o = new JsonSerializerOptions(JsonSerializerDefaults.General)
        {
            PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower,
            DictionaryKeyPolicy = null,
            DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
            NumberHandling = JsonNumberHandling.Strict,
            WriteIndented = false,
        };
        o.MakeReadOnly(populateMissingResolver: true);
        return o;
    }

    /// <summary>Nombre en el cable de un valor enumerado del protocolo.</summary>
    public static string Name<T>(T value) where T : struct, Enum =>
        JsonSerializer.Serialize(value, Options).Trim('"');

    /// <summary>Interpreta el nombre en el cable de un valor enumerado.</summary>
    public static bool TryParse<T>(string name, out T value) where T : struct, Enum
    {
        try
        {
            value = JsonSerializer.Deserialize<T>(JsonSerializer.Serialize(name), Options);
            return true;
        }
        catch (JsonException)
        {
            value = default;
            return false;
        }
    }
}
