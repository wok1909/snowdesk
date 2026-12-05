using System.Numerics;
using System.Runtime.InteropServices;

namespace SnowDesk;

/// 내리는 눈송이 하나. 좌표는 장면 좌표(DIP, 원점 왼쪽 아래).
struct Flake
{
    public Vector2 Pos;
    public Vector2 Vel;
    public float Fall;
    public float Phase;
    public float Size;
    public float Alpha;
    public float Mass;
    /// 하늘에서 내려온 눈(true)인지, 손에서 튄 눈가루(false)인지
    public bool Fresh;
}

/// 한 화면(모니터)의 눈과 쌓인 눈을 담당한다. 조명은 LightsScene이 따로 맡는다.
///
/// 쌓인 눈은 SnowSurface 단위다. 지금은 화면 바닥(작업 표시줄 바로 위) 하나.
/// 마우스는 칸의 눈을 덜어 옆 칸으로 옮기고, 화면 밖으로 옮겨진 눈은 사라진다.
/// (Mac판 SnowScene.swift에서 제설기·눈사람·창 위의 눈을 뺀 1단계)
sealed class SnowScene
{
    public readonly float Width, Height;

    SnowConfig config = new();
    public SnowConfig Config
    {
        get => config;
        set
        {
            var old = config;
            config = value;
            visualChange = true;
            if (old.MaxPile > config.MaxPile) Ground.Unsettled = true;
        }
    }

    // MARK: 쌓인 눈

    /// 이웃 칸과의 높이 차가 이보다 크면 흘러내린다 (칸 폭 2pt 기준, 약 45도)
    const float ReposeLimit = 2.0f;
    public readonly SnowSurface Ground;
    int frameCount;
    /// 쌓인 눈 그리기 데이터가 바뀔 때마다 증가 (그리는 쪽이 도형을 다시 만들지 판단)
    public int PileVersion { get; private set; }

    // MARK: 눈송이

    readonly List<Flake> flakes = [];
    double spawnCarry;
    public ReadOnlySpan<Flake> Flakes => CollectionsMarshal.AsSpan(flakes);

    // MARK: 마우스

    Vector2? lastMouse;
    Vector2 mouseVel;

    /// 마지막으로 그린 뒤 화면이 바뀌었는지
    bool visualChange = true;

    /// groundY: 쌓인 눈의 바닥 높이 (작업 표시줄이 아래에 있으면 그 윗변)
    public SnowScene(float width, float height, float groundY)
    {
        Width = width;
        Height = height;
        Ground = new SnowSurface(0, groundY, width + SnowSurface.ColWidth, spills: false);
    }

    public void ClearPile()
    {
        Ground.Clear();
    }

    /// 매 프레임 움직이는 것이 있음: 눈송이, 흘러내리는 눈
    public bool IsAnimating => flakes.Count > 0 || Ground.Unsettled;

    public bool ConsumeVisualChange()
    {
        bool changed = visualChange;
        visualChange = false;
        return changed;
    }

    static float Rand(float lo, float hi) => lo + Random.Shared.NextSingle() * (hi - lo);

    // MARK: 프레임 루프

    /// cursor: 장면 좌표의 커서 위치
    public void Update(float dt, Vector2 cursor)
    {
        dt = MathF.Min(dt, 1f / 20);
        frameCount++;

        UpdateMouse(dt, cursor);
        if (config.Snowing) SpawnFlakes(dt);
        UpdateFlakes(dt);

        if (Ground.Unsettled) Ground.Relax(ReposeLimit, frameCount);
        if (Ground.Dirty)
        {
            Ground.Upload();
            PileVersion++;
            visualChange = true;
        }
    }

    // MARK: 눈송이

    void MakeFlake(Vector2 p, Vector2? vel, float s, float mass, bool fresh)
    {
        int limit = (int)(config.MaxFlakeDensity * Width * Height / 1_000_000);
        if (flakes.Count >= limit) return;
        float fall = (28 + s * 13) * (float)config.FallSpeed;
        flakes.Add(new Flake
        {
            Pos = p,
            Vel = vel ?? new Vector2(0, -fall),
            Fall = fall,
            Phase = Rand(0, 2 * MathF.PI),
            Size = s,
            Alpha = fresh ? Rand(0.55f, 1) : 0.95f,
            Mass = mass,
            Fresh = fresh,
        });
    }

    void SpawnFlakes(float dt)
    {
        spawnCarry += config.FlakesPerSecond * (Width / 1000) * dt;
        float lo = (float)Math.Min(config.FlakeMinSize, config.FlakeMaxSize);
        float hi = (float)Math.Max(config.FlakeMinSize, config.FlakeMaxSize);
        while (spawnCarry >= 1)
        {
            spawnCarry -= 1;
            float s = Rand(lo, hi);
            MakeFlake(new Vector2(Rand(-20, Width + 20), Height + 8), null, s, s * 0.5f, fresh: true);
        }
    }

    /// 손이 밀어낸 눈 일부를 가루로 흩날린다. 가루도 질량을 가지고 다시 쌓인다.
    void Spray(float mass, Vector2 p, float dir, float power)
    {
        if (mass <= 0.05f) return;
        int count = Math.Min((int)(mass / 0.5f) + 1, 10);
        for (int k = 0; k < count; k++)
        {
            var vel = new Vector2(dir * Rand(30, 140) * power + mouseVel.X * 0.15f, Rand(90, 230) * power);
            MakeFlake(p, vel, Rand(1.5f, 3.5f), mass / count, fresh: false);
        }
    }

    void UpdateFlakes(float dt)
    {
        float wind = (float)config.Wind;
        float k = MathF.Min(1, 2.8f * dt);
        float accumulation = (float)config.Accumulation;
        float cap = (float)config.MaxPile;

        // 커서 바람은 옵션이 켜져 있고 커서가 움직일 때만 계산한다
        Vector2? mouse = config.MouseWindOnFlakes && lastMouse is { } m && mouseVel.Length() > 40 ? m : null;

        var span = CollectionsMarshal.AsSpan(flakes);
        int count = span.Length;
        int i = 0;
        while (i < count)
        {
            ref var f = ref span[i];
            f.Phase += dt * 1.4f;
            var target = new Vector2(MathF.Sin(f.Phase) * f.Fall * 0.35f + wind, -f.Fall);
            f.Vel += (target - f.Vel) * k;

            if (mouse is { } mp)
            {
                float d = Vector2.Distance(f.Pos, mp);
                if (d < 90) f.Vel += mouseVel * ((1 - d / 90) * MathF.Min(1, 6 * dt) * 0.6f);
            }

            f.Pos += f.Vel * dt;

            bool done = false;
            if (f.Pos.X < -40 || f.Pos.X > Width + 40)
            {
                done = true;
            }
            else if (f.Vel.Y < 0 && f.Pos.Y <= Ground.BaseY + Ground.HeightAt(f.Pos.X) + f.Size * 0.3f)
            {
                float amount = f.Mass;
                if (f.Fresh)
                {
                    // 최대 높이의 80%까지는 그대로 쌓이고, 그 위에서 줄어들어 최대 높이에서 멈춘다
                    float room = (cap - Ground.HeightAt(f.Pos.X)) / (cap * 0.2f);
                    amount *= accumulation * Math.Clamp(room, 0, 1);
                }
                Ground.Deposit(amount, f.Pos.X, spread: 2);
                done = true;
            }

            if (done)
            {
                span[i] = span[count - 1];
                count--;
            }
            else
            {
                i++;
            }
        }
        flakes.RemoveRange(count, flakes.Count - count);
    }

    // MARK: 마우스로 쌓인 눈 만지기

    void UpdateMouse(float dt, Vector2 p)
    {
        float r = (float)config.HandRadius;
        bool inside = p.X >= -r && p.X <= Width + r && p.Y >= -r && p.Y <= Height + r;

        var previous = lastMouse;
        if (previous is { } prev && inside)
        {
            var v = (p - prev) / dt;
            mouseVel = mouseVel * 0.5f + v * 0.5f;
        }
        else
        {
            mouseVel = Vector2.Zero;
        }
        lastMouse = inside ? p : null;

        if (!config.PushPile || !inside) return;

        // 빠르게 움직여도 눈을 건너뛰지 않도록 이전 위치부터 경로를 따라 훑는다
        var from = previous ?? p;
        float distance = Vector2.Distance(from, p);
        int steps = Math.Max(1, (int)(distance / (r * 0.5f)));
        float dirX = MathF.Abs(mouseVel.X) > 60 ? MathF.Sign(mouseVel.X) : 0;
        float lowest = MathF.Min(from.Y, p.Y) - r;
        var surface = Ground;
        if (lowest >= surface.BaseY + surface.Peak + 1) return;
        for (int s = 1; s <= steps; s++)
        {
            float t = (float)s / steps;
            HandBrush(surface, Vector2.Lerp(from, p, t), r, dirX);
        }
    }

    /// 커서 주변 원 안에 들어온 눈을 덜어 옆으로 밀어낸다.
    /// 옆으로 움직이는 중이면 진행 방향으로, 아니면 원 중심에서 먼 쪽으로 민다.
    void HandBrush(SnowSurface surface, Vector2 c, float r, float dirX)
    {
        int i0 = Math.Max(0, surface.Column(c.X - r)), i1 = Math.Min(surface.Count - 1, surface.Column(c.X + r));
        if (i0 > i1) return;
        float cy = c.Y - surface.BaseY;
        var h = surface.Heights;

        // 밀린 눈이 쌓일 양옆 구간의 원래 높이 (최대 높이 제한은 새로 밀려온 눈에만 적용)
        const int spread = 4;
        Span<int> zoneLo = stackalloc int[2];
        Span<float> before = stackalloc float[2 * (2 * spread + 1)];
        for (int z = 0; z < 2; z++)
        {
            float dir = z == 0 ? -1 : 1;
            int center = surface.Column(c.X + dir * (r + 6));
            zoneLo[z] = center - spread;
            for (int k = 0; k <= 2 * spread; k++)
            {
                int i = center - spread + k;
                before[z * (2 * spread + 1) + k] = i >= 0 && i < surface.Count ? h[i] : float.NaN;
            }
        }

        float left = 0, right = 0;
        for (int i = i0; i <= i1; i++)
        {
            float dx = surface.ColumnCenter(i) - c.X;
            if (MathF.Abs(dx) >= r) continue;
            float bottom = MathF.Max(0, cy - MathF.Sqrt(r * r - dx * dx));
            float excess = h[i] - bottom;
            if (excess <= 0) continue;
            h[i] = bottom;
            float side = dirX != 0 ? dirX : (dx < 0 ? -1 : 1);
            if (side < 0) left += excess;
            else right += excess;
        }
        if (left + right <= 0.01f) return;
        surface.MarkChanged();

        bool moving = mouseVel.Length() > 20;
        float sprayShare = config.SprayPowder && moving ? 0.12f : 0;
        for (int z = 0; z < 2; z++)
        {
            float amount = z == 0 ? left : right;
            float dir = z == 0 ? -1 : 1;
            if (amount <= 0) continue;
            surface.Deposit(amount * (1 - sprayShare), c.X + dir * (r + 6), spread);
            Spray(amount * sprayShare,
                  new Vector2(c.X + dir * r * 0.7f, surface.BaseY + surface.HeightAt(c.X + dir * r) + 2),
                  dir, 0.8f);
        }

        // 이리저리 밀어도 산이 끝없이 높아지지 않도록, 밀려온 눈은 최대 높이까지만 남긴다 (넘치는 만큼은 흩어져 없어진다)
        float cap = (float)config.HandMaxHeight;
        for (int z = 0; z < 2; z++)
        {
            for (int k = 0; k <= 2 * spread; k++)
            {
                float original = before[z * (2 * spread + 1) + k];
                if (float.IsNaN(original)) continue;
                int i = zoneLo[z] + k;
                float limit = MathF.Max(cap, original);
                if (h[i] > limit) h[i] = limit;
            }
        }
    }
}
