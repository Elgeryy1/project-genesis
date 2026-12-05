namespace Genesis.HardwareClient.Acpi;

/// <summary>
/// Identificadores ASUS WMI que usa G-Helper, copiados de la tabla §1.3 de
/// <c>research/findings/ghelper-asus-linux.md</c> (verificada contra
/// <c>app/AsusACPI.cs</c> en el commit f4b1435 de seerge/g-helper). Los nombres
/// son los de las constantes de G-Helper para poder buscarlas; no se ha
/// copiado código de G-Helper.
/// </summary>
public static class AsusDeviceIds
{
    // Métodos (ASCII little-endian). §1.2.
    public const uint MethodDsts = 0x53545344; // "DSTS": leer estado
    public const uint MethodDevs = 0x53564544; // "DEVS": escribir estado
    public const uint MethodInit = 0x54494E49; // "INIT"
    public const uint MethodWdog = 0x474F4457; // "WDOG"

    /// <summary>Bit que pone el firmware en DSTS cuando el dispositivo existe.</summary>
    public const int PresenceBit = 0x10000;

    // Modos de rendimiento
    public const uint PerformanceMode = 0x00120075;
    public const uint VivoBookMode = 0x00110019;
    public const uint StatusMode = 0x00090031;
    public const uint PowerSavingMode = 0x00090032;

    // GPU
    public const uint GPUEcoROG = 0x00090020;
    public const uint GPUEcoVivo = 0x00090120;
    public const uint GPUMuxROG = 0x00090016;
    public const uint GPUMuxVivo = 0x00090026;
    public const uint GPUXGConnected = 0x00090018;
    public const uint GPUXG = 0x00090019;
    public const uint GPUDisplayConnect = 0x00090030;
    public const uint GPU_BASE = 0x00120099;
    public const uint GPU_POWER = 0x00120098;

    // Batería y carga
    public const uint BatteryLimit = 0x00120057;
    public const uint BatteryDischarge = 0x0012005A;
    public const uint ChargerMode = 0x0012006C;

    // Ventiladores
    public const uint CPU_Fan = 0x00110013;
    public const uint GPU_Fan = 0x00110014;
    public const uint Mid_Fan = 0x00110031;
    public const uint DevsCPUFan = 0x00110022;
    public const uint DevsGPUFan = 0x00110023;
    public const uint DevsCPUFanCurve = 0x00110024;
    public const uint DevsGPUFanCurve = 0x00110025;
    public const uint DevsMidFanCurve = 0x00110032;
    public const uint DevsCPUFanFloor = 0x00110026;
    public const uint DevsGPUFanFloor = 0x00110027;
    public const uint DevsMidFanFloor = 0x00110033;
    public const uint FanHysteresis = 0x00110034;

    // Temperaturas
    public const uint Temp_CPU = 0x00120094;
    public const uint Temp_GPU = 0x00120097;

    // Límites de potencia y GPU NVIDIA
    public const uint PPT_APUA0 = 0x001200A0; // sPPT
    public const uint PPT_EDCA1 = 0x001200A1;
    public const uint PPT_TDCA2 = 0x001200A2;
    public const uint PPT_APUA3 = 0x001200A3; // SPL
    public const uint PPT_CPUB0 = 0x001200B0;
    public const uint PPT_CPUB1 = 0x001200B1;
    public const uint PPT_TOTAL9A = 0x0012009A;
    public const uint PPT_GPUCPU9C = 0x0012009C;
    public const uint PPT_TEMP9E = 0x0012009E;
    public const uint PPT_CROSS9F = 0x0012009F;
    public const uint PPT_GPUC0 = 0x001200C0; // Dynamic Boost
    public const uint PPT_APUC1 = 0x001200C1; // fPPT
    public const uint PPT_GPUC2 = 0x001200C2; // objetivo de temperatura NV

    // CPU y memoria
    public const uint CORES_CPU = 0x001200D2;
    public const uint CORES_MAX = 0x001200D3;
    public const uint CORES_MIN = 0x001200D4;
    public const uint APU_MEM = 0x000600C1;
    public const uint VRAM_MEM = 0x000600C4;

    // Pantalla
    public const uint ScreenOverdrive = 0x00050019;
    public const uint ScreenOverdriveSupport = 0x00050020;
    public const uint ScreenMiniled1 = 0x0005001E;
    public const uint ScreenMiniled2 = 0x0005002E;
    public const uint ScreenFHD = 0x0005001C;
    public const uint ScreenHDRControl = 0x00050071;
    public const uint ScreenOptimalBrightness = 0x0005002A;
    public const uint ScreenInit = 0x00050011;
    public const uint ScreenPadToggle = 0x00050031;
    public const uint ScreenPadBrightness = 0x00050032;

    // Teclado, entrada, LED y otros
    public const uint TUF_KB_BRIGHTNESS = 0x00050021;
    public const uint KBD_BACKLIGHT_OOBE = 0x0005002F;
    public const uint TUF_KB = 0x00100056;
    public const uint TUF_KB2 = 0x0010005A;
    public const uint TUF_KB_STATE = 0x00100057;
    public const uint MicMuteLed = 0x00040017;
    public const uint SoundMuteLed = 0x0004001C;
    public const uint SlateMode = 0x00120063;
    public const uint TabletState = 0x00060077;
    public const uint TentState = 0x00060062;
    public const uint FnLock = 0x00100023;
    public const uint CameraShutter = 0x00060078;
    public const uint CameraLed = 0x00060079;
    public const uint StatusLed = 0x000600C2;
    public const uint BootSound = 0x00130022;
    public const uint UniversalControl = 0x00100021;
}
