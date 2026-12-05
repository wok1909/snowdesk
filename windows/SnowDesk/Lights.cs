using System.Numerics;
using Vortice.Direct2D1;
using Vortice.Mathematics;

namespace SnowDesk;

/// 화면 위쪽에 매다는 조명. 다른 창 앞이나 뒤에 둘 수 있도록 눈과 다른 창(화면 위쪽 띠)에 그린다.
/// 좌표는 장면 좌표(DIP, 원점 왼쪽 아래). (Mac판 Lights.swift를 옮긴 것)
sealed class LightsScene : IDisposable
{
    readonly Gpu gpu;
    readonly float width, height;
    SnowConfig config;
    double time;

    static readonly Color4[] Palette =
    [
        new(1, 0.22f, 0.2f, 1),
        new(0.25f, 0.95f, 0.35f, 1),
        new(1, 0.8f, 0.2f, 1),
        new(0.3f, 0.6f, 1, 1),
        new(1, 0.4f, 0.85f, 1),
    ];
    static readonly Color4 WireColor = new(0.08f, 0.22f, 0.1f, 1);
    static readonly Color4 SocketColor = new(0.1f, 0.25f, 0.12f, 1);
    static readonly Color4 WarmGlow = new(1, 0.85f, 0.6f, 1);

    // 비트맵 (색마다 하나씩 미리 만든다)
    readonly ID2D1Bitmap1[] bulbBitmaps;
    readonly ID2D1Bitmap1[] glowBitmaps;
    readonly ID2D1Bitmap1 warmGlowBitmap;
    readonly ID2D1Bitmap1 highlight;
    readonly Dictionary<Ornament, ID2D1Bitmap1> ornamentBitmaps = [];
    readonly Dictionary<Ornament, ID2D1Bitmap1> spotBitmaps = [];

    ID2D1PathGeometry? wire;

    /// 깜빡이는 전구 하나: 기다림 → 어두워짐 → 기다림 → 밝아짐을 반복한다
    sealed class Bulb
    {
        public float X, Y, Angle, Scale;
        public int Color;
        public float Wait1, Fade1, Wait2, Fade2, Low;

        public float Alpha(double t)
        {
            double cycle = Wait1 + Fade1 + Wait2 + Fade2;
            float u = (float)(t % cycle);
            if (u < Wait1) return 1;
            u -= Wait1;
            if (u < Fade1) return 1 + (Low - 1) * u / Fade1;
            u -= Fade1;
            if (u < Wait2) return Low;
            u -= Wait2;
            return Low + (1 - Low) * u / Fade2;
        }
    }

    /// 짧은 끈에 매달려 진자처럼 흔들리는 장식
    sealed class Hanging
    {
        public Ornament Kind;
        public float X, Y, Angle;
        public float Amplitude, Period, Phase;
        /// 루돌프 코·별이 밝아지는 시간, 어두워지는 시간
        public float Rise, Fall;
        public float Swing(double t) => Amplitude * MathF.Sin((float)(2 * Math.PI * t / Period) + Phase);

        public float SpotAlpha(double t)
        {
            float u = (float)((t + Phase) % (Rise + Fall));
            return u < Rise ? 0.25f + 0.75f * u / Rise : 1 - 0.75f * (u - Rise) / Fall;
        }
    }

    readonly List<Bulb> bulbs = [];
    readonly List<Hanging> hangings = [];

    public LightsScene(Gpu gpu, float width, float height, SnowConfig config)
    {
        this.gpu = gpu;
        this.width = width;
        this.height = height;
        this.config = config;

        bulbBitmaps = Palette.Select(MakeBulb).ToArray();
        glowBitmaps = Palette.Select(MakeGlow).ToArray();
        warmGlowBitmap = MakeGlow(WarmGlow);
        highlight = gpu.MakeBitmap(24, 32, (x, y) =>
        {
            float d = Vector2.Distance(new Vector2(x, y), new Vector2(12, 16)) / 14;
            return new Vector4(1, 1, 1, 0.85f * MathF.Max(0, 1 - d));
        });
        foreach (var kind in Ornaments.All)
        {
            ornamentBitmaps[kind] = gpu.Render(Ornaments.Size(kind), 3, c => Ornaments.Draw(kind, c));
            if (Ornaments.GlowSpot(kind) is { } spot) spotBitmaps[kind] = MakeGlow(spot.Color);
        }
        Build();
    }

    /// 흰색 방사형 빛에 색을 입힌 것 (가운데 0.9 → 1/4 지점 0.4 → 가장자리 0)
    ID2D1Bitmap1 MakeGlow(Color4 color) => gpu.MakeBitmap(64, 64, (x, y) =>
    {
        float d = Vector2.Distance(new Vector2(x, y), new Vector2(32, 32)) / 32;
        float a = d < 0.25f ? 0.9f - 0.5f * d / 0.25f : MathF.Max(0, 0.4f * (1 - (d - 0.25f) / 0.75f));
        return new Vector4(color.R, color.G, color.B, a);
    });

    /// 둥근 전구. 왼쪽 위가 밝은 방사형 음영에 색을 곱한다. (그림 24×36pt를 2배 픽셀로)
    ID2D1Bitmap1 MakeBulb(Color4 color) => gpu.MakeBitmap(48, 72, (px, py) =>
    {
        float x = px / 2, y = py / 2;
        const float cx = 12, cy = 17.5f, rx = 9, ry = 15.5f;
        float e = MathF.Sqrt(((x - cx) / rx) * ((x - cx) / rx) + ((y - cy) / ry) * ((y - cy) / ry));
        float coverage = Math.Clamp((1 - e) * rx * 2 + 0.5f, 0, 1);
        float t = Vector2.Distance(new Vector2(x, y), new Vector2(9, 22)) / 22;
        float shade = t < 0.5f ? 1 - 0.15f * t / 0.5f : 0.85f - 0.3f * MathF.Min(1, (t - 0.5f) / 0.5f);
        return new Vector4(color.R * shade, color.G * shade, color.B * shade, coverage);
    });

    public void ApplyConfig(SnowConfig next)
    {
        var old = config;
        config = next;
        if (old.BulbSpacing != next.BulbSpacing || old.LightTheme != next.LightTheme
            || old.OrnamentScale != next.OrnamentScale)
        {
            Build();
        }
    }

    public bool Visible => config.LightsOn;

    // MARK: 조명 배치

    void Build()
    {
        bulbs.Clear();
        hangings.Clear();
        wire?.Dispose();

        // 화면 맨 위에서 2pt 아래에 전선을 건다
        float top = height - 2;
        // 전선은 span 간격으로 매달린 포물선들
        int segments = Math.Max(1, (int)MathF.Round(width / 240));
        float span = width / segments;
        const float sag = 24;
        (float Y, float Angle) Curve(float x)
        {
            float t = x % span / span;
            float y = top - 4 * sag * t * (1 - t);
            float slope = -4 * sag * (1 - 2 * t) / span;
            return (y, MathF.Atan(slope));
        }

        wire = gpu.D2D.CreatePathGeometry();
        using (var sink = wire.Open())
        {
            sink.BeginFigure(new Vector2(0, top), FigureBegin.Hollow);
            for (float x = 0; x <= width; x += 3) sink.AddLine(new Vector2(x, Curve(x).Y));
            sink.EndFigure(FigureEnd.Open);
            sink.Close();
        }

        // 크리스마스 테마는 장식과 작은 전구를 번갈아 매단다. 장식 종류는 섞어서 고르게 돌린다.
        bool christmas = config.LightTheme == LightTheme.Christmas;
        float spacing = (float)config.BulbSpacing * (christmas ? MathF.Max(1, (float)config.OrnamentScale * 0.8f) : 1);
        var bag = new Stack<Ornament>();
        int index = 0;
        var rng = Random.Shared;
        float R(float lo, float hi) => lo + rng.NextSingle() * (hi - lo);
        for (float x = spacing / 2; x < width; x += spacing, index++)
        {
            var (y, angle) = Curve(x);
            if (christmas && index % 2 == 0)
            {
                if (bag.Count == 0)
                    foreach (var kind in Ornaments.All.OrderBy(_ => rng.Next())) bag.Push(kind);
                hangings.Add(new Hanging
                {
                    Kind = bag.Pop(), X = x, Y = y, Angle = angle,
                    Amplitude = R(0.08f, 0.16f), Period = R(1.4f, 2.2f), Phase = R(0, 2 * MathF.PI),
                    Rise = R(0.4f, 0.8f), Fall = R(0.4f, 0.8f),
                });
            }
            else
            {
                bulbs.Add(new Bulb
                {
                    X = x, Y = y, Angle = angle, Scale = christmas ? 0.8f : 1, Color = index % Palette.Length,
                    Wait1 = R(0.4f, 3), Fade1 = R(0.08f, 0.4f), Wait2 = R(0.1f, 0.8f), Fade2 = R(0.08f, 0.4f),
                    Low = R(0.25f, 0.5f),
                });
            }
        }
    }

    public void Update(float dt)
    {
        time += dt * config.TwinkleSpeed;
    }

    // MARK: 그리기

    static Vortice.RawRectF Box(float cx, float cy, float w, float h) =>
        new(cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2);

    void Sprite(ID2D1DeviceContext ctx, ID2D1Bitmap1 bitmap, Vortice.RawRectF rect, float opacity) =>
        ctx.DrawBitmap(bitmap, rect, opacity, InterpolationMode.Linear, null, null);

    /// 깊이 순서: 빛 번짐(뒤) → 전선 → 전구·장식 → 반짝이는 점(앞)
    public void Draw(ID2D1DeviceContext ctx, Matrix3x2 flip)
    {
        float brightness = (float)config.LightBrightness;
        float ornamentScale = (float)config.OrnamentScale;

        Matrix3x2 BulbMatrix(Bulb b) =>
            Matrix3x2.CreateScale(b.Scale) * Matrix3x2.CreateRotation(b.Angle) * Matrix3x2.CreateTranslation(b.X, b.Y) * flip;
        Matrix3x2 HangMatrix(Hanging h) =>
            Matrix3x2.CreateRotation(h.Swing(time) + h.Angle) * Matrix3x2.CreateTranslation(h.X, h.Y) * flip;
        SizeF OrnamentSize(Hanging h)
        {
            var s = Ornaments.Size(h.Kind);
            return new SizeF(s.Width * ornamentScale, s.Height * ornamentScale);
        }

        // 빛 번짐
        if (brightness > 0)
        {
            ctx.PrimitiveBlend = PrimitiveBlend.Add;
            foreach (var b in bulbs)
            {
                ctx.Transform = BulbMatrix(b);
                Sprite(ctx, glowBitmaps[b.Color], Box(0, -14, 48, 48), brightness * b.Alpha(time));
            }
            foreach (var h in hangings)
            {
                var size = OrnamentSize(h);
                ctx.Transform = HangMatrix(h);
                Sprite(ctx, warmGlowBitmap, Box(0, -6 - size.Height / 2, size.Width * 1.9f, size.Width * 1.9f),
                       brightness * 0.35f);
            }
            ctx.PrimitiveBlend = PrimitiveBlend.SourceOver;
        }

        // 전선
        ctx.Transform = flip;
        gpu.Brush.Color = WireColor;
        gpu.Brush.Opacity = 1;
        ctx.DrawGeometry(wire!, gpu.Brush, 2);

        // 전구와 장식
        foreach (var b in bulbs)
        {
            ctx.Transform = BulbMatrix(b);
            gpu.Brush.Color = SocketColor;
            ctx.FillRectangle(Box(0, -3, 6, 6), gpu.Brush);
            float alpha = b.Alpha(time);
            Sprite(ctx, bulbBitmaps[b.Color], Box(0, -13, 10, 15), alpha);
            Sprite(ctx, highlight, Box(-1.5f, -11, 4, 6), alpha);
        }
        foreach (var h in hangings)
        {
            var size = OrnamentSize(h);
            ctx.Transform = HangMatrix(h);
            gpu.Brush.Color = WireColor;
            ctx.FillRectangle(new Vortice.RawRectF(-0.5f, -6, 0.5f, 0), gpu.Brush);
            Sprite(ctx, ornamentBitmaps[h.Kind],
                   new Vortice.RawRectF(-size.Width / 2, -5 - size.Height, size.Width / 2, -5), 1);
        }

        // 루돌프 코·별의 빛
        ctx.PrimitiveBlend = PrimitiveBlend.Add;
        foreach (var h in hangings)
        {
            if (Ornaments.GlowSpot(h.Kind) is not { } spot) continue;
            var box = Ornaments.Size(h.Kind);
            float px = (spot.Point.X - box.Width / 2) * ornamentScale;
            float py = -5 - (box.Height - spot.Point.Y) * ornamentScale;
            ctx.Transform = HangMatrix(h);
            Sprite(ctx, spotBitmaps[h.Kind], Box(px, py, 22 * ornamentScale, 22 * ornamentScale), h.SpotAlpha(time));
        }
        ctx.PrimitiveBlend = PrimitiveBlend.SourceOver;
    }

    public void Dispose()
    {
        wire?.Dispose();
        foreach (var b in bulbBitmaps) b.Dispose();
        foreach (var b in glowBitmaps) b.Dispose();
        warmGlowBitmap.Dispose();
        highlight.Dispose();
        foreach (var b in ornamentBitmaps.Values) b.Dispose();
        foreach (var b in spotBitmaps.Values) b.Dispose();
    }
}
