namespace Genesis.HardwareClient.Protocol;

/// <summary>Las 21 operaciones de <c>genesis.hw/v1</c>, en el orden de la especificación.</summary>
public enum HwOperation
{
    GetCapabilities,
    GetPowerProfile,
    SetPowerProfile,
    GetGpuState,
    RequestGpuTransition,
    GetTransition,
    GetBatteryStatus,
    SetChargeLimit,
    GetFanTelemetry,
    GetFanCurves,
    SetFanCurve,
    ResetFanCurves,
    GetTemperatures,
    GetPowerConsumption,
    GetPowerLimits,
    SetPowerLimits,
    GetDisplayMode,
    SetDisplayMode,
    SetKeyboardBacklight,
    GetAutoPolicy,
    SetAutoPolicy,
}

/// <summary>Clase de operación: decide idempotencia y cubo de limitación en el servidor.</summary>
public enum OpClass
{
    /// <summary>Lectura (R): no se guarda en la caché de idempotencia.</summary>
    Read,
    /// <summary>Escritura (W).</summary>
    Write,
    /// <summary>Transición de GPU (G).</summary>
    Gpu,
}

public static class HwOperations
{
    /// <summary>Todas las operaciones, en el orden de <c>OPERATION_NAMES</c>.</summary>
    public static IReadOnlyList<HwOperation> All { get; } = Enum.GetValues<HwOperation>();

    /// <summary>
    /// Nombre en el cable. Coincide con el nombre del miembro, pero se fija aquí
    /// para que una refactorización en C# no cambie el protocolo.
    /// </summary>
    public static string WireName(this HwOperation op) => op switch
    {
        HwOperation.GetCapabilities => "GetCapabilities",
        HwOperation.GetPowerProfile => "GetPowerProfile",
        HwOperation.SetPowerProfile => "SetPowerProfile",
        HwOperation.GetGpuState => "GetGpuState",
        HwOperation.RequestGpuTransition => "RequestGpuTransition",
        HwOperation.GetTransition => "GetTransition",
        HwOperation.GetBatteryStatus => "GetBatteryStatus",
        HwOperation.SetChargeLimit => "SetChargeLimit",
        HwOperation.GetFanTelemetry => "GetFanTelemetry",
        HwOperation.GetFanCurves => "GetFanCurves",
        HwOperation.SetFanCurve => "SetFanCurve",
        HwOperation.ResetFanCurves => "ResetFanCurves",
        HwOperation.GetTemperatures => "GetTemperatures",
        HwOperation.GetPowerConsumption => "GetPowerConsumption",
        HwOperation.GetPowerLimits => "GetPowerLimits",
        HwOperation.SetPowerLimits => "SetPowerLimits",
        HwOperation.GetDisplayMode => "GetDisplayMode",
        HwOperation.SetDisplayMode => "SetDisplayMode",
        HwOperation.SetKeyboardBacklight => "SetKeyboardBacklight",
        HwOperation.GetAutoPolicy => "GetAutoPolicy",
        HwOperation.SetAutoPolicy => "SetAutoPolicy",
        _ => throw new ArgumentOutOfRangeException(nameof(op), op, "operación desconocida"),
    };

    /// <summary>Misma clasificación que <c>Operation::class</c> en protocol.rs.</summary>
    public static OpClass Class(this HwOperation op) => op switch
    {
        HwOperation.RequestGpuTransition => OpClass.Gpu,
        HwOperation.SetPowerProfile or HwOperation.SetChargeLimit or HwOperation.SetFanCurve
            or HwOperation.ResetFanCurves or HwOperation.SetPowerLimits or HwOperation.SetDisplayMode
            or HwOperation.SetKeyboardBacklight or HwOperation.SetAutoPolicy => OpClass.Write,
        _ => OpClass.Read,
    };
}
