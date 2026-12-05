using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Text;
using Genesis.HardwareClient.Transport;

namespace Genesis.HardwareClient.Tests.Support;

/// <summary>
/// Arranca el servidor de laboratorio real
/// (<c>services/target/release/genesis-hwmgr.exe --profile configs/hardware/ga403wp.json
/// --listen 127.0.0.1:&lt;puerto libre&gt;</c>) con el backend simulado.
/// Cada prueba usa su propio proceso: el servidor limita la frecuencia por
/// dominio e instancia («lab» para todas las conexiones), así que compartirlo
/// haría que unas pruebas frenasen a otras.
/// </summary>
public sealed class LabServer : IAsyncDisposable
{
    private readonly Process _process;
    private readonly StringBuilder _stderr = new();

    private LabServer(Process process, IPEndPoint endPoint)
    {
        _process = process;
        EndPoint = endPoint;
    }

    public IPEndPoint EndPoint { get; }

    /// <summary>Salida de error del servidor (arranque y auditoría JSON por línea).</summary>
    public string Stderr
    {
        get
        {
            lock (_stderr)
            {
                return _stderr.ToString();
            }
        }
    }

    public IHwTransport Transport() => new TcpLabTransport(EndPoint);

    public static string RepoRoot { get; } = FindRepoRoot();

    public static string ServerPath => Path.Combine(RepoRoot, "services", "target", "release",
        OperatingSystem.IsWindows() ? "genesis-hwmgr.exe" : "genesis-hwmgr");

    public static async Task<LabServer> StartAsync()
    {
        if (!File.Exists(ServerPath))
        {
            throw new InvalidOperationException(
                $"No existe {ServerPath}. Compílalo con «cargo build --release -p genesis-hwmgr» en services/.");
        }

        var port = FreePort();
        var psi = new ProcessStartInfo(ServerPath)
        {
            WorkingDirectory = RepoRoot,
            RedirectStandardError = true,
            RedirectStandardOutput = true,
            UseShellExecute = false,
            CreateNoWindow = true,
        };
        foreach (var a in new[] { "--profile", Path.Combine("configs", "hardware", "ga403wp.json"), "--listen", $"127.0.0.1:{port}" })
        {
            psi.ArgumentList.Add(a);
        }

        var p = Process.Start(psi) ?? throw new InvalidOperationException("no se pudo arrancar genesis-hwmgr");
        var server = new LabServer(p, new IPEndPoint(IPAddress.Loopback, port));
        p.ErrorDataReceived += (_, e) =>
        {
            if (e.Data is not null)
            {
                lock (server._stderr)
                {
                    server._stderr.AppendLine(e.Data);
                }
            }
        };
        p.OutputDataReceived += (_, _) => { };
        p.BeginErrorReadLine();
        p.BeginOutputReadLine();

        var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(15);
        while (DateTime.UtcNow < deadline)
        {
            if (p.HasExited)
            {
                throw new InvalidOperationException($"genesis-hwmgr terminó al arrancar (código {p.ExitCode}):\n{server.Stderr}");
            }

            if (server.Stderr.Contains("escuchando en", StringComparison.Ordinal))
            {
                return server;
            }

            await Task.Delay(50);
        }

        await server.DisposeAsync();
        throw new TimeoutException($"genesis-hwmgr no empezó a escuchar:\n{server.Stderr}");
    }

    /// <summary>Líneas de auditoría que mencionan una operación.</summary>
    public IReadOnlyList<string> AuditLines(string op) =>
        Stderr.Split('\n').Where(l => l.Contains($"\"op\":\"{op}\"", StringComparison.Ordinal)).ToList();

    private static int FreePort()
    {
        using var l = new TcpListener(IPAddress.Loopback, 0);
        l.Start();
        return ((IPEndPoint)l.LocalEndpoint).Port;
    }

    private static string FindRepoRoot()
    {
        var env = Environment.GetEnvironmentVariable("GENESIS_REPO_ROOT");
        if (!string.IsNullOrEmpty(env))
        {
            return env;
        }

        for (var d = new DirectoryInfo(AppContext.BaseDirectory); d is not null; d = d.Parent)
        {
            if (File.Exists(Path.Combine(d.FullName, "configs", "hardware", "ga403wp.json"))
                && Directory.Exists(Path.Combine(d.FullName, "services", "genesis-hwmgr")))
            {
                return d.FullName;
            }
        }

        throw new InvalidOperationException("no se encuentra la raíz del repositorio; define GENESIS_REPO_ROOT");
    }

    public async ValueTask DisposeAsync()
    {
        try
        {
            if (!_process.HasExited)
            {
                _process.Kill(entireProcessTree: true);
                await _process.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(5));
            }
        }
        catch (InvalidOperationException)
        {
            // ya había terminado
        }
        finally
        {
            _process.Dispose();
        }
    }
}
