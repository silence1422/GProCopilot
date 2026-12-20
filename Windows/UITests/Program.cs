using System.IO;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace GProCopilot.UITests;

internal static class Program
{
    private const BindingFlags Private = BindingFlags.Instance | BindingFlags.NonPublic;
    private static readonly MethodInfo Navigate = typeof(MainWindow).GetMethod("Navigate", Private)!;
    private static readonly Type Page = Navigate.GetParameters()[0].ParameterType;

    [STAThread]
    public static void Main()
    {
        var output = Directory.CreateDirectory(OutputDirectory());
        // Application normally dispatches OnStartup, which would open a real device session.
        // Run synchronously without a dispatcher loop or native windows.
        using var noDispatch = System.Windows.Threading.Dispatcher.CurrentDispatcher.DisableProcessing();
        new App().InitializeComponent();
        var window = new MainWindow(preview: true);
        var standard = new Size(window.Width, window.Height);
        var narrow = new Size(870, 600);
        Capture(window, output, "Connection", standard);
        Capture(window, output, "Connection", narrow, "-narrow");

        window.PreviewData();
        foreach (var page in new[] { "Overview", "Picture", "Sound", "Gaming", "Ambient", "Automation", "Settings" })
        {
            Capture(window, output, page, standard);
            Capture(window, output, page, narrow, "-narrow");
        }
        window.PreviewData(dark: true);
        Capture(window, output, "Overview", standard, "-dark");
        Console.WriteLine($"WPF preview tests passed. Screenshots in {output.FullName}");
    }

    private static string OutputDirectory()
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir != null; dir = dir.Parent)
            if (File.Exists(Path.Combine(dir.FullName, "Windows", "App", "GProCopilot.csproj")))
                return Path.Combine(dir.FullName, ".build", "ui");
        throw new DirectoryNotFoundException("Run the UI tests from the repository build output.");
    }

    private static void Capture(MainWindow window, DirectoryInfo output, string page, Size size, string suffix = "")
    {
        window.Width = size.Width;
        window.Height = size.Height;
        Navigate.Invoke(window, [Enum.Parse(Page, page), false]);

        // Off-screen client area only. Apply the Window brush behind transparent content.
        var root = (Panel)window.Content;
        root.Background = window.Background;
        root.Measure(size);
        root.Arrange(new Rect(size));
        root.UpdateLayout();
        var body = (StackPanel)typeof(MainWindow).GetField("body", Private)!.GetValue(window)!;
        if (body.Children.Count == 0 || body.ActualWidth <= 0 || body.ActualHeight <= 0)
            throw new InvalidOperationException($"Empty page: {page}{suffix}");

        var target = new RenderTargetBitmap((int)size.Width, (int)size.Height, 96, 96, PixelFormats.Pbgra32);
        target.Render(root);
        var png = new PngBitmapEncoder();
        png.Frames.Add(BitmapFrame.Create(target));
        var name = page + suffix + ".png";
        using var stream = File.Create(Path.Combine(output.FullName, name));
        png.Save(stream);
        Console.WriteLine($"{name}  {target.PixelWidth}×{target.PixelHeight}");
    }
}
