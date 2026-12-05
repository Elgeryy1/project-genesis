using Genesis.HardwareClient.Protocol;
using Genesis.HardwareClient.Tests.Support;

namespace Genesis.HardwareClient.Tests.Integration;

/// <summary>
/// Punta a punta contra el servidor de laboratorio real (genesis-hwmgr,
/// backend simulado, perfil GA403WP). Cada prueba arranca su propio proceso.
/// </summary>
[Trait("Categoria", "Integracion")]
public sealed class LabServerClientTests
{
    private static readonly CurvePoint[] TurboCurve =
    [
        new(30, 17), new(49, 22), new(59, 35), new(66, 50), new(71, 60), new(80, 75), new(90, 85), new(100, 90),
    ];

    [Fact]
    public async Task GetCapabilities_del_GA403WP()
    {
        await using var server = await LabServer.StartAsync();
        await using var c = new GenesisHwClient(server.Transport());

        var caps = await c.GetCapabilitiesAsync();

        Assert.Equal("genesis.hw/v1", caps.Api);
        Assert.Equal("GA403WP", caps.Model);
        Assert.Equal(21, caps.Operations.Count); // dominio personal: todas
        Assert.All(HwOperations.All, op => Assert.True(caps.Allows(op), op.WireName()));
        Assert.Equal([FanId.Cpu, FanId.Gpu, FanId.Mid], caps.Fans);
        Assert.Equal(8, caps.FanCurve.Points);
        Assert.True(caps.PptRequiresFanCurve);
        Assert.Equal([60, 80, 100], caps.ChargeLimit.Allowed);
        Assert.Equal(new RangeInfo(5, 15), caps.PowerLimits[LimitKind.NvDynamicBoostW]);
        Assert.Equal(new RangeInfo(15, 35), caps.PowerLimitsBattery[LimitKind.SplW]);
        Assert.Equal(4, caps.KeyboardBacklightLevels);
        Assert.True(caps.Gpu is { HasDgpu: true, HasMux: true, UltimateRequiresReboot: true });
        Assert.Equal(ProfileId.Custom2, caps.Profiles[^1]);
    }

    [Fact]
    public async Task SetChargeLimit_80_aceptado_y_70_fuera_de_rango()
    {
        await using var server = await LabServer.StartAsync();
        await using var c = new GenesisHwClient(server.Transport());

        Assert.Equal((byte)80, (await c.SetChargeLimitAsync(80)).Percent);
        Assert.Equal((byte)80, (await c.GetBatteryStatusAsync()).ChargeLimit);

        var r = await c.SendAsync(new SetChargeLimit(70));
        Assert.Equal(ResponseStatus.Error, r.Status);
        Assert.Equal(HwErrorCode.OutOfRange, r.Error!.Code);
        Assert.Equal("percent", r.Error.Field);
        Assert.Equal(1, r.Attempts); // definitivo: no se reintenta
        Assert.Equal((byte)80, (await c.GetBatteryStatusAsync()).ChargeLimit);
    }

    [Fact]
    public async Task Limites_de_potencia_exigen_curva_y_luego_se_aceptan()
    {
        await using var server = await LabServer.StartAsync();
        await using var c = new GenesisHwClient(server.Transport());

        var pre = await c.SendAsync(new SetPowerLimits(ProfileId.Custom2, splW: 60));
        Assert.Equal(HwErrorCode.PreconditionFailed, pre.Error!.Code);
        Assert.Equal("profile", pre.Error.Field);

        // Dynamic Boost no es del APU: no necesita curva. 25 W (tope de G-Helper) no vale en este modelo.
        Assert.True((await c.SendAsync(new SetPowerLimits(ProfileId.Custom2, nvDynamicBoostW: 15))).IsSuccess);
        Assert.Equal(HwErrorCode.OutOfRange, (await c.SendAsync(new SetPowerLimits(ProfileId.Custom2, nvDynamicBoostW: 25))).Error!.Code);

        var curve = await c.SetFanCurveAsync(ProfileId.Custom2, FanId.Cpu, TurboCurve);
        Assert.Equal((ProfileId.Custom2, FanId.Cpu), (curve.Profile, curve.Fan));

        var ok = await c.SetPowerLimitsAsync(new SetPowerLimits(ProfileId.Custom2, splW: 60, spptW: 70, fpptW: 80));
        Assert.Equal(ProfileId.Custom2, ok.Profile);

        var limits = await c.GetPowerLimitsAsync(ProfileId.Custom2);
        Assert.Equal(60, limits.Configured[LimitKind.SplW]);
        Assert.Equal(80, limits.Configured[LimitKind.FpptW]);
        Assert.Equal(15, limits.Configured[LimitKind.NvDynamicBoostW]);

        var curves = await c.GetFanCurvesAsync(ProfileId.Custom2);
        Assert.Equal(TurboCurve, curves.Curves[FanId.Cpu].Points);
        Assert.True(curves.Curves[FanId.Gpu].IsFactory);

        // Orden tras fusionar: SPL 75 > sPPT 70.
        Assert.Equal(HwErrorCode.InvalidParams, (await c.SendAsync(new SetPowerLimits(ProfileId.Custom2, splW: 75))).Error!.Code);
    }

    [Fact]
    public async Task Transicion_a_standard_pending_y_luego_done()
    {
        await using var server = await LabServer.StartAsync();
        await using var c = new GenesisHwClient(server.Transport());

        Assert.False((await c.GetGpuStateAsync()).DgpuPowered); // el simulador arranca en Eco

        var r = await c.RequestGpuTransitionAsync(GpuMode.Standard);
        Assert.Equal(ResponseStatus.Pending, r.Status);
        Assert.Equal(TransitionState.Pending, r.Result!.State);
        Assert.Equal(GpuMode.Standard, r.Result.Target);
        Assert.Equal(Domain.Personal, r.Result.RequestedBy);

        var state = await c.GetGpuStateAsync();
        Assert.Equal(r.Result.TransitionId, state.PendingTransition);

        var done = await c.WaitForTransitionAsync(r.Result.TransitionId, TimeSpan.FromSeconds(10));
        Assert.Equal(TransitionState.Done, done.State);

        state = await c.GetGpuStateAsync();
        Assert.Equal(GpuMode.Standard, state.Mode);
        Assert.True(state.DgpuPowered);
        Assert.Null(state.PendingTransition);
    }

    [Fact]
    public async Task Repeticion_con_el_mismo_id_no_repite_el_efecto()
    {
        await using var server = await LabServer.StartAsync();
        await using var c = new GenesisHwClient(server.Transport());
        var id = OperationIds.NewId("replay");

        var a = await c.SendAsync(new SetChargeLimit(80), id);
        var b = await c.SendAsync(new SetChargeLimit(80), id);
        Assert.True(a.IsSuccess);
        Assert.Equal(a.Raw.RawJson, b.Raw.RawJson); // la misma respuesta, byte a byte

        // Mismo id con otros parámetros: conflicto, y el límite no cambia.
        var conflict = await c.SendAsync(new SetChargeLimit(60), id);
        Assert.Equal(HwErrorCode.IdempotencyConflict, conflict.Error!.Code);
        Assert.Equal((byte)80, (await c.GetBatteryStatusAsync()).ChargeLimit);

        // La auditoría del servidor registra una sola ejecución con ese id.
        await Task.Delay(100);
        Assert.Single(server.AuditLines("SetChargeLimit"), l => l.Contains(id, StringComparison.Ordinal) && l.Contains("\"outcome\":\"ok\"", StringComparison.Ordinal));
    }

    [Fact]
    public async Task Ultimate_queda_a_la_espera_de_reinicio_sin_escribir_el_MUX()
    {
        await using var server = await LabServer.StartAsync();
        await using var c = new GenesisHwClient(server.Transport());
        var r = await c.RequestGpuTransitionAsync(GpuMode.Ultimate);
        Assert.Equal(TransitionState.AwaitingReboot, r.Result!.State);
        var state = await c.GetGpuStateAsync();
        Assert.True(state.UltimateRequested);
        Assert.Equal(MuxMode.Hybrid, state.Mux);
    }
}
