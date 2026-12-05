using System.Text.Json.Nodes;

namespace Genesis.HardwareClient.Protocol;

/// <summary>
/// Petición tipada de <c>genesis.hw/v1</c>. No hay ninguna petición genérica:
/// cada clase corresponde a una de las 21 operaciones y solo serializa sus
/// parámetros cerrados (requisito GH-25).
/// </summary>
public abstract record HwRequest
{
    /// <summary>Operación en el cable.</summary>
    public abstract HwOperation Operation { get; }

    /// <summary>Clase de la operación (lectura, escritura o GPU).</summary>
    public OpClass Class => Operation.Class();

    /// <summary>Parámetros, o <c>null</c> si la operación no admite ninguno.</summary>
    public virtual JsonObject? BuildParams() => null;
}

/// <summary>Petición cuyo resultado se deserializa como <typeparamref name="TResult"/>.</summary>
public abstract record HwRequest<TResult> : HwRequest;

internal static class P
{
    public static JsonNode Enum<T>(T v) where T : struct, System.Enum => JsonValue.Create(Wire.Name(v));
}

public sealed record GetCapabilities : HwRequest<CapabilitiesInfo>
{
    public override HwOperation Operation => HwOperation.GetCapabilities;
}

public sealed record GetPowerProfile : HwRequest<PowerProfileInfo>
{
    public override HwOperation Operation => HwOperation.GetPowerProfile;
}

public sealed record SetPowerProfile(ProfileId Profile) : HwRequest<ProfileResult>
{
    public override HwOperation Operation => HwOperation.SetPowerProfile;

    public override JsonObject BuildParams() => new() { ["profile"] = P.Enum(Profile) };
}

public sealed record GetGpuState : HwRequest<GpuStateInfo>
{
    public override HwOperation Operation => HwOperation.GetGpuState;
}

public sealed record RequestGpuTransition(GpuMode Target) : HwRequest<GpuTransitionInfo>
{
    public override HwOperation Operation => HwOperation.RequestGpuTransition;

    public override JsonObject BuildParams() => new() { ["target"] = P.Enum(Target) };
}

public sealed record GetTransition(string TransitionId) : HwRequest<GpuTransitionInfo>
{
    public override HwOperation Operation => HwOperation.GetTransition;

    public override JsonObject BuildParams() => new() { ["transition_id"] = TransitionId };
}

public sealed record GetBatteryStatus : HwRequest<BatteryInfo>
{
    public override HwOperation Operation => HwOperation.GetBatteryStatus;
}

public sealed record SetChargeLimit(byte Percent) : HwRequest<ChargeLimitResult>
{
    public override HwOperation Operation => HwOperation.SetChargeLimit;

    public override JsonObject BuildParams() => new() { ["percent"] = Percent };
}

public sealed record GetFanTelemetry : HwRequest<FanTelemetryInfo>
{
    public override HwOperation Operation => HwOperation.GetFanTelemetry;
}

public sealed record GetFanCurves(ProfileId Profile) : HwRequest<FanCurvesInfo>
{
    public override HwOperation Operation => HwOperation.GetFanCurves;

    public override JsonObject BuildParams() => new() { ["profile"] = P.Enum(Profile) };
}

public sealed record SetFanCurve : HwRequest<FanCurveResult>
{
    public SetFanCurve(ProfileId profile, FanId fan, IEnumerable<CurvePoint> points)
    {
        ArgumentNullException.ThrowIfNull(points);
        Profile = profile;
        Fan = fan;
        Points = [.. points];
    }

    public ProfileId Profile { get; }

    public FanId Fan { get; }

    /// <summary>Puntos en orden. El servidor exige exactamente los del modelo (8 en el GA403WP).</summary>
    public IReadOnlyList<CurvePoint> Points { get; }

    public override HwOperation Operation => HwOperation.SetFanCurve;

    public override JsonObject BuildParams()
    {
        var pts = new JsonArray();
        foreach (var p in Points)
        {
            pts.Add(new JsonObject { ["temp_c"] = p.TempC, ["duty_pct"] = p.DutyPct });
        }

        return new JsonObject { ["profile"] = P.Enum(Profile), ["fan"] = P.Enum(Fan), ["points"] = pts };
    }

    // Igualdad por valor también en la lista de puntos.
    public bool Equals(SetFanCurve? other) =>
        other is not null && Profile == other.Profile && Fan == other.Fan && Points.SequenceEqual(other.Points);

    public override int GetHashCode() => HashCode.Combine(Profile, Fan, Points.Count);
}

public sealed record ResetFanCurves(ProfileId Profile) : HwRequest<ResetFanCurvesResult>
{
    public override HwOperation Operation => HwOperation.ResetFanCurves;

    public override JsonObject BuildParams() => new() { ["profile"] = P.Enum(Profile) };
}

public sealed record GetTemperatures : HwRequest<TemperatureInfo>
{
    public override HwOperation Operation => HwOperation.GetTemperatures;
}

public sealed record GetPowerConsumption : HwRequest<PowerConsumptionInfo>
{
    public override HwOperation Operation => HwOperation.GetPowerConsumption;
}

public sealed record GetPowerLimits(ProfileId Profile) : HwRequest<PowerLimitsInfo>
{
    public override HwOperation Operation => HwOperation.GetPowerLimits;

    public override JsonObject BuildParams() => new() { ["profile"] = P.Enum(Profile) };
}

/// <summary>Uno o más límites de un perfil. Los ausentes no se tocan.</summary>
public sealed record SetPowerLimits : HwRequest<PowerLimitsResult>
{
    public SetPowerLimits(
        ProfileId profile,
        ushort? splW = null,
        ushort? spptW = null,
        ushort? fpptW = null,
        ushort? nvDynamicBoostW = null,
        ushort? nvTempTargetC = null)
    {
        if (splW is null && spptW is null && fpptW is null && nvDynamicBoostW is null && nvTempTargetC is null)
        {
            throw new ArgumentException("SetPowerLimits necesita al menos un límite");
        }

        Profile = profile;
        SplW = splW;
        SpptW = spptW;
        FpptW = fpptW;
        NvDynamicBoostW = nvDynamicBoostW;
        NvTempTargetC = nvTempTargetC;
    }

    /// <summary>Un único límite.</summary>
    public static SetPowerLimits Single(ProfileId profile, LimitKind kind, ushort value) => kind switch
    {
        LimitKind.SplW => new(profile, splW: value),
        LimitKind.SpptW => new(profile, spptW: value),
        LimitKind.FpptW => new(profile, fpptW: value),
        LimitKind.NvDynamicBoostW => new(profile, nvDynamicBoostW: value),
        LimitKind.NvTempTargetC => new(profile, nvTempTargetC: value),
        _ => throw new ArgumentOutOfRangeException(nameof(kind)),
    };

    public ProfileId Profile { get; }

    public ushort? SplW { get; }

    public ushort? SpptW { get; }

    public ushort? FpptW { get; }

    public ushort? NvDynamicBoostW { get; }

    public ushort? NvTempTargetC { get; }

    public override HwOperation Operation => HwOperation.SetPowerLimits;

    public override JsonObject BuildParams()
    {
        var o = new JsonObject { ["profile"] = P.Enum(Profile) };
        if (SplW is { } a) o["spl_w"] = a;
        if (SpptW is { } b) o["sppt_w"] = b;
        if (FpptW is { } c) o["fppt_w"] = c;
        if (NvDynamicBoostW is { } d) o["nv_dynamic_boost_w"] = d;
        if (NvTempTargetC is { } e) o["nv_temp_target_c"] = e;
        return o;
    }
}

public sealed record GetDisplayMode : HwRequest<DisplayModeInfo>
{
    public override HwOperation Operation => HwOperation.GetDisplayMode;
}

public sealed record SetDisplayMode(ushort RefreshHz, bool? Overdrive = null) : HwRequest<DisplayModeInfo>
{
    public override HwOperation Operation => HwOperation.SetDisplayMode;

    public override JsonObject BuildParams()
    {
        var o = new JsonObject { ["refresh_hz"] = RefreshHz };
        if (Overdrive is { } od) o["overdrive"] = od;
        return o;
    }
}

public sealed record SetKeyboardBacklight(byte Level) : HwRequest<KeyboardBacklightResult>
{
    public override HwOperation Operation => HwOperation.SetKeyboardBacklight;

    public override JsonObject BuildParams() => new() { ["level"] = Level };
}

public sealed record GetAutoPolicy : HwRequest<AutoPolicyInfo>
{
    public override HwOperation Operation => HwOperation.GetAutoPolicy;
}

public sealed record SetAutoPolicy(AutoPolicy Policy) : HwRequest<AutoPolicyInfo>
{
    public override HwOperation Operation => HwOperation.SetAutoPolicy;

    public override JsonObject BuildParams()
    {
        static JsonObject T(AutoTarget t) => new() { ["profile"] = P.Enum(t.Profile), ["gpu"] = P.Enum(t.Gpu) };
        return new JsonObject { ["on_battery"] = T(Policy.OnBattery), ["on_ac"] = T(Policy.OnAc) };
    }
}
