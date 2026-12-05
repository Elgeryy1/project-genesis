using System.Buffers.Binary;
using System.Reflection;
using Genesis.HardwareClient.Acpi;
using Genesis.HardwareClient.Protocol;
using Genesis.HardwareClient.Tests.Support;
using static Genesis.HardwareClient.Acpi.AsusDeviceIds;

namespace Genesis.HardwareClient.Tests.Unit;

/// <summary>Traductor DSTS/DEVS → genesis.hw/v1, sin servidor.</summary>
public sealed class TranslatorTests
{
    // Curva «turbo» de CPU que G-Helper tiene guardada en el equipo de referencia (validate.rs).
    internal static readonly byte[] OwnerTurboCurve =
        [30, 50, 60, 70, 76, 80, 90, 100, 17, 26, 34, 41, 52, 67, 81, 90];

    private static AcpiDecision Dsts(uint id, uint? arg = null) => AsusAcpiTranslator.Decide(MethodDsts, AsusAcpiTranslator.Args(id, arg));

    private static AcpiDecision Devs(uint id, uint value) => AsusAcpiTranslator.Decide(MethodDevs, AsusAcpiTranslator.Args(id, value));

    private static AcpiDecision DevsBuf(uint id, byte[] payload)
    {
        var a = new byte[4 + payload.Length];
        BinaryPrimitives.WriteUInt32LittleEndian(a, id);
        payload.CopyTo(a, 4);
        return AsusAcpiTranslator.Decide(MethodDevs, a);
    }

    private static HwRequest Build(AcpiDecision d, ProfileId active = ProfileId.Custom2) =>
        AsusAcpiTranslator.BuildRequest(Assert.IsType<AcpiAccepted>(d), active);

    // ---------------------------------------------------------------- lista cerrada

    [Theory]
    [InlineData(0xDEADBEEFu)]
    [InlineData(0x00000000u)]
    [InlineData(0x001600FFu)] // final del barrido ScanRange
    [InlineData(UniversalControl)]
    [InlineData(TUF_KB)]
    [InlineData(GPU_POWER)]
    [InlineData(PPT_TEMP9E)]
    [InlineData(APU_MEM)]
    [InlineData(BootSound)]
    public void Ids_fuera_de_la_lista_se_rechazan_en_ambos_sentidos(uint id)
    {
        Assert.IsType<AcpiRejected>(Dsts(id));
        Assert.IsType<AcpiRejected>(Devs(id, 1));
        Assert.IsType<AcpiRejected>(DevsBuf(id, new byte[16]));
    }

    [Fact]
    public void Todos_los_ids_conocidos_no_traducidos_se_rechazan()
    {
        foreach (var id in TranslationTable.KnownRejected.Keys)
        {
            var d = Assert.IsType<AcpiRejected>(Devs(id, 1));
            Assert.Equal(id, d.DeviceId);
            Assert.Contains(TranslationTable.KnownRejected[id].Name, d.Reason, StringComparison.Ordinal);
        }
    }

    [Fact]
    public void Cada_constante_de_la_tabla_esta_clasificada_una_sola_vez()
    {
        var ids = typeof(AsusDeviceIds).GetFields(BindingFlags.Public | BindingFlags.Static)
            .Where(f => f.IsLiteral && f.FieldType == typeof(uint) && !f.Name.StartsWith("Method", StringComparison.Ordinal))
            .Select(f => (uint)f.GetRawConstantValue()!)
            .ToList();
        Assert.Equal(ids.Count, ids.Distinct().Count());
        Assert.Empty(TranslationTable.Allowed.Keys.Intersect(TranslationTable.KnownRejected.Keys));
        Assert.All(ids, id => Assert.True(
            TranslationTable.Allowed.ContainsKey(id) || TranslationTable.KnownRejected.ContainsKey(id), $"0x{id:X8} sin clasificar"));
        Assert.Equal(ids.Count, TranslationTable.Allowed.Count + TranslationTable.KnownRejected.Count);
        Assert.Equal(19, TranslationTable.Allowed.Count);
    }

    [Theory]
    [InlineData(MethodWdog)]
    [InlineData(0x12345678u)]
    public void Solo_se_admiten_DSTS_y_DEVS(uint method)
    {
        var d = Assert.IsType<AcpiRejected>(AsusAcpiTranslator.Decide(method, AsusAcpiTranslator.Args(PerformanceMode, 1)));
        Assert.Null(d.DeviceId);
    }

    [Fact]
    public void INIT_se_contesta_localmente()
    {
        var d = Assert.IsType<AcpiLocal>(AsusAcpiTranslator.Decide(MethodInit, new byte[8]));
        Assert.Equal(1, d.Value);
    }

    [Fact]
    public void Argumentos_mal_formados_se_rechazan()
    {
        Assert.IsType<AcpiRejected>(AsusAcpiTranslator.Decide(MethodDsts, new byte[3]));
        Assert.IsType<AcpiRejected>(DevsBuf(PerformanceMode, new byte[2]));
        Assert.IsType<AcpiRejected>(DevsBuf(DevsCPUFanCurve, new byte[15]));
        Assert.IsType<AcpiRejected>(DevsBuf(DevsCPUFanCurve, new byte[17]));
        Assert.IsType<AcpiRejected>(AsusAcpiTranslator.Decide(MethodDsts, new byte[12]));
    }

    [Theory]
    [InlineData(Temp_CPU)]
    [InlineData(Temp_GPU)]
    [InlineData(CPU_Fan)]
    [InlineData(Mid_Fan)]
    [InlineData(ChargerMode)]
    public void Las_lecturas_no_se_pueden_escribir(uint id)
    {
        Assert.IsType<AcpiAccepted>(Dsts(id));
        Assert.Contains("solo lectura", Assert.IsType<AcpiRejected>(Devs(id, 1)).Reason, StringComparison.Ordinal);
    }

    [Fact]
    public void El_brillo_de_teclado_no_se_lee()
    {
        Assert.Contains("solo escritura", Assert.IsType<AcpiRejected>(Dsts(TUF_KB_BRIGHTNESS)).Reason, StringComparison.Ordinal);
    }

    [Theory]
    [InlineData(PerformanceMode, 3u)]
    [InlineData(PerformanceMode, 4u)]
    [InlineData(GPUEcoROG, 2u)]
    [InlineData(GPUMuxROG, 0x101u)]
    [InlineData(BatteryLimit, 101u)]
    [InlineData(PPT_APUA3, 0x10000u)]
    [InlineData(TUF_KB_BRIGHTNESS, 2u)]
    [InlineData(TUF_KB_BRIGHTNESS, 0x182u)]
    public void Valores_fuera_de_su_codificacion_se_rechazan(uint id, uint value) =>
        Assert.IsType<AcpiRejected>(Devs(id, value));

    // ---------------------------------------------------------------- traducciones

    [Theory]
    [InlineData(0u, ProfileId.Balanced)]
    [InlineData(1u, ProfileId.Turbo)]
    [InlineData(2u, ProfileId.Silent)]
    public void Modo_de_rendimiento_a_SetPowerProfile(uint mode, ProfileId profile) =>
        Assert.Equal(new SetPowerProfile(profile), Build(Devs(PerformanceMode, mode)));

    [Fact]
    public void Eco_Standard_y_MUX_a_RequestGpuTransition()
    {
        Assert.Equal(new RequestGpuTransition(GpuMode.Eco), Build(Devs(GPUEcoROG, 1)));
        Assert.Equal(new RequestGpuTransition(GpuMode.Standard), Build(Devs(GPUEcoROG, 0)));
        Assert.Equal(new RequestGpuTransition(GpuMode.Ultimate), Build(Devs(GPUMuxROG, 0)));
        Assert.Equal(new RequestGpuTransition(GpuMode.Standard), Build(Devs(GPUMuxROG, 1)));
        Assert.Equal(new GetGpuState(), Build(Dsts(GPUEcoROG)));
        Assert.Equal(new GetGpuState(), Build(Dsts(GPUMuxROG)));
    }

    [Fact]
    public void Limite_de_carga_a_SetChargeLimit()
    {
        Assert.Equal(new SetChargeLimit(80), Build(Devs(BatteryLimit, 80)));
        // 70 se envía: lo rechaza el servidor con out_of_range (la regla 60/80/100 es del perfil del modelo).
        Assert.Equal(new SetChargeLimit(70), Build(Devs(BatteryLimit, 70)));
    }

    [Theory]
    [InlineData(PPT_APUA3, LimitKind.SplW)]
    [InlineData(PPT_APUA0, LimitKind.SpptW)]
    [InlineData(PPT_APUC1, LimitKind.FpptW)]
    [InlineData(PPT_GPUC0, LimitKind.NvDynamicBoostW)]
    [InlineData(PPT_GPUC2, LimitKind.NvTempTargetC)]
    public void PPT_a_SetPowerLimits_del_perfil_activo(uint id, LimitKind kind)
    {
        Assert.Equal(SetPowerLimits.Single(ProfileId.Custom2, kind, 45), Build(Devs(id, 45), ProfileId.Custom2));
        Assert.Equal(new GetPowerLimits(ProfileId.Turbo), Build(Dsts(id), ProfileId.Turbo));
        Assert.True(AsusAcpiTranslator.NeedsActiveProfile((AcpiAccepted)Devs(id, 45)));
    }

    [Theory]
    [InlineData(DevsCPUFanCurve, FanId.Cpu)]
    [InlineData(DevsGPUFanCurve, FanId.Gpu)]
    [InlineData(DevsMidFanCurve, FanId.Mid)]
    public void Curva_de_16_bytes_a_8_puntos_de_SetFanCurve(uint id, FanId fan)
    {
        var req = Assert.IsType<SetFanCurve>(Build(DevsBuf(id, OwnerTurboCurve), ProfileId.Turbo));
        Assert.Equal(ProfileId.Turbo, req.Profile);
        Assert.Equal(fan, req.Fan);
        Assert.Equal(
            [new(30, 17), new(50, 26), new(60, 34), new(70, 41), new(76, 52), new(80, 67), new(90, 81), new(100, 90)],
            req.Points);
    }

    [Theory]
    [InlineData(0u, ProfileId.Balanced)]
    [InlineData(1u, ProfileId.Silent)]
    [InlineData(2u, ProfileId.Turbo)]
    public void Lectura_de_curva_con_modo_del_firmware(uint mode, ProfileId profile)
    {
        Assert.Equal(new GetFanCurves(profile), Build(Dsts(DevsGPUFanCurve, mode)));
        Assert.False(AsusAcpiTranslator.NeedsActiveProfile((AcpiAccepted)Dsts(DevsGPUFanCurve, mode)));
        Assert.IsType<AcpiRejected>(Dsts(DevsGPUFanCurve, 7));
    }

    [Fact]
    public void Brillo_de_teclado_quita_el_bit_0x80()
    {
        Assert.Equal(new SetKeyboardBacklight(0), Build(Devs(TUF_KB_BRIGHTNESS, 0x80)));
        Assert.Equal(new SetKeyboardBacklight(3), Build(Devs(TUF_KB_BRIGHTNESS, 0x83)));
    }

    [Fact]
    public void Lecturas_de_telemetria()
    {
        Assert.Equal(new GetFanTelemetry(), Build(Dsts(CPU_Fan)));
        Assert.Equal(new GetFanTelemetry(), Build(Dsts(Mid_Fan)));
        Assert.Equal(new GetTemperatures(), Build(Dsts(Temp_CPU)));
        Assert.Equal(new GetTemperatures(), Build(Dsts(Temp_GPU)));
        Assert.Equal(new GetBatteryStatus(), Build(Dsts(ChargerMode)));
        Assert.Equal(new GetPowerProfile(), Build(Dsts(PerformanceMode)));
    }

    // ---------------------------------------------------------------- ejecución con servidor guionizado

    [Fact]
    public async Task Una_llamada_rechazada_no_abre_conexion_ni_envia_nada()
    {
        var t = new ScriptedTransport((r, _) => ScriptedReply.Ok(r.Id, "{}"));
        await using var c = new GenesisHwClient(t);
        var tr = new AsusAcpiTranslator(c);
        var seen = new List<AcpiRejected>();
        tr.Rejected += (_, e) => seen.Add(e);

        Assert.Equal(0, tr.Devs(UniversalControl, 0x88));
        Assert.Equal(0, tr.Dsts(0xDEADBEEF));
        Assert.Equal(new byte[16], tr.DstsBuffer(TUF_KB, 0));
        Assert.Equal(new byte[16], tr.Call(MethodWdog, AsusAcpiTranslator.Args(PerformanceMode), 16));

        Assert.Equal(0, t.Connections);
        Assert.Empty(t.Requests);
        Assert.Equal(4, tr.RejectedCount);
        Assert.Equal(0, tr.ForwardedCount);
        Assert.Equal(4, seen.Count);
    }

    [Fact]
    public async Task Codificacion_de_firmware_en_las_respuestas()
    {
        var t = new ScriptedTransport((r, _) => r.Op switch
        {
            "GetTemperatures" => ScriptedReply.Ok(r.Id, """{"cpu_c":55.4,"gpu_c":null}"""),
            "GetFanTelemetry" => ScriptedReply.Ok(r.Id, """{"fans":[{"fan":"cpu","rpm":1500},{"fan":"gpu","rpm":0}]}"""),
            "GetGpuState" => ScriptedReply.Ok(r.Id, """{"mode":"eco","dgpu_powered":false,"mux":"hybrid","leased_to":null,"pending_transition":null,"ultimate_requested":false}"""),
            "GetPowerProfile" => ScriptedReply.Ok(r.Id, """{"profile":"custom2","firmware_mode":"turbo","thermal_watchdog_tripped":false}"""),
            "SetChargeLimit" => ScriptedReply.Err(r.Id, "out_of_range"),
            _ => ScriptedReply.Ok(r.Id, "{}"),
        });
        await using var c = new GenesisHwClient(t);
        var tr = new AsusAcpiTranslator(c);

        Assert.Equal(PresenceBit | 55, tr.Dsts(Temp_CPU));
        Assert.Equal(0, tr.Dsts(Temp_GPU)); // sin lectura → «no soportado»
        Assert.Equal(PresenceBit | 15, tr.Dsts(CPU_Fan)); // 1500 rpm en unidades de 100
        Assert.Equal(0, tr.Dsts(Mid_Fan)); // el servidor no informa de él
        Assert.Equal(PresenceBit | 1, tr.Dsts(GPUEcoROG)); // Eco = dGPU apagada
        Assert.Equal(PresenceBit | 1, tr.Dsts(GPUMuxROG)); // híbrido
        Assert.Equal(PresenceBit | 1, tr.Dsts(PerformanceMode)); // turbo
        Assert.Equal(ProfileId.Custom2, tr.ActiveProfile);
        Assert.Equal(0, tr.Devs(BatteryLimit, 70));
        Assert.Equal(HwErrorCode.OutOfRange, tr.LastResult!.Response!.Error!.Code);
    }
}
