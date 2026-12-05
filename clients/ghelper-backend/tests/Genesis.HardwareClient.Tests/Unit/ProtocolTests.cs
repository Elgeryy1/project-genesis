using System.Text;
using System.Text.Json.Nodes;
using Genesis.HardwareClient.Protocol;

namespace Genesis.HardwareClient.Tests.Unit;

public sealed class ProtocolTests
{
    // OPERATION_NAMES de protocol.rs, en el mismo orden.
    private static readonly string[] RustOperationNames =
    [
        "GetCapabilities", "GetPowerProfile", "SetPowerProfile", "GetGpuState", "RequestGpuTransition",
        "GetTransition", "GetBatteryStatus", "SetChargeLimit", "GetFanTelemetry", "GetFanCurves",
        "SetFanCurve", "ResetFanCurves", "GetTemperatures", "GetPowerConsumption", "GetPowerLimits",
        "SetPowerLimits", "GetDisplayMode", "SetDisplayMode", "SetKeyboardBacklight", "GetAutoPolicy",
        "SetAutoPolicy",
    ];

    // ErrorCode de protocol.rs con serde snake_case.
    private static readonly string[] RustErrorCodes =
    [
        "unsupported_version", "malformed", "invalid_id", "unknown_op", "unauthorized", "invalid_params",
        "out_of_range", "unsupported_on_model", "rate_limited", "busy", "not_available",
        "idempotency_conflict", "precondition_failed", "backend_failure", "internal",
    ];

    [Fact]
    public void Las_21_operaciones_coinciden_con_el_servidor()
    {
        Assert.Equal(21, HwOperations.All.Count);
        Assert.Equal(RustOperationNames, HwOperations.All.Select(o => o.WireName()));
    }

    [Fact]
    public void Clases_de_operacion_como_en_rust()
    {
        Assert.Equal(OpClass.Gpu, HwOperation.RequestGpuTransition.Class());
        var writes = HwOperations.All.Where(o => o.Class() == OpClass.Write).Select(o => o.WireName()).ToHashSet();
        Assert.Equal(
            new HashSet<string> { "SetPowerProfile", "SetChargeLimit", "SetFanCurve", "ResetFanCurves", "SetPowerLimits", "SetDisplayMode", "SetKeyboardBacklight", "SetAutoPolicy" },
            writes);
    }

    [Fact]
    public void Los_15_codigos_de_error_coinciden_con_el_servidor()
    {
        var all = Enum.GetValues<HwErrorCode>();
        Assert.Equal(15, all.Length);
        Assert.Equal(RustErrorCodes, all.Select(c => Wire.Name(c)));
        foreach (var name in RustErrorCodes)
        {
            Assert.True(Wire.TryParse<HwErrorCode>(name, out _), name);
        }
    }

    [Theory]
    [InlineData("req-01_A", true)]
    [InlineData("", false)]
    [InlineData("con espacio", false)]
    [InlineData("ñ", false)]
    [InlineData("a.b", false)]
    public void Identificadores_como_valid_op_id(string id, bool ok) => Assert.Equal(ok, OperationIds.IsValid(id));

    [Fact]
    public void Identificadores_largos()
    {
        Assert.True(OperationIds.IsValid(new string('x', 64)));
        Assert.False(OperationIds.IsValid(new string('x', 65)));
    }

    [Fact]
    public void Los_identificadores_generados_son_validos_y_unicos()
    {
        var ids = Enumerable.Range(0, 10_000).Select(_ => OperationIds.NewId()).ToList();
        Assert.All(ids, id => Assert.True(OperationIds.IsValid(id), id));
        Assert.Equal(ids.Count, ids.Distinct().Count());
        Assert.Throws<ArgumentException>(() => OperationIds.NewId("mal prefijo"));
    }

    [Fact]
    public void Nombres_de_enumerados_en_el_cable()
    {
        Assert.Equal("custom1", Wire.Name(ProfileId.Custom1));
        Assert.Equal("awaiting_reboot", Wire.Name(TransitionState.AwaitingReboot));
        Assert.Equal("nv_dynamic_boost_w", Wire.Name(LimitKind.NvDynamicBoostW));
        Assert.Equal("dgpu", Wire.Name(MuxMode.Dgpu));
        Assert.Equal("mid", Wire.Name(FanId.Mid));
    }

    private static JsonObject Req(HwRequest r, string id = "a1") =>
        JsonNode.Parse(Envelope.SerializeRequest(id, r))!.AsObject();

    [Fact]
    public void Sobre_de_peticion_sin_parametros_omite_params()
    {
        var o = Req(new GetCapabilities());
        Assert.Equal("genesis.hw/v1", (string?)o["v"]);
        Assert.Equal("a1", (string?)o["id"]);
        Assert.Equal("GetCapabilities", (string?)o["op"]);
        Assert.False(o.ContainsKey("params"));
        Assert.Equal(3, o.Count);
    }

    [Fact]
    public void Parametros_iguales_a_example_params_de_rust()
    {
        static string P(HwRequest r) => Req(r)["params"]!.ToJsonString();
        Assert.Equal("""{"profile":"turbo"}""", P(new SetPowerProfile(ProfileId.Turbo)));
        Assert.Equal("""{"target":"eco"}""", P(new RequestGpuTransition(GpuMode.Eco)));
        Assert.Equal("""{"transition_id":"gpu-1"}""", P(new GetTransition("gpu-1")));
        Assert.Equal("""{"percent":80}""", P(new SetChargeLimit(80)));
        Assert.Equal("""{"profile":"silent"}""", P(new GetFanCurves(ProfileId.Silent)));
        Assert.Equal("""{"profile":"silent","fan":"cpu","points":[]}""", P(new SetFanCurve(ProfileId.Silent, FanId.Cpu, [])));
        Assert.Equal("""{"profile":"custom1","spl_w":30}""", P(new SetPowerLimits(ProfileId.Custom1, splW: 30)));
        Assert.Equal("""{"refresh_hz":60}""", P(new SetDisplayMode(60)));
        Assert.Equal("""{"level":1}""", P(new SetKeyboardBacklight(1)));
        Assert.Equal(
            """{"on_battery":{"profile":"silent","gpu":"eco"},"on_ac":{"profile":"balanced","gpu":"standard"}}""",
            P(new SetAutoPolicy(new AutoPolicy(new AutoTarget(ProfileId.Silent, GpuMode.Eco), new AutoTarget(ProfileId.Balanced, GpuMode.Standard)))));
        Assert.Equal(
            """{"profile":"custom2","fan":"mid","points":[{"temp_c":30,"duty_pct":5}]}""",
            P(new SetFanCurve(ProfileId.Custom2, FanId.Mid, [new CurvePoint(30, 5)])));
    }

    [Fact]
    public void SetPowerLimits_exige_algun_limite()
    {
        Assert.Throws<ArgumentException>(() => new SetPowerLimits(ProfileId.Turbo));
        Assert.Equal("""{"profile":"turbo","nv_temp_target_c":80}""",
            Req(SetPowerLimits.Single(ProfileId.Turbo, LimitKind.NvTempTargetC, 80))["params"]!.ToJsonString());
    }

    [Fact]
    public void Un_id_no_valido_no_se_serializa()
    {
        Assert.Throws<ArgumentException>(() => Envelope.SerializeRequest("con espacio", new GetGpuState()));
    }

    private static HwResponse Parse(string json) => Envelope.ParseResponse(Encoding.UTF8.GetBytes(json));

    [Fact]
    public void Respuesta_de_error_tipada()
    {
        var r = Parse("""{"v":"genesis.hw/v1","id":"a","status":"error","error":{"code":"rate_limited","message":"demasiadas peticiones","retry_after_ms":250}}""");
        Assert.Equal(ResponseStatus.Error, r.Status);
        Assert.Equal(new HwError(HwErrorCode.RateLimited, "demasiadas peticiones", null, 250), r.Error);
        Assert.True(r.Error!.IsTransient);
    }

    [Fact]
    public void Respuesta_sin_id_por_id_no_valido()
    {
        var r = Parse("""{"v":"genesis.hw/v1","status":"error","error":{"code":"invalid_id","message":"id","field":"id"}}""");
        Assert.Null(r.Id);
        Assert.Equal("id", r.Error!.Field);
    }

    [Theory]
    [InlineData("""{"v":"genesis.hw/v0","id":"a","status":"ok","result":{}}""")]
    [InlineData("""{"v":"genesis.hw/v1","id":"a","status":"raro","result":{}}""")]
    [InlineData("""{"v":"genesis.hw/v1","id":"a","status":"error","error":{"code":"nuevo","message":""}}""")]
    [InlineData("""{"v":"genesis.hw/v1","id":"a","status":"error"}""")]
    [InlineData("""{"v":"genesis.hw/v1","id":"a","status":"ok"}""")]
    [InlineData("""no json""")]
    [InlineData("""[1,2]""")]
    [InlineData("""{"v":"genesis.hw/v1","id":"a","status":"error","error":{"code":"busy","message":"","retry_after_ms":-1}}""")]
    [InlineData("""{"v":"genesis.hw/v1","id":"a","status":"error","error":{"code":"busy","message":"","retry_after_ms":1.5}}""")]
    [InlineData("""{"v":"genesis.hw/v1","id":"a","status":"error","error":{"code":"busy","message":"","retry_after_ms":"9"}}""")]
    public void Respuestas_fuera_de_protocolo(string json) => Assert.Throws<HwProtocolException>(() => Parse(json));

    [Fact]
    public void Resultados_con_diccionarios_y_curvas_de_fabrica()
    {
        var curves = Parse("""{"v":"genesis.hw/v1","id":"a","status":"ok","result":{"profile":"custom2","curves":{"cpu":[{"temp_c":30,"duty_pct":17}],"gpu":"factory"}}}""")
            .ResultAs<FanCurvesInfo>()!;
        Assert.Equal(ProfileId.Custom2, curves.Profile);
        Assert.False(curves.Curves[FanId.Cpu].IsFactory);
        Assert.Equal(new CurvePoint(30, 17), curves.Curves[FanId.Cpu].Points![0]);
        Assert.True(curves.Curves[FanId.Gpu].IsFactory);

        var limits = Parse("""{"v":"genesis.hw/v1","id":"a","status":"ok","result":{"profile":"turbo","configured":{"spl_w":60},"effective":{"spl_w":35,"nv_temp_target_c":80}}}""")
            .ResultAs<PowerLimitsInfo>()!;
        Assert.Equal(60, limits.Configured[LimitKind.SplW]);
        Assert.Equal(80, limits.Effective[LimitKind.NvTempTargetC]);

        var t = Parse("""{"v":"genesis.hw/v1","id":"a","status":"pending","result":{"transition_id":"gpu-1","target":"standard","state":"pending","requested_by":"personal","started_ms":12,"campo_nuevo":1}}""")
            .ResultAs<GpuTransitionInfo>()!;
        Assert.Equal(TransitionState.Pending, t.State);
        Assert.Equal(Domain.Personal, t.RequestedBy);
        Assert.Null(t.Detail);
    }
}
