using System.Diagnostics;
using System.Numerics;
using Vortice.Direct2D1;
using Vortice.Mathematics;
using static SnowDesk.Native;

namespace SnowDesk;

/// 화면을 덮는 투명 창. 클릭은 아래 창으로 통과하고, 포커스를 가져가지 않으며, Alt+Tab에도 나오지 않는다.
/// 내용은 DirectComposition으로 붙인 스왑체인이 그린다 (WS_EX_NOREDIRECTIONBITMAP).
sealed class OverlayWindow : NativeWindow, IDisposable
{
    public readonly Rectangle Bounds;

    public OverlayWindow(Rectangle bounds)
    {
        Bounds = bounds;
        CreateHandle(new CreateParams
        {
            Caption = "SnowDesk",
            X = bounds.X,
            Y = bounds.Y,
            Width = bounds.Width,
            Height = bounds.Height,
            Style = WS_POPUP,
            ExStyle = WS_EX_NOREDIRECTIONBITMAP | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_TRANSPARENT
                      | WS_EX_LAYERED | WS_EX_NOACTIVATE,
        });
        SetLayeredWindowAttributes(Handle, 0, 255, LWA_ALPHA);
        ShowWindow(Handle, SW_SHOWNOACTIVATE);
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == WM_MOUSEACTIVATE)
        {
            m.Result = MA_NOACTIVATE;
            return;
        }
        base.WndProc(ref m);
    }

    public void BringToFront() =>
        SetWindowPos(Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);

    /// 다른 창들 뒤, 바탕화면 아이콘 바로 위에 둔다
    public void SendBehindWindows()
    {
        SetWindowPos(Handle, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        var desktop = DesktopIconHost();
        if (desktop == IntPtr.Zero) return;
        // insertAfter 창의 바로 뒤에 놓이므로, 바탕화면 창의 바로 앞 창을 넘긴다
        var above = GetWindow(desktop, GW_HWNDPREV);
        if (above != IntPtr.Zero && above != Handle)
            SetWindowPos(Handle, above, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }

    public void Dispose() => DestroyHandle();
}

/// 모니터 하나에 대한 정보
sealed record Display(string Id, Rectangle Bounds, Rectangle WorkArea, float Scale, bool Primary)
{
    public static List<Display> All() =>
        Screen.AllScreens.Select(s => new Display(s.DeviceName, s.Bounds, s.WorkingArea, ScaleFor(s.Bounds), s.Primary))
            .ToList();
}

/// 켜진 모니터마다 눈 창(화면 전체)과 조명 창(화면 위쪽 띠)을 만들고, 그리기 스레드에서 매 프레임 그린다.
///
/// 창은 UI 스레드가 만들고 지운다. Direct3D·Direct2D 객체와 장면은 모두 그리기 스레드 안에서만 만들고 쓴다.
/// 모니터 구성이나 켠 모니터가 바뀌면 그리기 스레드를 멈추고 통째로 다시 만든다.
sealed class OverlayManager : IDisposable
{
    const float LightsHeight = 140;

    sealed class Slot
    {
        public required Display Display;
        public required OverlayWindow SnowWindow;
        public required OverlayWindow LightsWindow;
    }

    readonly List<Slot> slots = [];
    Thread? thread;
    volatile bool running;
    volatile SnowConfig config;
    int clearRequests;
    string[] builtFor = [];
    readonly SynchronizationContext ui;

    /// 그리기 스레드에서 오류가 나서 멈췄을 때 (UI 스레드에서 불린다)
    public event Action<Exception>? Failed;

    public OverlayManager(SnowConfig config)
    {
        this.config = config;
        ui = SynchronizationContext.Current ?? new SynchronizationContext();
    }

    public void Build()
    {
        Stop();
        var cfg = config;
        builtFor = cfg.DisabledDisplays;
        foreach (var display in Display.All().Where(d => !cfg.DisabledDisplays.Contains(d.Id)))
        {
            var b = display.Bounds;
            var lightsBounds = new Rectangle(b.X, b.Y, b.Width, (int)MathF.Ceiling(LightsHeight * display.Scale));
            // 눈송이가 조명 앞에 오도록 눈 창을 나중에 만든다
            var lights = new OverlayWindow(lightsBounds);
            var snow = new OverlayWindow(b);
            slots.Add(new Slot { Display = display, SnowWindow = snow, LightsWindow = lights });
        }
        ApplyZOrder();
        running = true;
        var jobs = slots.Select(s => (s.Display, Snow: s.SnowWindow.Handle, SnowBounds: s.SnowWindow.Bounds,
                                      Lights: s.LightsWindow.Handle, LightsBounds: s.LightsWindow.Bounds)).ToList();
        thread = new Thread(() => RenderLoop(jobs)) { IsBackground = true, Name = "SnowDesk 그리기" };
        thread.Start();
    }

    void Stop()
    {
        running = false;
        thread?.Join();
        thread = null;
        foreach (var slot in slots)
        {
            slot.SnowWindow.Dispose();
            slot.LightsWindow.Dispose();
        }
        slots.Clear();
    }

    public void Apply(SnowConfig next)
    {
        var old = config;
        config = next;
        if (!next.DisabledDisplays.SequenceEqual(builtFor))
        {
            Build();
            return;
        }
        if (old.LightsInFront != next.LightsInFront) ApplyZOrder();
    }

    /// 조명 창을 다른 창 앞이나 뒤에 놓는다. 눈 창은 항상 맨 앞.
    public void ApplyZOrder()
    {
        foreach (var slot in slots)
        {
            if (config.LightsInFront) slot.LightsWindow.BringToFront();
            else slot.LightsWindow.SendBehindWindows();
            slot.SnowWindow.BringToFront();
        }
    }

    public void ClearSnow() => Interlocked.Increment(ref clearRequests);

    // MARK: 그리기 스레드

    sealed class SnowView(Display display, SwapSurface surface, SnowScene scene) : IDisposable
    {
        public readonly Display Display = display;
        public readonly SwapSurface Surface = surface;
        public readonly SnowScene Scene = scene;
        public ID2D1Bitmap1? FlakeBitmap;
        public int DrawnPileVersion = -1;
        public ID2D1PathGeometry? PileFill, PileEdge;

        public void Dispose()
        {
            PileFill?.Dispose();
            PileEdge?.Dispose();
            Surface.Dispose();
        }
    }

    sealed class LightsView(SwapSurface surface, LightsScene scene) : IDisposable
    {
        public readonly SwapSurface Surface = surface;
        public readonly LightsScene Scene = scene;
        public bool Cleared;

        public void Dispose()
        {
            Scene.Dispose();
            Surface.Dispose();
        }
    }

    void RenderLoop(List<(Display Display, IntPtr Snow, Rectangle SnowBounds, IntPtr Lights, Rectangle LightsBounds)> jobs)
    {
        timeBeginPeriod(1);
        Gpu? gpu = null;
        var snowViews = new List<SnowView>();
        var lightsViews = new List<LightsView>();
        try
        {
            gpu = new Gpu();
            var cfg = config;
            foreach (var job in jobs)
            {
                var d = job.Display;
                var surface = new SwapSurface(gpu, job.Snow, job.SnowBounds.Width, job.SnowBounds.Height, d.Scale);
                // 작업 표시줄이 아래에 있으면 쌓인 눈은 그 윗변에서 시작한다
                float groundY = Math.Max(0, d.Bounds.Bottom - d.WorkArea.Bottom) / d.Scale;
                var scene = new SnowScene(surface.Width, surface.Height, groundY) { Config = cfg };
                snowViews.Add(new SnowView(d, surface, scene) { FlakeBitmap = MakeFlakeBitmap(gpu) });

                var lightsSurface = new SwapSurface(gpu, job.Lights, job.LightsBounds.Width, job.LightsBounds.Height, d.Scale);
                lightsViews.Add(new LightsView(lightsSurface,
                                               new LightsScene(gpu, lightsSurface.Width, lightsSurface.Height, cfg)));
            }

            var clock = Stopwatch.StartNew();
            double lastSnow = 0, lastLights = 0;
            int clearsSeen = Volatile.Read(ref clearRequests);
            while (running)
            {
                var next = config;
                if (!ReferenceEquals(next, cfg))
                {
                    cfg = next;
                    foreach (var v in snowViews) v.Scene.Config = cfg;
                    foreach (var v in lightsViews)
                    {
                        v.Scene.ApplyConfig(cfg);
                        v.Cleared = false;
                    }
                }
                int clears = Volatile.Read(ref clearRequests);
                if (clears != clearsSeen)
                {
                    clearsSeen = clears;
                    foreach (var v in snowViews) v.Scene.ClearPile();
                }

                double now = clock.Elapsed.TotalSeconds;
                bool drewAny = false;

                // 눈: 설정한 프레임으로. 바뀐 것이 없으면 그리지 않는다.
                double snowInterval = 1.0 / Math.Max(1, cfg.FrameRate) - 0.002;
                if (now - lastSnow >= snowInterval)
                {
                    float dt = (float)Math.Min(now - lastSnow, 0.05);
                    lastSnow = now;
                    GetCursorPos(out var cursor);
                    foreach (var v in snowViews)
                    {
                        var b = v.Display.Bounds;
                        var p = new Vector2((cursor.X - b.X) / v.Display.Scale, v.Surface.Height - (cursor.Y - b.Y) / v.Display.Scale);
                        v.Scene.Update(dt, p);
                        if (v.Scene.IsAnimating | v.Scene.ConsumeVisualChange())
                        {
                            DrawSnow(gpu, v);
                            drewAny = true;
                        }
                    }
                }

                // 조명: 30fps면 충분하다
                if (now - lastLights >= 1.0 / 30 - 0.002)
                {
                    float dt = (float)Math.Min(now - lastLights, 0.1);
                    lastLights = now;
                    foreach (var v in lightsViews)
                    {
                        if (!v.Scene.Visible)
                        {
                            if (v.Cleared) continue;
                            v.Surface.Begin(gpu.Ctx);
                            v.Surface.End(gpu.Ctx);
                            v.Cleared = true;
                            continue;
                        }
                        v.Scene.Update(dt);
                        v.Surface.Begin(gpu.Ctx);
                        v.Scene.Draw(gpu.Ctx, v.Surface.Flip);
                        v.Surface.End(gpu.Ctx);
                        drewAny = true;
                    }
                }

                // 화면 갱신 주기에 맞춰 쉰다. 아무것도 안 그렸으면 조금 더 길게 쉰다.
                var before = clock.Elapsed.TotalSeconds;
                if (drewAny) DwmFlush();
                if (clock.Elapsed.TotalSeconds - before < 0.003) Thread.Sleep(drewAny ? 4 : 15);
            }
        }
        catch (Exception e)
        {
            Log.Write("그리기 오류", e);
            running = false;
            ui.Post(_ => Failed?.Invoke(e), null);
        }
        finally
        {
            foreach (var v in snowViews)
            {
                v.FlakeBitmap?.Dispose();
                v.Dispose();
            }
            foreach (var v in lightsViews) v.Dispose();
            gpu?.Dispose();
            timeEndPeriod(1);
        }
    }

    /// 가장자리가 부드러운 흰 점 (가운데 40%까지는 꽉 차고 바깥으로 흐려진다)
    static ID2D1Bitmap1 MakeFlakeBitmap(Gpu gpu) => gpu.MakeBitmap(32, 32, (x, y) =>
    {
        float d = Vector2.Distance(new Vector2(x, y), new Vector2(16, 16)) / 16;
        float t = Math.Clamp((d - 0.4f) / 0.6f, 0, 1);
        return new Vector4(1, 1, 1, 1 - t * t * (3 - 2 * t));
    });

    static readonly Color4 SnowColor = new(0.96f, 0.975f, 1, 0.98f);
    static readonly Color4 SnowEdge = new(0.75f, 0.84f, 1, 0.8f);

    static void DrawSnow(Gpu gpu, SnowView v)
    {
        var ctx = gpu.Ctx;
        v.Surface.Begin(ctx);

        // 쌓인 눈: 높이가 바뀌었을 때만 도형을 다시 만든다
        var ground = v.Scene.Ground;
        if (v.DrawnPileVersion != v.Scene.PileVersion)
        {
            v.DrawnPileVersion = v.Scene.PileVersion;
            v.PileFill?.Dispose();
            v.PileEdge?.Dispose();
            (v.PileFill, v.PileEdge) = PileGeometry(gpu, ground);
        }
        gpu.Brush.Opacity = 1;
        gpu.Brush.Color = SnowColor;
        ctx.FillGeometry(v.PileFill!, gpu.Brush);
        // 눈 표면에 얇은 푸른 그늘을 둘러 입체감을 준다
        gpu.Brush.Color = SnowEdge;
        ctx.Transform = Matrix3x2.CreateTranslation(0, -0.6f) * v.Surface.Flip;
        ctx.DrawGeometry(v.PileEdge!, gpu.Brush, 1.2f);
        ctx.Transform = v.Surface.Flip;

        // 눈송이
        var bitmap = v.FlakeBitmap!;
        foreach (ref readonly var f in v.Scene.Flakes)
        {
            float r = f.Size / 2;
            ctx.DrawBitmap(bitmap, new Vortice.RawRectF(f.Pos.X - r, f.Pos.Y - r, f.Pos.X + r, f.Pos.Y + r),
                           f.Alpha, InterpolationMode.Linear, null, null);
        }

        v.Surface.End(ctx);
    }

    /// 높이가 0.3pt 이상인 칸이 이어진 구간마다 산 모양 도형 하나 (채우기용 닫힌 도형, 윗면 선)
    static (ID2D1PathGeometry Fill, ID2D1PathGeometry Edge) PileGeometry(Gpu gpu, SnowSurface surface)
    {
        var fill = gpu.D2D.CreatePathGeometry();
        var edge = gpu.D2D.CreatePathGeometry();
        using var fillSink = fill.Open();
        using var edgeSink = edge.Open();
        var h = surface.DrawHeights;
        float baseY = surface.BaseY;
        int n = surface.Count;
        int i = 0;
        var points = new List<Vector2>();
        while (i < n)
        {
            if (h[i] < 0.3f)
            {
                i++;
                continue;
            }
            points.Clear();
            int start = i;
            while (i < n && h[i] >= 0.3f)
            {
                points.Add(new Vector2(surface.ColumnCenter(i), baseY + h[i]));
                i++;
            }
            float x0 = surface.OriginX + start * SnowSurface.ColWidth;
            float x1 = surface.OriginX + i * SnowSurface.ColWidth;

            fillSink.BeginFigure(new Vector2(x0, baseY), FigureBegin.Filled);
            fillSink.AddLine(new Vector2(x0, points[0].Y));
            fillSink.AddLines(points.ToArray());
            fillSink.AddLine(new Vector2(x1, points[^1].Y));
            fillSink.AddLine(new Vector2(x1, baseY));
            fillSink.EndFigure(FigureEnd.Closed);

            edgeSink.BeginFigure(new Vector2(x0, points[0].Y), FigureBegin.Hollow);
            edgeSink.AddLines(points.ToArray());
            edgeSink.AddLine(new Vector2(x1, points[^1].Y));
            edgeSink.EndFigure(FigureEnd.Open);
        }
        fillSink.Close();
        edgeSink.Close();
        return (fill, edge);
    }

    public void Dispose() => Stop();
}
