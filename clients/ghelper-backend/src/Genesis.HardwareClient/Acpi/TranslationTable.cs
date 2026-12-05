using System.Collections.Frozen;
using System.Text;
using Genesis.HardwareClient.Protocol;
using static Genesis.HardwareClient.Acpi.AsusDeviceIds;

namespace Genesis.HardwareClient.Acpi;

/// <summary>Qué hace el traductor con un device ID admitido.</summary>
public enum RuleKind
{
    PerformanceMode,
    GpuEco,
    GpuMux,
    BatteryLimit,
    ChargerMode,
    FanSpeed,
    FanCurve,
    CpuTemperature,
    GpuTemperature,
    PowerLimit,
    KeyboardBrightness,
}

/// <summary>Regla de la lista cerrada.</summary>
/// <param name="Id">Device ID ASUS WMI.</param>
/// <param name="Name">Constante de G-Helper.</param>
/// <param name="Kind">Traducción.</param>
/// <param name="ReadOperation">Operación para DSTS, o null si no se admite leer.</param>
/// <param name="WriteOperation">Operación para DEVS, o null si no se admite escribir.</param>
/// <param name="Fan">Ventilador, si aplica.</param>
/// <param name="Limit">Límite, si aplica.</param>
/// <param name="Encoding">Cómo se codifica el valor (lado G-Helper).</param>
/// <param name="Note">Advertencias y etiqueta de evidencia.</param>
public sealed record DeviceRule(
    uint Id,
    string Name,
    RuleKind Kind,
    HwOperation? ReadOperation,
    HwOperation? WriteOperation,
    FanId? Fan,
    LimitKind? Limit,
    string Encoding,
    string Note)
{
    public bool CanRead => ReadOperation is not null;

    public bool CanWrite => WriteOperation is not null;
}

/// <summary>Device ID conocido que se rechaza a propósito.</summary>
public sealed record RejectedDevice(uint Id, string Name, string Reason);

/// <summary>
/// Lista cerrada de device IDs que el backend virtualizado traduce (GH-25).
/// Todo lo que no esté en <see cref="Allowed"/> se rechaza en el invitado y no
/// llega al servicio. <see cref="KnownRejected"/> solo da un motivo legible
/// para los IDs de la tabla §1.3 que no se traducen.
/// </summary>
public static class TranslationTable
{
    private const HwOperation GetPP = HwOperation.GetPowerProfile;

    public static FrozenDictionary<uint, DeviceRule> Allowed { get; } = new DeviceRule[]
    {
        new(PerformanceMode, nameof(PerformanceMode), RuleKind.PerformanceMode, GetPP, HwOperation.SetPowerProfile, null, null,
            "0 Balanced, 1 Turbo, 2 Silent", "3 (FullSpeed, Vivo) y 4 (Manual) se rechazan. [DOC §1.3]"),
        new(GPUEcoROG, nameof(GPUEcoROG), RuleKind.GpuEco, HwOperation.GetGpuState, HwOperation.RequestGpuTransition, null, null,
            "1 Eco, 0 dGPU activa", "DEVS 1 → target eco; 0 → standard (pending hasta que aparece la dGPU). DSTS = !dgpu_powered. [DOC §1.3, §3]"),
        new(GPUMuxROG, nameof(GPUMuxROG), RuleKind.GpuMux, HwOperation.GetGpuState, HwOperation.RequestGpuTransition, null, null,
            "0 Ultimate, 1 híbrido", "DEVS 0 → target ultimate (awaiting_reboot, perfil Consola). DEVS 1 → standard [INF: v1 no tiene «volver a híbrido»]."),
        new(BatteryLimit, nameof(BatteryLimit), RuleKind.BatteryLimit, HwOperation.GetBatteryStatus, HwOperation.SetChargeLimit, null, null,
            "porcentaje", "El servidor solo admite 60/80/100. G-Helper escribe este ID también por WMI (DeviceSetWmi): el fork debe enrutar esa vía aquí. DSTS = charge_limit [INF]."),
        new(ChargerMode, nameof(ChargerMode), RuleKind.ChargerMode, HwOperation.GetBatteryStatus, null, null, null,
            "1 barril, 2 USB-C", "Solo lectura. v1 no distingue barril de USB-C: se devuelve 1 con cargador y 0 sin él [INF]."),
        new(CPU_Fan, nameof(CPU_Fan), RuleKind.FanSpeed, HwOperation.GetFanTelemetry, null, FanId.Cpu, null,
            "× 100 rpm", "Solo lectura. [DOC §1.3]"),
        new(GPU_Fan, nameof(GPU_Fan), RuleKind.FanSpeed, HwOperation.GetFanTelemetry, null, FanId.Gpu, null,
            "× 100 rpm", "Solo lectura. [DOC §1.3]"),
        new(Mid_Fan, nameof(Mid_Fan), RuleKind.FanSpeed, HwOperation.GetFanTelemetry, null, FanId.Mid, null,
            "× 100 rpm", "Solo lectura. Presente solo si GetCapabilities.fans incluye mid. [DOC §1.3]"),
        new(DevsCPUFanCurve, nameof(DevsCPUFanCurve), RuleKind.FanCurve, HwOperation.GetFanCurves, HwOperation.SetFanCurve, FanId.Cpu, null,
            "16 bytes: 8 °C + 8 %", "DEVS → SetFanCurve del perfil activo. DSTS con arg de modo → GetFanCurves [INF: arg 0 balanced, 1 silent, 2 turbo]."),
        new(DevsGPUFanCurve, nameof(DevsGPUFanCurve), RuleKind.FanCurve, HwOperation.GetFanCurves, HwOperation.SetFanCurve, FanId.Gpu, null,
            "16 bytes: 8 °C + 8 %", "Igual que CPU."),
        new(DevsMidFanCurve, nameof(DevsMidFanCurve), RuleKind.FanCurve, HwOperation.GetFanCurves, HwOperation.SetFanCurve, FanId.Mid, null,
            "16 bytes: 8 °C + 8 %", "Igual que CPU."),
        new(Temp_CPU, nameof(Temp_CPU), RuleKind.CpuTemperature, HwOperation.GetTemperatures, null, null, null,
            "°C", "Solo lectura. [DOC §1.3]"),
        new(Temp_GPU, nameof(Temp_GPU), RuleKind.GpuTemperature, HwOperation.GetTemperatures, null, null, null,
            "°C", "⚠ NO CLARO: el kernel define 0x00120097 como DGPU_POWER_STATE. G-Helper solo lo usa si NVAPI falla. Se traduce a gpu_c (null → no soportado). [DOC ambos]"),
        new(PPT_APUA3, nameof(PPT_APUA3), RuleKind.PowerLimit, HwOperation.GetPowerLimits, HwOperation.SetPowerLimits, null, LimitKind.SplW,
            "W", "SPL/PL1 → spl_w del perfil activo. Exige curva propia (precondition_failed)."),
        new(PPT_APUA0, nameof(PPT_APUA0), RuleKind.PowerLimit, HwOperation.GetPowerLimits, HwOperation.SetPowerLimits, null, LimitKind.SpptW,
            "W", "sPPT → sppt_w. Exige curva propia."),
        new(PPT_APUC1, nameof(PPT_APUC1), RuleKind.PowerLimit, HwOperation.GetPowerLimits, HwOperation.SetPowerLimits, null, LimitKind.FpptW,
            "W", "fPPT → fppt_w. Exige curva propia."),
        new(PPT_GPUC0, nameof(PPT_GPUC0), RuleKind.PowerLimit, HwOperation.GetPowerLimits, HwOperation.SetPowerLimits, null, LimitKind.NvDynamicBoostW,
            "W", "Dynamic Boost → nv_dynamic_boost_w (5–15 en el GA403WP; G-Helper ofrece hasta 25)."),
        new(PPT_GPUC2, nameof(PPT_GPUC2), RuleKind.PowerLimit, HwOperation.GetPowerLimits, HwOperation.SetPowerLimits, null, LimitKind.NvTempTargetC,
            "°C", "Objetivo de temperatura NV → nv_temp_target_c (75–87)."),
        new(TUF_KB_BRIGHTNESS, nameof(TUF_KB_BRIGHTNESS), RuleKind.KeyboardBrightness, null, HwOperation.SetKeyboardBacklight, null, null,
            "0x80 | nivel", "Solo escritura. ⚠ En el GA403 G-Helper parece usar HID Aura (0x19B6) para el brillo [INF §2]: hará falta la costura HID."),
    }.ToFrozenDictionary(r => r.Id);

    public static FrozenDictionary<uint, RejectedDevice> KnownRejected { get; } = new RejectedDevice[]
    {
        new(VivoBookMode, nameof(VivoBookMode), "Vivobook, no ROG. El GA403WP usa PerformanceMode."),
        new(StatusMode, nameof(StatusMode), "Escritura de búfer opcional (status_mode) sin operación en v1."),
        new(PowerSavingMode, nameof(PowerSavingMode), "Definido y sin uso en G-Helper."),
        new(GPUEcoVivo, nameof(GPUEcoVivo), "Variante Vivo; el GA403WP usa GPUEcoROG."),
        new(GPUMuxVivo, nameof(GPUMuxVivo), "Variante Vivo; el GA403WP usa GPUMuxROG."),
        new(GPUXGConnected, nameof(GPUXGConnected), "XG Mobile: no aplica al G14 2025."),
        new(GPUXG, nameof(GPUXG), "XG Mobile: no aplica al G14 2025."),
        new(GPUDisplayConnect, nameof(GPUDisplayConnect), "Sin operación en v1; el panel es del compositor del anfitrión (ADR-0008)."),
        new(GPU_BASE, nameof(GPU_BASE), "TGP base: sin operación en v1 (nv_base_tgp solo en asus-armoury, sin entrada GA403WP)."),
        new(GPU_POWER, nameof(GPU_POWER), "TGP adicional: sin operación en v1 (nv_tgp solo en asus-armoury, sin entrada GA403WP)."),
        new(BatteryDischarge, nameof(BatteryDischarge), "NO CLARO: búfer (Int16/100 W) de formato no documentado. Usar GetPowerConsumption directamente."),
        new(DevsCPUFan, nameof(DevsCPUFan), "Rango mín./máx. en bruto (método alternativo): sin operación; las curvas van por SetFanCurve."),
        new(DevsGPUFan, nameof(DevsGPUFan), "Rango mín./máx. en bruto: sin operación."),
        new(DevsCPUFanFloor, nameof(DevsCPUFanFloor), "Suelo de ventilador: la cota la fija el perfil del anfitrión."),
        new(DevsGPUFanFloor, nameof(DevsGPUFanFloor), "Suelo de ventilador: la cota la fija el perfil del anfitrión."),
        new(DevsMidFanFloor, nameof(DevsMidFanFloor), "Suelo de ventilador: la cota la fija el perfil del anfitrión."),
        new(FanHysteresis, nameof(FanHysteresis), "Histéresis de ventilador: sin operación ni atributo en el kernel."),
        new(PPT_EDCA1, nameof(PPT_EDCA1), "EDC: definido y sin uso."),
        new(PPT_TDCA2, nameof(PPT_TDCA2), "TDC: definido y sin uso."),
        new(PPT_CPUB0, nameof(PPT_CPUB0), "PPT de CPU de equipos «todo AMD»; el GA403WP (NVIDIA) usa SPL/sPPT/fPPT."),
        new(PPT_CPUB1, nameof(PPT_CPUB1), "Plataforma (2022): definido y sin uso."),
        new(PPT_TOTAL9A, nameof(PPT_TOTAL9A), "Cross-load NVIDIA antiguo: sin operación ni atributo en el kernel."),
        new(PPT_GPUCPU9C, nameof(PPT_GPUCPU9C), "Dynamic Boost GPU→CPU: sin operación ni atributo en el kernel."),
        new(PPT_TEMP9E, nameof(PPT_TEMP9E), "Límite de temperatura de CPU: sin operación ni atributo en el kernel."),
        new(PPT_CROSS9F, nameof(PPT_CROSS9F), "Cross-loading: sin operación ni atributo en el kernel."),
        new(CORES_CPU, nameof(CORES_CPU), "Núcleos E/P: solo Intel."),
        new(CORES_MAX, nameof(CORES_MAX), "Núcleos E/P: solo Intel."),
        new(CORES_MIN, nameof(CORES_MIN), "Núcleos E/P: solo Intel."),
        new(APU_MEM, nameof(APU_MEM), "Memoria del iGPU: la iGPU es del anfitrión."),
        new(VRAM_MEM, nameof(VRAM_MEM), "Opciones de VRAM: la iGPU es del anfitrión."),
        new(ScreenOverdrive, nameof(ScreenOverdrive), "SetDisplayMode exige refresh_hz; el overdrive solo no se expresa en v1. G-Helper trata el GA403 como OLED (sin overdrive)."),
        new(ScreenOverdriveSupport, nameof(ScreenOverdriveSupport), "Ver ScreenOverdrive; GetCapabilities.supports_overdrive da la respuesta."),
        new(ScreenMiniled1, nameof(ScreenMiniled1), "Mini-LED: el GA403WP es OLED."),
        new(ScreenMiniled2, nameof(ScreenMiniled2), "Mini-LED: el GA403WP es OLED."),
        new(ScreenFHD, nameof(ScreenFHD), "Modo FHD/UHD del panel: sin operación; el panel es del compositor."),
        new(ScreenHDRControl, nameof(ScreenHDRControl), "HDR: no existe en el kernel; lo gestiona el compositor."),
        new(ScreenOptimalBrightness, nameof(ScreenOptimalBrightness), "Brillo óptimo: sin operación en v1."),
        new(ScreenInit, nameof(ScreenInit), "Sin uso en G-Helper."),
        new(ScreenPadToggle, nameof(ScreenPadToggle), "ScreenPad: no existe en el GA403WP."),
        new(ScreenPadBrightness, nameof(ScreenPadBrightness), "ScreenPad: no existe en el GA403WP."),
        new(KBD_BACKLIGHT_OOBE, nameof(KBD_BACKLIGHT_OOBE), "OOBE Vivo/Zen."),
        new(TUF_KB, nameof(TUF_KB), "Búfer RGB TUF en bruto: canal genérico, prohibido (GH-25)."),
        new(TUF_KB2, nameof(TUF_KB2), "Búfer RGB TUF en bruto: canal genérico, prohibido (GH-25)."),
        new(TUF_KB_STATE, nameof(TUF_KB_STATE), "Máscaras de energía del teclado TUF: sin operación."),
        new(MicMuteLed, nameof(MicMuteLed), "LED del anfitrión; llegará con eventos (API v1.1)."),
        new(SoundMuteLed, nameof(SoundMuteLed), "LED del anfitrión; llegará con eventos (API v1.1)."),
        new(SlateMode, nameof(SlateMode), "Modo tableta: no aplica."),
        new(TabletState, nameof(TabletState), "Modo tableta: no aplica."),
        new(TentState, nameof(TentState), "Modo tableta: no aplica."),
        new(FnLock, nameof(FnLock), "FnLock: teclas Fn como eventos (API v1.1)."),
        new(CameraShutter, nameof(CameraShutter), "Cámara del anfitrión: sin operación."),
        new(CameraLed, nameof(CameraLed), "Cámara del anfitrión: sin operación."),
        new(StatusLed, nameof(StatusLed), "LED de estado: sin operación ni atributo en el kernel."),
        new(BootSound, nameof(BootSound), "Ajuste de firmware: se gestiona en el anfitrión."),
        new(UniversalControl, nameof(UniversalControl), "Emula teclas (modo avión, dormir…): canal genérico, prohibido (GH-25)."),
    }.ToFrozenDictionary(r => r.Id);

    /// <summary>Motivo de rechazo de un device ID que no está en la lista cerrada.</summary>
    public static string RejectionReason(uint id) =>
        KnownRejected.TryGetValue(id, out var r)
            ? $"{r.Name} (0x{id:X8}): {r.Reason}"
            : $"0x{id:X8}: fuera de la lista cerrada del backend virtualizado (GH-25)";

    /// <summary>Matriz en Markdown (la misma que el README; una prueba lo comprueba).</summary>
    public static string ToMarkdown()
    {
        var sb = new StringBuilder();
        sb.AppendLine("| Device ID | Constante | DSTS (lectura) | DEVS (escritura) | Codificación | Notas |");
        sb.AppendLine("|---|---|---|---|---|---|");
        foreach (var r in Allowed.Values.OrderBy(r => r.Id))
        {
            var target = r.Fan is { } f ? $" `{Wire.Name(f)}`" : r.Limit is { } l ? $" `{Wire.Name(l)}`" : string.Empty;
            sb.AppendLine($"| `0x{r.Id:X8}` | `{r.Name}` | {Op(r.ReadOperation)}{(r.CanRead ? target : "")} | {Op(r.WriteOperation)}{(r.CanWrite ? target : "")} | {Cell(r.Encoding)} | {Cell(r.Note)} |");
        }

        return sb.ToString();

        static string Op(HwOperation? op) => op is { } o ? $"`{o.WireName()}`" : "rechazado";

        static string Cell(string text) => text.Replace("|", @"\|", StringComparison.Ordinal);
    }
}
