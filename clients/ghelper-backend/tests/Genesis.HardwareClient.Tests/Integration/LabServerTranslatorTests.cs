using Genesis.HardwareClient.Acpi;
using Genesis.HardwareClient.Protocol;
using Genesis.HardwareClient.Tests.Support;
using Genesis.HardwareClient.Tests.Unit;
using static Genesis.HardwareClient.Acpi.AsusDeviceIds;

namespace Genesis.HardwareClient.Tests.Integration;

/// <summary>
/// El traductor tal como lo usaría AsusACPI del fork, contra el servidor real.
/// </summary>
[Trait("Categoria", "Integracion")]
public sealed class LabServerTranslatorTests
{
    [Fact]
    public async Task Un_device_id_desconocido_nunca_llega_al_servidor()
    {
        await using var server = await LabServer.StartAsync();
        var counting = new CountingTransport(server.Transport());
        await using var c = new GenesisHwClient(counting);
        var tr = new AsusAcpiTranslator(c);

        // Canal genérico de G-Helper (TestACPI, ScanRange, UniversalControl, búferes RGB…).
        Assert.Equal(0, tr.Devs(0xDEADBEEF, 1));
        Assert.Equal(0, tr.Devs(UniversalControl, 0x6C)); // «dormir»
        Assert.Equal(0, tr.Devs(GPU_POWER, 25));
        Assert.Equal(0, tr.Devs(PPT_TEMP9E, 97));
        Assert.Equal(0, tr.DevsBuffer(TUF_KB, new byte[6]));
        for (uint id = 0x00120000; id < 0x00120010; id++)
        {
            Assert.Equal(0, tr.Dsts(id)); // un trozo del barrido ScanRange
        }

        Assert.Equal(new byte[16], tr.Call(MethodWdog, AsusAcpiTranslator.Args(PerformanceMode, 1), 16));

        Assert.Equal(0, counting.Connections);
        Assert.Equal(0, counting.BytesWritten);
        Assert.Equal(0, tr.ForwardedCount);
        Assert.Equal(22, tr.RejectedCount);

        // Control: una llamada admitida sí viaja por el mismo transporte.
        Assert.True(tr.Dsts(Temp_CPU) > PresenceBit);
        Assert.Equal(1, counting.Connections);
        Assert.True(counting.BytesWritten > 0);

        // Y el servidor no registró ninguna denegación (no le llegó nada raro).
        await Task.Delay(100);
        Assert.DoesNotContain("\"outcome\":\"unknown_op\"", server.Stderr, StringComparison.Ordinal);
        Assert.DoesNotContain("\"outcome\":\"malformed\"", server.Stderr, StringComparison.Ordinal);
    }

    [Fact]
    public async Task Flujo_de_G_Helper_modo_curva_ppt_carga_gpu_y_teclado()
    {
        await using var server = await LabServer.StartAsync();
        await using var c = new GenesisHwClient(server.Transport());
        var tr = new AsusAcpiTranslator(c);

        // Lecturas iniciales que hace G-Helper para decidir qué mostrar.
        Assert.Equal(PresenceBit | 0, tr.Dsts(PerformanceMode)); // balanced
        Assert.Equal(PresenceBit | 1, tr.Dsts(GPUEcoROG)); // el simulador arranca en Eco
        Assert.Equal(PresenceBit | 1, tr.Dsts(GPUMuxROG)); // híbrido
        Assert.Equal(PresenceBit | 55, tr.Dsts(Temp_CPU));
        Assert.Equal(0, tr.Dsts(Temp_GPU)); // dGPU apagada: sin lectura
        Assert.True(tr.Dsts(CPU_Fan) >= PresenceBit);
        Assert.True(tr.Dsts(Mid_Fan) >= PresenceBit); // tres ventiladores
        Assert.Equal(PresenceBit | 0, tr.Dsts(PPT_APUA3)); // existe, de fábrica
        Assert.Equal(PresenceBit | 0, tr.Dsts(ChargerMode)); // simulador: con batería

        // Modo Turbo → SetPowerProfile(turbo).
        Assert.Equal(1, tr.Devs(PerformanceMode, 1));
        Assert.Equal(ProfileId.Turbo, tr.ActiveProfile);
        Assert.Equal(ProfileId.Turbo, (await c.GetPowerProfileAsync()).Profile);
        Assert.Equal(PresenceBit | 1, tr.Dsts(PerformanceMode));

        // PPT sin curva → precondition_failed → G-Helper ve 0.
        Assert.Equal(0, tr.Devs(PPT_APUA3, 60));
        Assert.Equal(HwErrorCode.PreconditionFailed, tr.LastResult!.Response!.Error!.Code);

        // Curva de 16 bytes → SetFanCurve(turbo, cpu, 8 puntos).
        Assert.Equal(1, tr.DevsBuffer(DevsCPUFanCurve, TranslatorTests.OwnerTurboCurve));
        Assert.Equal(TranslatorTests.OwnerTurboCurve, tr.DstsBuffer(DevsCPUFanCurve, 2)); // arg 2 = turbo en el firmware
        Assert.Equal(new byte[16], tr.DstsBuffer(DevsGPUFanCurve, 2)); // «factory»: v1 no da los puntos

        // Una curva peligrosa (0 % a 100 °C) la rechaza el servidor.
        var bad = (byte[])TranslatorTests.OwnerTurboCurve.Clone();
        bad[15] = 0;
        Assert.Equal(0, tr.DevsBuffer(DevsGPUFanCurve, bad));

        // PPT uno a uno, en el orden que respeta SPL ≤ sPPT ≤ fPPT.
        Assert.Equal(1, tr.Devs(PPT_APUC1, 80));
        Assert.Equal(1, tr.Devs(PPT_APUA0, 70));
        Assert.Equal(1, tr.Devs(PPT_APUA3, 60));
        // DSTS devuelve el valor efectivo: el simulador va con batería y recorta SPL a 35 W.
        Assert.Equal(PresenceBit | 35, tr.Dsts(PPT_APUA3));
        var limits = await c.GetPowerLimitsAsync(ProfileId.Turbo);
        Assert.Equal(70, limits.Configured[LimitKind.SpptW]);

        // Límite de carga.
        Assert.Equal(1, tr.Devs(BatteryLimit, 80));
        Assert.Equal(PresenceBit | 80, tr.Dsts(BatteryLimit));

        // GPU: Standard.
        Assert.Equal(1, tr.Devs(GPUEcoROG, 0));
        var t = Assert.IsType<GpuTransitionInfo>(tr.LastResult!.Response!.ResultAs<GpuTransitionInfo>());
        Assert.Equal(TransitionState.Pending, t.State);
        Assert.Equal(TransitionState.Done, (await c.WaitForTransitionAsync(t.TransitionId, TimeSpan.FromSeconds(10))).State);
        Assert.Equal(PresenceBit | 0, tr.Dsts(GPUEcoROG));

        // Teclado.
        Assert.Equal(1, tr.Devs(TUF_KB_BRIGHTNESS, 0x82));

        Assert.Equal(0, tr.RejectedCount);
    }

    [Fact]
    public async Task Limite_de_carga_70_y_nivel_de_teclado_4_fallan_en_el_servidor()
    {
        await using var server = await LabServer.StartAsync();
        await using var c = new GenesisHwClient(server.Transport());
        var tr = new AsusAcpiTranslator(c);

        Assert.Equal(0, tr.Devs(BatteryLimit, 70));
        Assert.Equal(AcpiDisposition.Forwarded, tr.LastResult!.Disposition);
        Assert.Equal(HwErrorCode.OutOfRange, tr.LastResult.Response!.Error!.Code);

        Assert.Equal(0, tr.Devs(TUF_KB_BRIGHTNESS, 0x84));
        Assert.Equal(HwErrorCode.OutOfRange, tr.LastResult!.Response!.Error!.Code);
    }

    [Fact]
    public async Task MUX_a_Ultimate_pide_reinicio()
    {
        await using var server = await LabServer.StartAsync();
        await using var c = new GenesisHwClient(server.Transport());
        var tr = new AsusAcpiTranslator(c);

        Assert.Equal(1, tr.Devs(GPUMuxROG, 0));
        var t = tr.LastResult!.Response!.ResultAs<GpuTransitionInfo>()!;
        Assert.Equal(TransitionState.AwaitingReboot, t.State);
        Assert.Equal(PresenceBit | 1, tr.Dsts(GPUMuxROG)); // el MUX físico no cambia hasta reiniciar
    }
}
