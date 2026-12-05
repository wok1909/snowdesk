using Microsoft.Win32;

namespace SnowDesk;

/// 작업 표시줄 알림 영역의 ❄ 아이콘과 메뉴. 앱 전체를 묶는다. (Mac판 AppDelegate.swift에 해당)
sealed class TrayApp : ApplicationContext
{
    readonly ConfigStore store = new();
    readonly OverlayManager overlays;
    readonly NotifyIcon tray;
    readonly System.Windows.Forms.Timer zOrderTimer = new() { Interval = 2000 };
    readonly System.Windows.Forms.Timer rebuildTimer = new() { Interval = 800 };
    SettingsForm? settings;

    public TrayApp(bool openSettings)
    {
        overlays = new OverlayManager(store.Current);
        overlays.Failed += e => tray!.ShowBalloonTip(5000, "SnowDesk",
            $"화면을 그리다 오류가 나서 멈췄습니다. {Log.FilePath} 파일을 보내 주세요.\n{e.Message}", ToolTipIcon.Error);

        tray = new NotifyIcon
        {
            Text = "SnowDesk",
            Icon = LoadIcon(),
            Visible = true,
        };
        tray.DoubleClick += (_, _) => OpenSettings();
        RebuildMenu();

        store.Changed += config =>
        {
            overlays.Apply(config);
            RebuildMenu();
        };

        overlays.Build();

        // 모니터를 연결·분리하거나 해상도·배율·작업 표시줄이 바뀌면 창을 다시 만든다 (잠깐 기다렸다 한 번만)
        rebuildTimer.Tick += (_, _) =>
        {
            rebuildTimer.Stop();
            overlays.Build();
        };
        SystemEvents.DisplaySettingsChanged += OnDisplayChanged;
        SystemEvents.UserPreferenceChanged += OnPreferenceChanged;

        // 조명을 다른 창 뒤에 둘 때, 바탕화면을 클릭해도 조명이 가려지지 않도록 가끔 자리를 다시 잡는다
        zOrderTimer.Tick += (_, _) =>
        {
            if (!store.Current.LightsInFront) overlays.ApplyZOrder();
        };
        zOrderTimer.Start();

        if (openSettings) OpenSettings();
    }

    void OnDisplayChanged(object? sender, EventArgs e)
    {
        rebuildTimer.Stop();
        rebuildTimer.Start();
    }

    void OnPreferenceChanged(object? sender, UserPreferenceChangedEventArgs e)
    {
        if (e.Category == UserPreferenceCategory.Desktop) OnDisplayChanged(sender, e);
    }

    static Icon LoadIcon()
    {
        try
        {
            return Icon.ExtractAssociatedIcon(Application.ExecutablePath) ?? SystemIcons.Application;
        }
        catch
        {
            return SystemIcons.Application;
        }
    }

    void RebuildMenu()
    {
        var config = store.Current;
        var menu = new ContextMenuStrip();

        var snow = new ToolStripMenuItem("눈 내리기") { Checked = config.Snowing };
        snow.Click += (_, _) => store.Update(c => c with { Snowing = !c.Snowing });
        menu.Items.Add(snow);

        var lights = new ToolStripMenuItem("조명") { Checked = config.LightsOn };
        lights.Click += (_, _) => store.Update(c => c with { LightsOn = !c.LightsOn });
        menu.Items.Add(lights);

        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("쌓인 눈 모두 치우기", null, (_, _) => overlays.ClearSnow());
        menu.Items.Add("설정…", null, (_, _) => OpenSettings());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("종료", null, (_, _) => ExitThread());

        var old = tray.ContextMenuStrip;
        tray.ContextMenuStrip = menu;
        old?.Dispose();
    }

    void OpenSettings()
    {
        if (settings is null || settings.IsDisposed)
        {
            settings = new SettingsForm(store, overlays.ClearSnow);
            // 커서가 있는 화면 가운데에 띄운다
            var area = Screen.FromPoint(Cursor.Position).WorkingArea;
            settings.StartPosition = FormStartPosition.Manual;
            settings.Location = new Point(area.X + (area.Width - settings.Width) / 2, area.Y + (area.Height - settings.Height) / 2);
        }
        settings.Show();
        if (settings.WindowState == FormWindowState.Minimized) settings.WindowState = FormWindowState.Normal;
        settings.Activate();
    }

    protected override void ExitThreadCore()
    {
        SystemEvents.DisplaySettingsChanged -= OnDisplayChanged;
        SystemEvents.UserPreferenceChanged -= OnPreferenceChanged;
        zOrderTimer.Dispose();
        rebuildTimer.Dispose();
        settings?.Close();
        overlays.Dispose();
        tray.Visible = false;
        tray.Dispose();
        base.ExitThreadCore();
    }
}
