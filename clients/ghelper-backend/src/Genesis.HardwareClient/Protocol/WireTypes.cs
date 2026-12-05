using System.Text.Json.Serialization;

namespace Genesis.HardwareClient.Protocol;

// Enumeraciones del protocolo con sus nombres exactos en el cable. Los nombres
// salen de protocol.rs y de genesis-common (serde rename_all); se declaran
// uno a uno para que un cambio de nombre en C# no cambie el protocolo.

/// <summary>Perfil energético visible para el usuario (<c>ProfileId</c>).</summary>
[JsonConverter(typeof(JsonStringEnumConverter<ProfileId>))]
public enum ProfileId
{
    [JsonStringEnumMemberName("silent")] Silent,
    [JsonStringEnumMemberName("balanced")] Balanced,
    [JsonStringEnumMemberName("turbo")] Turbo,
    [JsonStringEnumMemberName("custom1")] Custom1,
    [JsonStringEnumMemberName("custom2")] Custom2,
}

/// <summary>Modo de GPU con la semántica de G-Helper (<c>GpuMode</c>).</summary>
[JsonConverter(typeof(JsonStringEnumConverter<GpuMode>))]
public enum GpuMode
{
    [JsonStringEnumMemberName("eco")] Eco,
    [JsonStringEnumMemberName("standard")] Standard,
    [JsonStringEnumMemberName("optimized")] Optimized,
    [JsonStringEnumMemberName("ultimate")] Ultimate,
}

/// <summary>Ventilador (<c>FanId</c>).</summary>
[JsonConverter(typeof(JsonStringEnumConverter<FanId>))]
public enum FanId
{
    [JsonStringEnumMemberName("cpu")] Cpu,
    [JsonStringEnumMemberName("gpu")] Gpu,
    [JsonStringEnumMemberName("mid")] Mid,
}

/// <summary>Modo térmico del firmware (<c>FirmwareMode</c>).</summary>
[JsonConverter(typeof(JsonStringEnumConverter<FirmwareMode>))]
public enum FirmwareMode
{
    [JsonStringEnumMemberName("silent")] Silent,
    [JsonStringEnumMemberName("balanced")] Balanced,
    [JsonStringEnumMemberName("turbo")] Turbo,
}

/// <summary>Posición del MUX (<c>MuxMode</c>).</summary>
[JsonConverter(typeof(JsonStringEnumConverter<MuxMode>))]
public enum MuxMode
{
    [JsonStringEnumMemberName("hybrid")] Hybrid,
    [JsonStringEnumMemberName("dgpu")] Dgpu,
}

/// <summary>Estado de una transición de GPU (<c>TransitionState</c>).</summary>
[JsonConverter(typeof(JsonStringEnumConverter<TransitionState>))]
public enum TransitionState
{
    [JsonStringEnumMemberName("pending")] Pending,
    [JsonStringEnumMemberName("done")] Done,
    [JsonStringEnumMemberName("failed")] Failed,
    [JsonStringEnumMemberName("awaiting_reboot")] AwaitingReboot,
}

/// <summary>Clase de dominio que fija el anfitrión (<c>Domain</c>).</summary>
[JsonConverter(typeof(JsonStringEnumConverter<Domain>))]
public enum Domain
{
    [JsonStringEnumMemberName("management")] Management,
    [JsonStringEnumMemberName("personal")] Personal,
    [JsonStringEnumMemberName("gaming")] Gaming,
    [JsonStringEnumMemberName("work")] Work,
    [JsonStringEnumMemberName("ai")] Ai,
    [JsonStringEnumMemberName("disposable")] Disposable,
    [JsonStringEnumMemberName("vault")] Vault,
}

/// <summary>Límite de potencia (<c>LimitKind</c>).</summary>
[JsonConverter(typeof(JsonStringEnumConverter<LimitKind>))]
public enum LimitKind
{
    /// <summary>Potencia sostenida del APU (SPL / PL1).</summary>
    [JsonStringEnumMemberName("spl_w")] SplW,
    /// <summary>Ráfaga lenta (sPPT).</summary>
    [JsonStringEnumMemberName("sppt_w")] SpptW,
    /// <summary>Ráfaga rápida (fPPT).</summary>
    [JsonStringEnumMemberName("fppt_w")] FpptW,
    /// <summary>Dynamic Boost de NVIDIA.</summary>
    [JsonStringEnumMemberName("nv_dynamic_boost_w")] NvDynamicBoostW,
    /// <summary>Objetivo de temperatura de la dGPU.</summary>
    [JsonStringEnumMemberName("nv_temp_target_c")] NvTempTargetC,
}

/// <summary>Estado de una respuesta.</summary>
[JsonConverter(typeof(JsonStringEnumConverter<ResponseStatus>))]
public enum ResponseStatus
{
    [JsonStringEnumMemberName("ok")] Ok,
    [JsonStringEnumMemberName("pending")] Pending,
    [JsonStringEnumMemberName("error")] Error,
}

/// <summary>Punto de una curva de ventilador.</summary>
public sealed record CurvePoint(byte TempC, byte DutyPct);

/// <summary>Destino de la política automática para una fuente de alimentación.</summary>
public sealed record AutoTarget(ProfileId Profile, GpuMode Gpu);

/// <summary>Política automática con cargador y con batería.</summary>
public sealed record AutoPolicy(AutoTarget OnBattery, AutoTarget OnAc);
