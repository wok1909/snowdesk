namespace SnowDesk;

static class Program
{
    [STAThread]
    static void Main(string[] args)
    {
        // 두 번 실행해도 하나만 뜬다
        using var mutex = new Mutex(true, "SnowDesk.SingleInstance", out bool first);
        if (!first) return;

        AppDomain.CurrentDomain.UnhandledException += (_, e) => Log.Write("처리하지 못한 오류", e.ExceptionObject as Exception);
        Application.ThreadException += (_, e) => Log.Write("UI 오류", e.Exception);
        Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);

        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        // 그리기 스레드의 오류 알림을 UI 스레드로 보내기 위해 미리 설치한다
        SynchronizationContext.SetSynchronizationContext(new WindowsFormsSynchronizationContext());
        Log.Write($"시작 (버전 {Application.ProductVersion}, {Environment.OSVersion})");
        Application.Run(new TrayApp(args.Contains("--settings")));
    }
}
