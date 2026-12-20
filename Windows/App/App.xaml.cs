using System.Runtime.InteropServices;

namespace GProCopilot;

public partial class App : Application
{
    private Mutex? singleton;
    internal static readonly uint RestoreMessage = RegisterWindowMessage("GProCopilot.Windows.Show.19BEB3BB");

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern uint RegisterWindowMessage(string message);
    [DllImport("user32.dll")]
    private static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr w, IntPtr l);

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        singleton = new Mutex(true, @"Local\GProCopilot.Windows.App", out var created);
        if (!created)
        {
            if (RestoreMessage != 0) PostMessage(new IntPtr(0xffff), RestoreMessage, IntPtr.Zero, IntPtr.Zero);
            Shutdown();
            return;
        }
        ShutdownMode = ShutdownMode.OnMainWindowClose;
        var window = new MainWindow();
        MainWindow = window;
        if (e.Args.Contains("--tray")) window.ShowInTaskbar = false;
        window.Show();
        if (!window.ShowInTaskbar) window.Hide();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        singleton?.Dispose();
        base.OnExit(e);
    }
}
