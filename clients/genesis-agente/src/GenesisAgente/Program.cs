using System.IO.Pipes;
using Genesis.SessionClient;

namespace GenesisAgente;

/// <summary>
/// Agente de sesión de Project Genesis.
///
///   GenesisAgente.exe                  residente (uno por sesión): conecta con el
///                                      anfitrión, crea los accesos de Inicio y las
///                                      ventanas testigo
///   GenesisAgente.exe --lanzar APP     lo usan los accesos de Inicio: pide al
///                                      residente que abra APP y sale
///
/// Principio (D-A4): el usuario solo ve Windows. «Chrome (aislado)» se abre desde
/// Inicio como cualquier programa; su ventana la dibuja el anfitrión encima de
/// Windows con el borde del dominio, y aquí queda un testigo en la barra de tareas.
/// </summary>
internal static class Program
{
    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    [return: System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)]
    private static extern bool GetNamedPipeServerProcessId(Microsoft.Win32.SafeHandles.SafePipeHandle tuberia, out uint pid);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    [return: System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)]
    private static extern bool AllowSetForegroundWindow(uint pid);

    internal static string Tuberia => $"GenesisAgente-{Environment.UserName}-{System.Diagnostics.Process.GetCurrentProcess().SessionId}";

    [STAThread]
    private static int Main(string[] args)
    {
        if (args.Length == 2 && args[0] == "--lanzar")
        {
            return PedirLanzar(args[1]);
        }
        using var unico = new Mutex(true, @"Local\GenesisAgente", out var primero);
        if (!primero)
        {
            return 0;
        }
        ApplicationConfiguration.Initialize();
        Application.Run(new Residente());
        return 0;
    }

    private static int PedirLanzar(string app)
    {
        if (!Protocolo.EsAppId(app)) return 2;
        try
        {
            using var c = new NamedPipeClientStream(".", Tuberia, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            c.Connect(3000);
            // Quien pulsa en Inicio tiene permiso para pasar ventanas al frente;
            // se lo cede al residente, que es quien abre la ventana testigo.
            if (GetNamedPipeServerProcessId(c.SafePipeHandle, out var residente)) AllowSetForegroundWindow(residente);
            using var w = new StreamWriter(c);
            w.WriteLine(app);
            return 0;
        }
        catch (Exception e) when (e is TimeoutException or IOException or UnauthorizedAccessException)
        {
            ApplicationConfiguration.Initialize();
            MessageBox.Show("Project Genesis no está disponible ahora mismo. Vuelve a intentarlo en unos segundos.",
                "Project Genesis", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 1;
        }
    }
}
