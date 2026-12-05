namespace SnowDesk;

/// 설정 창. 왼쪽 목록에서 카테고리를 고르면 오른쪽에 그 카테고리 설정만 보인다.
/// 바꾼 값은 바로 적용되고 저장된다. (Mac판 SettingsView.swift와 같은 구성)
sealed class SettingsForm : Form
{
    readonly ConfigStore store;
    readonly Action clearSnow;
    readonly ListBox categories = new();
    readonly TableLayoutPanel rows = new();
    readonly Label footer = new();
    /// 값을 다시 읽어 화면에 맞추는 동작들 (다른 곳에서 설정이 바뀌었을 때)
    readonly List<Action<SnowConfig>> refreshers = [];
    bool refreshing;

    static readonly (string Title, Action<SettingsForm> Build)[] Categories =
    [
        ("눈", f => f.BuildSnow()),
        ("마우스", f => f.BuildMouse()),
        ("조명", f => f.BuildLights()),
        ("모니터", f => f.BuildDisplays()),
        ("성능", f => f.BuildPerformance()),
    ];

    public SettingsForm(ConfigStore store, Action clearSnow)
    {
        this.store = store;
        this.clearSnow = clearSnow;
        Text = "SnowDesk 설정";
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96, 96);
        Font = new Font("Segoe UI", 9.5f);
        ClientSize = new Size(700, 480);
        MinimumSize = new Size(600, 400);
        StartPosition = FormStartPosition.CenterScreen;
        ShowInTaskbar = true;
        try
        {
            Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        }
        catch
        {
            // 아이콘이 없어도 창은 열린다
        }

        var side = new Panel { Dock = DockStyle.Left, Width = 170, Padding = new Padding(10) };
        categories.Dock = DockStyle.Fill;
        categories.BorderStyle = BorderStyle.None;
        categories.IntegralHeight = false;
        categories.ItemHeight = 30;
        categories.DrawMode = DrawMode.OwnerDrawFixed;
        categories.DrawItem += DrawCategory;
        categories.Items.AddRange(Categories.Select(c => (object)c.Title).ToArray());
        categories.SelectedIndexChanged += (_, _) => ShowCategory();
        var reset = new LinkLabel { Text = "기본값으로 되돌리기", Dock = DockStyle.Bottom, Height = 28, TextAlign = ContentAlignment.MiddleLeft };
        reset.LinkClicked += (_, _) => store.Update(_ => new SnowConfig());
        side.Controls.Add(categories);
        side.Controls.Add(reset);

        var content = new Panel { Dock = DockStyle.Fill, Padding = new Padding(18, 14, 18, 14), AutoScroll = true };
        rows.Dock = DockStyle.Top;
        rows.AutoSize = true;
        rows.ColumnCount = 2;
        rows.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 190));
        rows.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        footer.Dock = DockStyle.Top;
        footer.AutoSize = true;
        footer.ForeColor = SystemColors.GrayText;
        footer.Padding = new Padding(0, 12, 0, 0);
        footer.MaximumSize = new Size(460, 0);
        content.Controls.Add(footer);
        content.Controls.Add(rows);

        Controls.Add(content);
        Controls.Add(new Label { Dock = DockStyle.Left, Width = 1, BackColor = SystemColors.ControlLight });
        Controls.Add(side);

        store.Changed += OnConfigChanged;
        FormClosed += (_, _) => store.Changed -= OnConfigChanged;
        categories.SelectedIndex = 0;
    }

    void DrawCategory(object? sender, DrawItemEventArgs e)
    {
        if (e.Index < 0) return;
        bool selected = (e.State & DrawItemState.Selected) != 0;
        using var back = new SolidBrush(selected ? SystemColors.Highlight : categories.BackColor);
        e.Graphics.FillRectangle(back, e.Bounds);
        TextRenderer.DrawText(e.Graphics, Categories[e.Index].Title, Font, e.Bounds with { X = e.Bounds.X + 8 },
                              selected ? SystemColors.HighlightText : SystemColors.ControlText,
                              TextFormatFlags.VerticalCenter | TextFormatFlags.Left);
    }

    void OnConfigChanged(SnowConfig config)
    {
        refreshing = true;
        foreach (var refresh in refreshers) refresh(config);
        refreshing = false;
    }

    void ShowCategory()
    {
        rows.SuspendLayout();
        foreach (Control c in rows.Controls.Cast<Control>().ToList()) c.Dispose();
        rows.Controls.Clear();
        rows.RowStyles.Clear();
        rows.RowCount = 0;
        refreshers.Clear();
        footer.Text = "";
        Categories[Math.Max(0, categories.SelectedIndex)].Build(this);
        OnConfigChanged(store.Current);
        rows.ResumeLayout();
    }

    // MARK: 행 만들기

    void AddRow(string title, Control control)
    {
        var label = new Label { Text = title, AutoSize = true, Anchor = AnchorStyles.Left, Margin = new Padding(0, 8, 8, 8) };
        control.Anchor = AnchorStyles.Left | AnchorStyles.Right;
        control.Margin = new Padding(0, 4, 0, 4);
        rows.RowCount++;
        rows.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        rows.Controls.Add(label, 0, rows.RowCount - 1);
        rows.Controls.Add(control, 1, rows.RowCount - 1);
    }

    void Toggle(string title, Func<SnowConfig, bool> get, Func<SnowConfig, bool, SnowConfig> set,
                Func<SnowConfig, bool>? enabled = null)
    {
        var box = new CheckBox { Text = title, AutoSize = true, Margin = new Padding(0, 6, 0, 6) };
        box.CheckedChanged += (_, _) =>
        {
            if (!refreshing) store.Update(c => set(c, box.Checked));
        };
        refreshers.Add(c =>
        {
            box.Checked = get(c);
            if (enabled is not null) box.Enabled = enabled(c);
        });
        rows.RowCount++;
        rows.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        rows.Controls.Add(box, 0, rows.RowCount - 1);
        rows.SetColumnSpan(box, 2);
    }

    /// 슬라이더와 직접 입력 칸. 화면에 보이는 값 = 실제 값 × factor (예: 0~1을 0~100%로 보이기)
    void Slider(string title, Func<SnowConfig, double> get, Func<SnowConfig, double, SnowConfig> set,
                double min, double max, string prefix = "", string unit = "", int decimals = 0, double factor = 1,
                Func<SnowConfig, bool>? enabled = null)
    {
        const int steps = 1000;
        var panel = new TableLayoutPanel { ColumnCount = 4, RowCount = 1, AutoSize = true, Height = 32 };
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 74));
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 30));
        var track = new TrackBar { Minimum = 0, Maximum = steps, TickStyle = TickStyle.None, Dock = DockStyle.Fill, AutoSize = false, Height = 28 };
        var number = new NumericUpDown
        {
            Minimum = (decimal)(min * factor),
            Maximum = (decimal)(max * factor),
            DecimalPlaces = decimals,
            Increment = (decimal)Math.Pow(10, -decimals),
            TextAlign = HorizontalAlignment.Right,
            Width = 70,
            Anchor = AnchorStyles.Left,
        };
        panel.Controls.Add(track, 0, 0);
        panel.Controls.Add(new Label { Text = prefix, AutoSize = true, Anchor = AnchorStyles.Left, ForeColor = SystemColors.GrayText }, 1, 0);
        panel.Controls.Add(number, 2, 0);
        panel.Controls.Add(new Label { Text = unit, AutoSize = true, Anchor = AnchorStyles.Left, ForeColor = SystemColors.GrayText }, 3, 0);

        track.ValueChanged += (_, _) =>
        {
            if (refreshing) return;
            double value = min + (max - min) * track.Value / steps;
            store.Update(c => set(c, Math.Round(value, Math.Max(decimals, 2))));
        };
        number.ValueChanged += (_, _) =>
        {
            if (refreshing) return;
            store.Update(c => set(c, Math.Clamp((double)number.Value / factor, min, max)));
        };
        refreshers.Add(c =>
        {
            double value = Math.Clamp(get(c), min, max);
            track.Value = (int)Math.Round((value - min) / (max - min) * steps);
            number.Value = Math.Clamp((decimal)Math.Round(value * factor, decimals), number.Minimum, number.Maximum);
            if (enabled is not null) panel.Enabled = enabled(c);
        });
        AddRow(title, panel);
    }

    void Choice<T>(string title, (string Label, T Value)[] options, Func<SnowConfig, T> get,
                   Func<SnowConfig, T, SnowConfig> set) where T : notnull
    {
        var combo = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 180, Anchor = AnchorStyles.Left };
        combo.Items.AddRange(options.Select(o => (object)o.Label).ToArray());
        combo.SelectedIndexChanged += (_, _) =>
        {
            if (!refreshing && combo.SelectedIndex >= 0) store.Update(c => set(c, options[combo.SelectedIndex].Value));
        };
        refreshers.Add(c => combo.SelectedIndex = Array.FindIndex(options, o => o.Value.Equals(get(c))));
        AddRow(title, combo);
        combo.Anchor = AnchorStyles.Left;
    }

    void ActionButton(string title, Action action)
    {
        var button = new Button { Text = title, AutoSize = true, Margin = new Padding(0, 10, 0, 4) };
        button.Click += (_, _) => action();
        rows.RowCount++;
        rows.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        rows.Controls.Add(button, 0, rows.RowCount - 1);
        rows.SetColumnSpan(button, 2);
    }

    // MARK: 카테고리

    void BuildSnow()
    {
        Toggle("눈 내리기", c => c.Snowing, (c, v) => c with { Snowing = v });
        Slider("눈의 양", c => c.FlakesPerSecond, (c, v) => c with { FlakesPerSecond = v }, 5, 300);
        Slider("눈송이 최소 크기", c => c.FlakeMinSize, (c, v) => c with { FlakeMinSize = v }, 1, 10, decimals: 1);
        Slider("눈송이 최대 크기", c => c.FlakeMaxSize, (c, v) => c with { FlakeMaxSize = v }, 1, 12, decimals: 1);
        Slider("떨어지는 속도", c => c.FallSpeed, (c, v) => c with { FallSpeed = v }, 0.3, 3, prefix: "×", decimals: 1);
        Slider("바람", c => c.Wind, (c, v) => c with { Wind = v }, -60, 60);
        Slider("쌓이는 속도", c => c.Accumulation, (c, v) => c with { Accumulation = v }, 0, 5, prefix: "×", decimals: 1);
        Slider("최대 쌓이는 높이", c => c.MaxPile, (c, v) => c with { MaxPile = v }, 20, 400, unit: "pt");
        ActionButton("쌓인 눈 모두 치우기", clearSnow);
    }

    void BuildMouse()
    {
        Toggle("커서로 쌓인 눈 밀기", c => c.PushPile, (c, v) => c with { PushPile = v });
        Slider("손 크기", c => c.HandRadius, (c, v) => c with { HandRadius = v }, 6, 60, unit: "pt", enabled: c => c.PushPile);
        Slider("밀어 모은 눈 최대 높이", c => c.HandMaxHeight, (c, v) => c with { HandMaxHeight = v }, 5, 150, unit: "pt",
               enabled: c => c.PushPile);
        Toggle("밀 때 눈가루 튀기기", c => c.SprayPowder, (c, v) => c with { SprayPowder = v }, enabled: c => c.PushPile);
        Toggle("떨어지는 눈도 커서에 날리기", c => c.MouseWindOnFlakes, (c, v) => c with { MouseWindOnFlakes = v });
        footer.Text = "클릭하지 않아도 커서를 쌓인 눈에 대기만 하면 눈이 밀립니다. 클릭은 평소처럼 아래 창으로 전달됩니다.";
    }

    void BuildLights()
    {
        Toggle("조명 켜기", c => c.LightsOn, (c, v) => c with { LightsOn = v });
        Toggle("다른 창 앞에 표시", c => c.LightsInFront, (c, v) => c with { LightsInFront = v });
        Choice("테마", [("클래식 전구", LightTheme.Classic), ("크리스마스 장식", LightTheme.Christmas)],
               c => c.LightTheme, (c, v) => c with { LightTheme = v });
        Slider("장식 크기", c => c.OrnamentScale, (c, v) => c with { OrnamentScale = v }, 0.6, 1.8, prefix: "×", decimals: 1,
               enabled: c => c.LightTheme == LightTheme.Christmas);
        Slider("전구 간격", c => c.BulbSpacing, (c, v) => c with { BulbSpacing = v }, 20, 120, unit: "pt");
        Slider("빛 번짐", c => c.LightBrightness, (c, v) => c with { LightBrightness = v }, 0, 1, unit: "%", factor: 100);
        Slider("깜빡임 속도", c => c.TwinkleSpeed, (c, v) => c with { TwinkleSpeed = v }, 0, 4, prefix: "×", decimals: 1);
        footer.Text = "크리스마스 장식: 산타, 막대사탕, 진저브레드 쿠키, 루돌프, 트리, 별, 선물상자, 종이 작은 전구와 번갈아 매달려 흔들립니다.";
    }

    void BuildDisplays()
    {
        foreach (var screen in Screen.AllScreens)
        {
            string id = screen.DeviceName;
            string name = id.Replace(@"\\.\DISPLAY", "디스플레이 ") + (screen.Primary ? " (주 모니터)" : "")
                          + $"  —  {screen.Bounds.Width} × {screen.Bounds.Height}";
            Toggle(name, c => !c.DisabledDisplays.Contains(id),
                   (c, on) => c with { DisabledDisplays = on ? c.DisabledDisplays.Where(d => d != id).ToArray() : [.. c.DisabledDisplays, id] });
        }
        footer.Text = "끈 모니터에는 눈과 조명이 모두 나타나지 않습니다.";
    }

    void BuildPerformance()
    {
        Choice("프레임", [("30 fps", 30), ("60 fps", 60)], c => c.FrameRate, (c, v) => c with { FrameRate = v });
        Slider("최대 눈송이 밀도 (100만 pt²당)", c => c.MaxFlakeDensity, (c, v) => c with { MaxFlakeDensity = v }, 200, 6000);
        footer.Text = "30 fps로 낮추면 눈이 내리는 동안 CPU 사용량이 가장 많이 줄어듭니다.";
    }
}
