using System.Text.Json;
using System.Text.Json.Serialization;

namespace Genesis.HardwareClient.Protocol;

// Resultados tipados de cada operación. Los campos salen de service.rs
// (función execute) y de backend/mod.rs. Nombres en snake_case por la
// política de Wire.Options.

public sealed record RangeInfo(int Min, int Max);

public sealed record FanCurvePolicyInfo(int Points, int TempMinC, int TempMaxC);

public sealed record ChargeLimitPolicyInfo(int Min, int Max, IReadOnlyList<byte> Allowed);

public sealed record GpuCapabilitiesInfo(bool HasDgpu, bool HasMux, bool UltimateRequiresReboot);

/// <summary>Resultado de <c>GetCapabilities</c>.</summary>
public sealed record CapabilitiesInfo(
    string Api,
    string Model,
    string DisplayName,
    IReadOnlyList<string> Operations,
    IReadOnlyList<ProfileId> Profiles,
    IReadOnlyList<FanId> Fans,
    FanCurvePolicyInfo FanCurve,
    IReadOnlyDictionary<LimitKind, RangeInfo> PowerLimits,
    IReadOnlyDictionary<LimitKind, RangeInfo> PowerLimitsBattery,
    bool PptRequiresFanCurve,
    ChargeLimitPolicyInfo ChargeLimit,
    int KeyboardBacklightLevels,
    IReadOnlyList<int> RefreshRatesHz,
    bool SupportsOverdrive,
    GpuCapabilitiesInfo Gpu)
{
    /// <summary>¿Puede quien pregunta invocar esta operación?</summary>
    public bool Allows(HwOperation op) => Operations.Contains(op.WireName());
}

/// <summary>Resultado de <c>GetPowerProfile</c>.</summary>
public sealed record PowerProfileInfo(ProfileId Profile, FirmwareMode FirmwareMode, bool ThermalWatchdogTripped);

/// <summary>Resultado de <c>SetPowerProfile</c>.</summary>
public sealed record ProfileResult(ProfileId Profile);

/// <summary>Resultado de <c>GetGpuState</c>.</summary>
public sealed record GpuStateInfo(
    GpuMode Mode,
    bool DgpuPowered,
    MuxMode Mux,
    Domain? LeasedTo,
    string? PendingTransition,
    bool UltimateRequested);

/// <summary>Transición de GPU (<c>RequestGpuTransition</c>, <c>GetTransition</c>).</summary>
public sealed record GpuTransitionInfo(
    string TransitionId,
    GpuMode Target,
    TransitionState State,
    Domain RequestedBy,
    ulong StartedMs,
    string? Detail);

/// <summary>Resultado de <c>GetBatteryStatus</c>.</summary>
public sealed record BatteryInfo(
    byte Percent,
    string State,
    bool AcOnline,
    uint? EnergyFullMwh,
    uint? EnergyDesignMwh,
    uint? PowerNowMw,
    uint? CycleCount,
    byte? ChargeLimit);

/// <summary>Resultado de <c>SetChargeLimit</c>.</summary>
public sealed record ChargeLimitResult(byte Percent);

public sealed record FanReading(FanId Fan, uint Rpm);

/// <summary>Resultado de <c>GetFanTelemetry</c>.</summary>
public sealed record FanTelemetryInfo(IReadOnlyList<FanReading> Fans);

/// <summary>
/// Curva de un ventilador en <c>GetFanCurves</c>: o bien la de fábrica (el
/// servidor responde la cadena <c>"factory"</c>, sin puntos), o bien una
/// personalizada.
/// </summary>
[JsonConverter(typeof(FanCurveEntryConverter))]
public sealed record FanCurveEntry(IReadOnlyList<CurvePoint>? Points)
{
    public static FanCurveEntry Factory { get; } = new((IReadOnlyList<CurvePoint>?)null);

    public bool IsFactory => Points is null;
}

/// <summary>Resultado de <c>GetFanCurves</c>.</summary>
public sealed record FanCurvesInfo(ProfileId Profile, IReadOnlyDictionary<FanId, FanCurveEntry> Curves);

/// <summary>Resultado de <c>SetFanCurve</c>.</summary>
public sealed record FanCurveResult(ProfileId Profile, FanId Fan);

/// <summary>Resultado de <c>ResetFanCurves</c>.</summary>
public sealed record ResetFanCurvesResult(ProfileId Profile, bool ApuLimitsIgnoredByFirmware);

/// <summary>Resultado de <c>GetTemperatures</c>.</summary>
public sealed record TemperatureInfo(float? CpuC, float? GpuC);

/// <summary>Resultado de <c>GetPowerConsumption</c>.</summary>
public sealed record PowerConsumptionInfo(float? BatteryDischargeW, float? ApuW);

/// <summary>Resultado de <c>GetPowerLimits</c>.</summary>
public sealed record PowerLimitsInfo(
    ProfileId Profile,
    IReadOnlyDictionary<LimitKind, ushort> Configured,
    IReadOnlyDictionary<LimitKind, ushort> Effective);

/// <summary>Resultado de <c>SetPowerLimits</c>.</summary>
public sealed record PowerLimitsResult(ProfileId Profile, IReadOnlyDictionary<LimitKind, ushort> Effective);

/// <summary>Resultado de <c>GetDisplayMode</c> y <c>SetDisplayMode</c>.</summary>
public sealed record DisplayModeInfo(ushort? RefreshHz, bool? Overdrive, string AppliedBy);

/// <summary>Resultado de <c>SetKeyboardBacklight</c>.</summary>
public sealed record KeyboardBacklightResult(byte Level);

/// <summary>Resultado de <c>GetAutoPolicy</c> y <c>SetAutoPolicy</c>.</summary>
public sealed record AutoPolicyInfo(AutoPolicy? Policy);

internal sealed class FanCurveEntryConverter : JsonConverter<FanCurveEntry>
{
    public override FanCurveEntry Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType == JsonTokenType.String)
        {
            var s = reader.GetString();
            return s == "factory"
                ? FanCurveEntry.Factory
                : throw new JsonException($"curva no reconocida: \"{s}\"");
        }

        var points = JsonSerializer.Deserialize<List<CurvePoint>>(ref reader, options)
            ?? throw new JsonException("curva nula");
        return new FanCurveEntry(points);
    }

    public override void Write(Utf8JsonWriter writer, FanCurveEntry value, JsonSerializerOptions options)
    {
        if (value.Points is null)
        {
            writer.WriteStringValue("factory");
        }
        else
        {
            JsonSerializer.Serialize(writer, value.Points, options);
        }
    }
}
