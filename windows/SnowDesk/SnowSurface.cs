namespace SnowDesk;

/// 눈이 쌓이는 면 하나: 화면 바닥(작업 표시줄 위)이나, 나중에 추가할 창의 윗변.
///
/// ColWidth 폭의 칸마다 높이 하나를 갖는 heightmap이다. 칸 사이 경사가 너무 가파르면
/// 눈이 낮은 쪽으로 흘러내린다(Relax). 좌표는 모두 장면 좌표(DIP, 원점 왼쪽 아래)이고, 높이는 BaseY 기준이다.
/// (Mac판 SnowSurface.swift를 그대로 옮긴 것)
sealed class SnowSurface
{
    public const float ColWidth = 2;

    public readonly float OriginX;
    public readonly float BaseY;
    /// 양 끝에서 눈이 흘러 떨어지는지 (창 윗변). 화면 바닥은 끝이 화면 밖이라 그냥 사라진다.
    public readonly bool Spills;
    public readonly float[] Heights;
    /// 앞 창에 가려진 칸은 false. 가려진 칸에는 눈이 내려앉지 않고 그려지지도 않는다.
    public readonly bool[] Visible;
    /// 높이가 바뀌어 그리기 데이터를 다시 만들어야 함
    public bool Dirty = true;
    /// 아직 흘러내릴 곳이 있을 수 있음. 한 번 안정되면 Relax를 건너뛴다.
    public bool Unsettled;
    /// 마지막 Upload 때의 최고 높이
    public float Peak { get; private set; }
    /// 끝에서 흘러 떨어지길 기다리는 눈
    public float PendingSpillLeft, PendingSpillRight;
    /// 그리기용 높이 (3칸 평균, 가려진 칸은 -1)
    public readonly float[] DrawHeights;

    public SnowSurface(float originX, float baseY, float width, bool spills)
    {
        int n = Math.Max(2, (int)MathF.Ceiling(width / ColWidth));
        OriginX = originX;
        BaseY = baseY;
        Spills = spills;
        Heights = new float[n];
        Visible = Enumerable.Repeat(true, n).ToArray();
        DrawHeights = new float[n];
        Upload();
    }

    public int Count => Heights.Length;
    public float Width => Count * ColWidth;

    public int Column(float x) => (int)MathF.Floor((x - OriginX) / ColWidth);
    public float ColumnCenter(int i) => OriginX + (i + 0.5f) * ColWidth;

    public float HeightAt(float x)
    {
        int i = Column(x);
        return i >= 0 && i < Count ? Heights[i] : 0;
    }

    public void MarkChanged()
    {
        Dirty = true;
        Unsettled = true;
    }

    public void Clear()
    {
        Array.Clear(Heights);
        Dirty = true;
    }

    /// amount(높이×칸 단위)를 x 주변 칸들에 삼각형 분포로 나눠 쌓는다.
    /// 면 밖으로 떨어진 몫을 왼쪽·오른쪽으로 나눠 돌려준다.
    public (float Left, float Right) Deposit(float amount, float x, int spread)
    {
        if (amount <= 0) return (0, 0);
        int center = Column(x);
        float total = (spread + 1) * (spread + 1);
        float left = 0, right = 0;
        for (int k = -spread; k <= spread; k++)
        {
            int i = center + k;
            float share = amount * (spread + 1 - Math.Abs(k)) / total;
            if (i < 0) left += share;
            else if (i >= Count) right += share;
            else Heights[i] += share;
        }
        MarkChanged();
        return (left, right);
    }

    /// 경사가 limit보다 가파른 곳의 눈을 낮은 쪽으로 흘려보낸다.
    /// Spills면 양 끝을 높이 0인 이웃처럼 다뤄서, 끝으로 넘친 눈을 PendingSpill에 모은다.
    public void Relax(float limit, int frame)
    {
        int n = Count;
        var h = Heights;
        bool changedAny = false;
        for (int pass = 0; pass < 3; pass++)
        {
            bool forward = (pass + frame) % 2 == 0;
            bool changed = false;
            for (int j = 0; j < n - 1; j++)
            {
                int i = forward ? j : n - 2 - j;
                float d = h[i] - h[i + 1];
                if (MathF.Abs(d) <= limit) continue;
                float move = (MathF.Abs(d) - limit) * 0.25f;
                if (d > 0)
                {
                    h[i] -= move;
                    h[i + 1] += move;
                }
                else
                {
                    h[i] += move;
                    h[i + 1] -= move;
                }
                changed = true;
            }
            if (Spills)
            {
                if (h[0] > limit)
                {
                    float move = (h[0] - limit) * 0.25f;
                    h[0] -= move;
                    PendingSpillLeft += move;
                    changed = true;
                }
                if (h[n - 1] > limit)
                {
                    float move = (h[n - 1] - limit) * 0.25f;
                    h[n - 1] -= move;
                    PendingSpillRight += move;
                    changed = true;
                }
            }
            if (!changed) break;
            changedAny = true;
        }
        if (changedAny) Dirty = true;
        else Unsettled = false;
    }

    /// 눈에 보이는 "쌓인 높이": 30pt 폭 평균 높이 중 가장 높은 값.
    /// 눈송이 몇 개가 겹친 한두 칸짜리 뾰족한 곳에 휘둘리지 않도록 자동 제설 판단에 쓴다.
    public float TypicalPeak(int window = 15)
    {
        int n = Count;
        int w = Math.Min(window, n);
        float sum = 0;
        for (int i = 0; i < w; i++) sum += Heights[i];
        float best = sum;
        for (int i = w; i < n; i++)
        {
            sum += Heights[i] - Heights[i - w];
            best = MathF.Max(best, sum);
        }
        return best / w;
    }

    /// 그리기용 높이를 갱신한다. 칸 경계가 각지게 보이지 않도록 3칸 평균을 쓴다.
    public void Upload()
    {
        int n = Count;
        var h = Heights;
        float top = 0;
        for (int i = 0; i < n; i++)
        {
            top = MathF.Max(top, h[i]);
            float avg = (h[Math.Max(i - 1, 0)] + h[i] + h[Math.Min(i + 1, n - 1)]) / 3;
            DrawHeights[i] = Visible[i] ? avg : -1;
        }
        Peak = top;
        Dirty = false;
    }
}
