using System.Buffers.Binary;
using Genesis.HardwareClient.Protocol;
using static Genesis.HardwareClient.Acpi.AsusDeviceIds;

namespace Genesis.HardwareClient.Acpi;

/// <summary>Sentido de la llamada ACPI.</summary>
public enum AcpiAccess
{
    /// <summary>DSTS.</summary>
    Read,
    /// <summary>DEVS.</summary>
    Write,
}

/// <summary>Decisión pura (sin E/S) sobre una llamada <c>CallMethod</c>.</summary>
public abstract record AcpiDecision;

/// <summary>Rechazada en el invitado. Nunca se envía nada al servicio.</summary>
public sealed record AcpiRejected(uint MethodId, uint? DeviceId, string Reason) : AcpiDecision;

/// <summary>Se responde en el invitado sin hablar con el servicio.</summary>
public sealed record AcpiLocal(uint MethodId, int Value, string Reason) : AcpiDecision;

/// <summary>Admitida por la lista cerrada; se traducirá a una operación tipada.</summary>
public sealed record AcpiAccepted(DeviceRule Rule, AcpiAccess Access, uint? Value, byte[]? Payload) : AcpiDecision;

/// <summary>Qué pasó con una llamada.</summary>
public enum AcpiDisposition
{
    Rejected,
    Local,
    Forwarded,
    /// <summary>Se intentó, pero no hubo respuesta del servicio.</summary>
    TransportFailed,
}

/// <summary>Resultado de una llamada traducida.</summary>
/// <param name="Output">Búfer de salida con la codificación del firmware (int32 LE en el byte 0, o curva de 16 bytes).</param>
/// <param name="Disposition">Rechazada, local, reenviada o sin respuesta.</param>
/// <param name="Decision">Decisión de la lista cerrada.</param>
/// <param name="Request">Operación tipada enviada, si la hubo.</param>
/// <param name="Response">Respuesta del servicio, si la hubo.</param>
/// <param name="Detail">Motivo del rechazo o error, para el registro.</param>
public sealed record AcpiCallResult(
    byte[] Output,
    AcpiDisposition Disposition,
    AcpiDecision Decision,
    HwRequest? Request,
    HwResponse? Response,
    string? Detail)
{
    /// <summary>Primer entero del búfer, como lo lee G-Helper.</summary>
    public int Value => Output.Length >= 4 ? BinaryPrimitives.ReadInt32LittleEndian(Output) : 0;
}

public sealed record AsusAcpiTranslatorOptions
{
    /// <summary>
    /// Perfil de Genesis para cada valor de <c>PerformanceMode</c>. Por defecto
    /// 0 → balanced, 1 → turbo, 2 → silent (tabla §1.3).
    /// </summary>
    public IReadOnlyDictionary<uint, ProfileId> PerformanceModeProfiles { get; init; } = new Dictionary<uint, ProfileId>
    {
        [0] = ProfileId.Balanced,
        [1] = ProfileId.Turbo,
        [2] = ProfileId.Silent,
    };

    /// <summary>
    /// Perfil para el argumento de modo de un DSTS de curva. El firmware usa
    /// 1↔2 intercambiados respecto a <c>PerformanceMode</c> (G-Helper lo hace
    /// en AsusACPI.cs L639-L645; asus-wmi en Linux también) [DOC §1.2 + PREV]:
    /// 0 → balanced, 1 → silent, 2 → turbo. Pendiente de verificar en el equipo.
    /// </summary>
    public IReadOnlyDictionary<uint, ProfileId> FanCurveModeProfiles { get; init; } = new Dictionary<uint, ProfileId>
    {
        [0] = ProfileId.Balanced,
        [1] = ProfileId.Silent,
        [2] = ProfileId.Turbo,
    };

    /// <summary>Tamaño de salida de <c>CallMethod</c> si el llamante no lo indica.</summary>
    public int DefaultOutputSize { get; init; } = 16;
}

/// <summary>
/// La pieza que irá dentro de <c>AsusACPI</c> del fork: recibe las llamadas
/// <c>CallMethod(DSTS|DEVS, [u32 deviceId][valor|búfer])</c> de G-Helper y
/// las traduce a operaciones tipadas de <c>genesis.hw/v1</c>.
/// <para>
/// <b>Regla de seguridad (GH-25):</b> un device ID fuera de
/// <see cref="TranslationTable.Allowed"/>, un método distinto de DSTS/DEVS/INIT
/// o un valor fuera de su codificación se rechaza aquí y <b>no se envía</b>. El
/// servicio, además, revalida todo.
/// </para>
/// <para>
/// Codificación de las respuestas (la que espera G-Helper del firmware):
/// DSTS devuelve <c>0x10000 | valor</c> si el dispositivo existe y 0 si no
/// (G-Helper resta 65536 y un negativo significa «no soportado», así que la
/// función desaparece de su interfaz sin errores). DEVS devuelve 1 si la
/// operación se aceptó (ok o pending) y 0 si no.
/// </para>
/// </summary>
public sealed class AsusAcpiTranslator
{
    private readonly GenesisHwClient _client;
    private readonly AsusAcpiTranslatorOptions _options;
    private readonly SemaphoreSlim _capsGate = new(1, 1);
    private CapabilitiesInfo? _caps;
    private ProfileId? _active;
    private long _forwarded;
    private long _rejected;

    public AsusAcpiTranslator(GenesisHwClient client, AsusAcpiTranslatorOptions? options = null)
    {
        ArgumentNullException.ThrowIfNull(client);
        _client = client;
        _options = options ?? new AsusAcpiTranslatorOptions();
    }

    /// <summary>Se dispara por cada llamada rechazada (para el registro del fork).</summary>
    public event EventHandler<AcpiRejected>? Rejected;

    /// <summary>Llamadas enviadas al servicio.</summary>
    public long ForwardedCount => Interlocked.Read(ref _forwarded);

    /// <summary>Llamadas rechazadas en el invitado.</summary>
    public long RejectedCount => Interlocked.Read(ref _rejected);

    /// <summary>Perfil de Genesis al que se aplican curvas y límites (el último conocido).</summary>
    public ProfileId? ActiveProfile => _active;

    /// <summary>Último resultado, para diagnóstico (G-Helper solo ve 0/1).</summary>
    public AcpiCallResult? LastResult { get; private set; }

    // ------------------------------------------------------------ decisión pura

    /// <summary>
    /// Decide qué hacer con una llamada sin hacer E/S. <paramref name="args"/>
    /// es el bloque de argumentos de <c>CallMethod</c>: <c>[u32 deviceId]</c>,
    /// <c>[u32 deviceId][u32 valor]</c> o <c>[u32 deviceId][búfer]</c>.
    /// </summary>
    public static AcpiDecision Decide(uint methodId, ReadOnlySpan<byte> args, AsusAcpiTranslatorOptions? options = null)
    {
        options ??= new AsusAcpiTranslatorOptions();
        if (methodId == MethodInit)
        {
            // InputDispatcher lo usa para iniciar los eventos ATK, que en la VM no existen.
            return new AcpiLocal(methodId, 1, "INIT se contesta en el invitado: no hay eventos ATK en la VM (teclas Fn: API v1.1)");
        }

        if (methodId is not (MethodDsts or MethodDevs))
        {
            return new AcpiRejected(methodId, null, $"método 0x{methodId:X8} no admitido: solo DSTS y DEVS");
        }

        if (args.Length < 4)
        {
            return new AcpiRejected(methodId, null, "argumentos sin device ID");
        }

        var id = BinaryPrimitives.ReadUInt32LittleEndian(args);
        if (!TranslationTable.Allowed.TryGetValue(id, out var rule))
        {
            return new AcpiRejected(methodId, id, TranslationTable.RejectionReason(id));
        }

        var rest = args[4..];
        if (methodId == MethodDsts)
        {
            if (!rule.CanRead)
            {
                return new AcpiRejected(methodId, id, $"{rule.Name}: solo escritura");
            }

            if (rest.Length is not (0 or 4))
            {
                return new AcpiRejected(methodId, id, $"{rule.Name}: DSTS con {rest.Length} bytes de argumento");
            }

            uint? arg = rest.Length == 4 ? BinaryPrimitives.ReadUInt32LittleEndian(rest) : null;
            if (rule.Kind == RuleKind.FanCurve && arg is { } m && !options.FanCurveModeProfiles.ContainsKey(m))
            {
                return new AcpiRejected(methodId, id, $"{rule.Name}: modo de curva {m} desconocido");
            }

            return new AcpiAccepted(rule, AcpiAccess.Read, arg, null);
        }

        if (!rule.CanWrite)
        {
            return new AcpiRejected(methodId, id, $"{rule.Name}: solo lectura");
        }

        if (rule.Kind == RuleKind.FanCurve)
        {
            return rest.Length == FanCurveCodec.Size
                ? new AcpiAccepted(rule, AcpiAccess.Write, null, rest.ToArray())
                : new AcpiRejected(methodId, id, $"{rule.Name}: la curva debe ocupar {FanCurveCodec.Size} bytes, no {rest.Length}");
        }

        if (rest.Length != 4)
        {
            return new AcpiRejected(methodId, id, $"{rule.Name}: DEVS espera un u32, no {rest.Length} bytes");
        }

        var v = BinaryPrimitives.ReadUInt32LittleEndian(rest);
        string? bad = rule.Kind switch
        {
            RuleKind.PerformanceMode when !options.PerformanceModeProfiles.ContainsKey(v) =>
                $"modo {v} sin equivalente (3 FullSpeed y 4 Manual no existen en Genesis)",
            RuleKind.GpuEco or RuleKind.GpuMux when v > 1 => $"valor {v}: solo 0 o 1",
            RuleKind.BatteryLimit when v > 100 => $"límite de carga {v} % imposible",
            RuleKind.PowerLimit when v > ushort.MaxValue => $"valor {v} fuera de u16",
            RuleKind.KeyboardBrightness when v > 0xFF || (v & 0x80) == 0 => $"valor 0x{v:X}: se espera 0x80 | nivel",
            _ => null,
        };
        return bad is null
            ? new AcpiAccepted(rule, AcpiAccess.Write, v, null)
            : new AcpiRejected(methodId, id, $"{rule.Name}: {bad}");
    }

    /// <summary>¿Necesita la traducción conocer el perfil activo?</summary>
    public static bool NeedsActiveProfile(AcpiAccepted a) => a.Rule.Kind switch
    {
        RuleKind.PowerLimit => true,
        RuleKind.FanCurve => a.Access == AcpiAccess.Write || a.Value is null,
        _ => false,
    };

    /// <summary>Construye la operación tipada para una llamada admitida.</summary>
    public static HwRequest BuildRequest(AcpiAccepted a, ProfileId activeProfile, AsusAcpiTranslatorOptions? options = null)
    {
        ArgumentNullException.ThrowIfNull(a);
        options ??= new AsusAcpiTranslatorOptions();
        var r = a.Rule;
        if (a.Access == AcpiAccess.Read)
        {
            return r.Kind switch
            {
                RuleKind.PerformanceMode => new GetPowerProfile(),
                RuleKind.GpuEco or RuleKind.GpuMux => new GetGpuState(),
                RuleKind.BatteryLimit or RuleKind.ChargerMode => new GetBatteryStatus(),
                RuleKind.FanSpeed => new GetFanTelemetry(),
                RuleKind.FanCurve => new GetFanCurves(a.Value is { } m ? options.FanCurveModeProfiles[m] : activeProfile),
                RuleKind.CpuTemperature or RuleKind.GpuTemperature => new GetTemperatures(),
                RuleKind.PowerLimit => new GetPowerLimits(activeProfile),
                _ => throw new InvalidOperationException($"{r.Name} no admite lectura"),
            };
        }

        var v = a.Value ?? 0;
        return r.Kind switch
        {
            RuleKind.PerformanceMode => new SetPowerProfile(options.PerformanceModeProfiles[v]),
            RuleKind.GpuEco => new RequestGpuTransition(v == 1 ? GpuMode.Eco : GpuMode.Standard),
            RuleKind.GpuMux => new RequestGpuTransition(v == 0 ? GpuMode.Ultimate : GpuMode.Standard),
            RuleKind.BatteryLimit => new SetChargeLimit((byte)v),
            RuleKind.FanCurve => new SetFanCurve(activeProfile, r.Fan!.Value, FanCurveCodec.Decode(a.Payload)),
            RuleKind.PowerLimit => SetPowerLimits.Single(activeProfile, r.Limit!.Value, (ushort)v),
            RuleKind.KeyboardBrightness => new SetKeyboardBacklight((byte)(v & 0x7F)),
            _ => throw new InvalidOperationException($"{r.Name} no admite escritura"),
        };
    }

    // ------------------------------------------------------------ ejecución

    /// <summary>
    /// Forma de la costura de transporte (<c>IAcpiTransport.Call</c>, §4.3):
    /// síncrona, como <c>DeviceIoControl</c>. Se ejecuta en el grupo de hilos
    /// para no bloquear el contexto de WinForms.
    /// </summary>
    public byte[] Call(uint methodId, byte[] args, int outSize) =>
        Task.Run(() => CallAsync(methodId, args, outSize)).GetAwaiter().GetResult().Output;

    /// <summary>Versión asíncrona con el detalle del resultado.</summary>
    public async Task<AcpiCallResult> CallAsync(uint methodId, ReadOnlyMemory<byte> args, int? outSize = null, CancellationToken ct = default)
    {
        var size = Math.Max(4, outSize ?? _options.DefaultOutputSize);
        var decision = Decide(methodId, args.Span, _options);
        AcpiCallResult result;
        switch (decision)
        {
            case AcpiRejected rej:
                Interlocked.Increment(ref _rejected);
                Rejected?.Invoke(this, rej);
                result = new AcpiCallResult(new byte[size], AcpiDisposition.Rejected, rej, null, null, rej.Reason);
                break;
            case AcpiLocal loc:
                result = new AcpiCallResult(IntOutput(loc.Value, size), AcpiDisposition.Local, loc, null, null, loc.Reason);
                break;
            case AcpiAccepted acc:
                result = await ForwardAsync(acc, size, ct).ConfigureAwait(false);
                break;
            default:
                throw new InvalidOperationException("decisión desconocida");
        }

        LastResult = result;
        return result;
    }

    /// <summary>DSTS de un entero: devuelve el valor crudo (con el bit de presencia).</summary>
    public int Dsts(uint deviceId, uint? arg = null) =>
        BinaryPrimitives.ReadInt32LittleEndian(Call(MethodDsts, Args(deviceId, arg), _options.DefaultOutputSize));

    /// <summary>DSTS de un búfer (curvas): devuelve los bytes de salida.</summary>
    public byte[] DstsBuffer(uint deviceId, uint arg, int outSize = 16) => Call(MethodDsts, Args(deviceId, arg), outSize);

    /// <summary>DEVS de un entero: 1 si se aceptó.</summary>
    public int Devs(uint deviceId, uint value) =>
        BinaryPrimitives.ReadInt32LittleEndian(Call(MethodDevs, Args(deviceId, value), _options.DefaultOutputSize));

    /// <summary>DEVS de un búfer (curvas): 1 si se aceptó.</summary>
    public int DevsBuffer(uint deviceId, ReadOnlySpan<byte> payload)
    {
        var args = new byte[4 + payload.Length];
        BinaryPrimitives.WriteUInt32LittleEndian(args, deviceId);
        payload.CopyTo(args.AsSpan(4));
        return BinaryPrimitives.ReadInt32LittleEndian(Call(MethodDevs, args, _options.DefaultOutputSize));
    }

    public static byte[] Args(uint deviceId, uint? value = null)
    {
        var a = new byte[value is null ? 4 : 8];
        BinaryPrimitives.WriteUInt32LittleEndian(a, deviceId);
        if (value is { } v)
        {
            BinaryPrimitives.WriteUInt32LittleEndian(a.AsSpan(4), v);
        }

        return a;
    }

    private async Task<AcpiCallResult> ForwardAsync(AcpiAccepted acc, int size, CancellationToken ct)
    {
        HwRequest? request = null;
        try
        {
            var active = NeedsActiveProfile(acc) ? await EnsureActiveProfileAsync(ct).ConfigureAwait(false) : ProfileId.Balanced;
            request = BuildRequest(acc, active, _options);
            Interlocked.Increment(ref _forwarded);
            var raw = await _client.SendRawAsync(request, _client.Options.IdGenerator(), ct).ConfigureAwait(false);
            var resp = raw.Response;
            var output = acc.Access == AcpiAccess.Write
                ? IntOutput(resp.IsSuccess ? 1 : 0, size)
                : await ReadOutputAsync(acc, resp, size, ct).ConfigureAwait(false);
            if (resp.IsSuccess && request is SetPowerProfile spp)
            {
                _active = spp.Profile;
            }

            return new AcpiCallResult(output, AcpiDisposition.Forwarded, acc, request, resp, resp.Error?.ToString());
        }
        catch (Exception e) when (e is HwTransportException or HwApiException or HwProtocolException)
        {
            // Sin respuesta fiable: «no soportado» en lecturas y fallo en escrituras.
            return new AcpiCallResult(new byte[size], AcpiDisposition.TransportFailed, acc, request, null, e.Message);
        }
    }

    private async Task<byte[]> ReadOutputAsync(AcpiAccepted acc, HwResponse resp, int size, CancellationToken ct)
    {
        if (!resp.IsSuccess)
        {
            return new byte[size];
        }

        var rule = acc.Rule;
        if (rule.Kind == RuleKind.FanCurve)
        {
            var curves = resp.ResultAs<FanCurvesInfo>();
            var raw = new byte[Math.Max(size, FanCurveCodec.Size)];
            // «factory»: v1 no devuelve los puntos de fábrica; se devuelven ceros.
            if (curves?.Curves.TryGetValue(rule.Fan!.Value, out var entry) == true && entry.Points is { Count: FanCurveCodec.Points } pts)
            {
                FanCurveCodec.Encode(pts).CopyTo(raw, 0);
            }

            return raw.Length == size ? raw : raw[..size];
        }

        int? value = rule.Kind switch
        {
            RuleKind.PerformanceMode => PerformanceValue(resp.ResultAs<PowerProfileInfo>()),
            RuleKind.GpuEco => resp.ResultAs<GpuStateInfo>() is { } g ? (g.DgpuPowered ? 0 : 1) : null,
            RuleKind.GpuMux => resp.ResultAs<GpuStateInfo>() is { } g ? (g.Mux == MuxMode.Dgpu ? 0 : 1) : null,
            RuleKind.BatteryLimit => resp.ResultAs<BatteryInfo>() is { } b ? b.ChargeLimit ?? 100 : null,
            RuleKind.ChargerMode => resp.ResultAs<BatteryInfo>() is { } b ? (b.AcOnline ? 1 : 0) : null,
            RuleKind.FanSpeed => resp.ResultAs<FanTelemetryInfo>()?.Fans.FirstOrDefault(f => f.Fan == rule.Fan) is { } f
                ? (int)Math.Min(f.Rpm / 100, 0xFFFF)
                : null,
            RuleKind.CpuTemperature => Round(resp.ResultAs<TemperatureInfo>()?.CpuC),
            RuleKind.GpuTemperature => Round(resp.ResultAs<TemperatureInfo>()?.GpuC),
            RuleKind.PowerLimit => await PowerLimitValueAsync(rule.Limit!.Value, resp.ResultAs<PowerLimitsInfo>(), ct).ConfigureAwait(false),
            _ => null,
        };
        return IntOutput(value is { } v ? PresenceBit | (v & 0xFFFF) : 0, size);
    }

    private int? PerformanceValue(PowerProfileInfo? p)
    {
        if (p is null)
        {
            return null;
        }

        _active = p.Profile;
        return p.FirmwareMode switch
        {
            FirmwareMode.Balanced => 0,
            FirmwareMode.Turbo => 1,
            FirmwareMode.Silent => 2,
            _ => null,
        };
    }

    private async Task<int?> PowerLimitValueAsync(LimitKind kind, PowerLimitsInfo? limits, CancellationToken ct)
    {
        var caps = await EnsureCapabilitiesAsync(ct).ConfigureAwait(false);
        if (caps is null || !caps.PowerLimits.ContainsKey(kind))
        {
            return null; // el modelo no lo tiene: G-Helper oculta el control
        }

        // Presente aunque no haya valor configurado (0 = «de fábrica»).
        return limits is not null && limits.Effective.TryGetValue(kind, out var v) ? v : 0;
    }

    private static int? Round(float? c) => c is { } x ? (int)MathF.Round(x) : null;

    private static byte[] IntOutput(int value, int size)
    {
        var o = new byte[size];
        BinaryPrimitives.WriteInt32LittleEndian(o, value);
        return o;
    }

    private async Task<ProfileId> EnsureActiveProfileAsync(CancellationToken ct)
    {
        // Sin caché: la política automática del anfitrión puede cambiar el perfil
        // activo sin que G-Helper lo sepa, y una curva o un PPT acabaría en otro perfil.
        var p = await _client.GetPowerProfileAsync(ct).ConfigureAwait(false);
        _active = p.Profile;
        return p.Profile;
    }

    private async Task<CapabilitiesInfo?> EnsureCapabilitiesAsync(CancellationToken ct)
    {
        if (_caps is not null)
        {
            return _caps;
        }

        await _capsGate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            _caps ??= await _client.GetCapabilitiesAsync(ct).ConfigureAwait(false);
            return _caps;
        }
        finally
        {
            _capsGate.Release();
        }
    }
}
