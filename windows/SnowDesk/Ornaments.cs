using System.Numerics;
using Vortice.Direct2D1;
using Vortice.Mathematics;
using static SnowDesk.Canvas;

namespace SnowDesk;

/// 크리스마스 테마에서 전선에 매다는 장식들. 모두 Direct2D로 직접 그린 단순한 그림이다.
/// 좌표는 각 그림 상자 안의 pt, 원점은 왼쪽 아래. (Mac판 Ornaments.swift를 그대로 옮긴 것)
enum Ornament { Santa, CandyCane, Cookie, Rudolph, Tree, Star, Gift, Bell }

static class Ornaments
{
    public static readonly Ornament[] All = Enum.GetValues<Ornament>();

    /// 그림 상자 크기 (pt)
    public static SizeF Size(Ornament kind) => kind switch
    {
        Ornament.Santa => new(30, 34),
        Ornament.CandyCane => new(20, 34),
        Ornament.Cookie => new(28, 34),
        Ornament.Rudolph => new(30, 36),
        Ornament.Tree => new(28, 36),
        Ornament.Star => new(26, 26),
        Ornament.Gift => new(24, 26),
        _ => new(24, 26),
    };

    /// 루돌프 코처럼 따로 빛나는 점 (그림 상자 기준 위치, 색)
    public static (Vector2 Point, Color4 Color)? GlowSpot(Ornament kind) => kind switch
    {
        Ornament.Rudolph => (new Vector2(15, 9.5f), new Color4(1, 0.1f, 0.1f, 1)),
        Ornament.Star => (new Vector2(13, 13), new Color4(1, 0.85f, 0.3f, 1)),
        _ => null,
    };

    static readonly Color4 White = new(1, 1, 1, 1);
    static readonly Color4 Red = new(0.86f, 0.1f, 0.13f, 1);
    static readonly Color4 Green = new(0.1f, 0.55f, 0.25f, 1);
    static readonly Color4 Gold = new(1, 0.8f, 0.2f, 1);
    static readonly Color4 Black = new(0.1f, 0.08f, 0.08f, 1);

    public static void Draw(Ornament kind, Canvas c)
    {
        switch (kind)
        {
            case Ornament.Santa: DrawSanta(c); break;
            case Ornament.CandyCane: DrawCandyCane(c); break;
            case Ornament.Cookie: DrawCookie(c); break;
            case Ornament.Rudolph: DrawRudolph(c); break;
            case Ornament.Tree: DrawTree(c); break;
            case Ornament.Star: DrawStar(c); break;
            case Ornament.Gift: DrawGift(c); break;
            case Ornament.Bell: DrawBell(c); break;
        }
    }

    static QuadraticBezierSegment Quad(float cx, float cy, float x, float y) =>
        new() { Point1 = P(cx, cy), Point2 = P(x, y) };

    static void DrawSanta(Canvas c)
    {
        var skin = new Color4(1, 0.84f, 0.72f, 1);
        // 모자
        c.Fill(Red, s =>
        {
            s.BeginFigure(P(6, 23), FigureBegin.Filled);
            s.AddQuadraticBezier(Quad(11, 35, 23, 32));
            s.AddLine(P(25, 23));
            s.EndFigure(FigureEnd.Closed);
        });
        // 얼굴
        c.Circle(15, 16, 9, skin);
        // 수염
        c.Circle(9, 10, 5, White);
        c.Circle(15, 7, 6, White);
        c.Circle(21, 10, 5, White);
        c.Circle(15, 11, 6, White);
        c.Oval(9, 12.5f, 6, 3.5f, White);
        c.Oval(15, 12.5f, 6, 3.5f, White);
        // 모자 테두리와 방울
        c.RoundRect(4, 20.5f, 22, 4.5f, 2.2f, White);
        c.Circle(23.5f, 31.5f, 3, White);
        // 눈, 코, 볼
        c.Circle(12, 18.5f, 1.1f, Black);
        c.Circle(18, 18.5f, 1.1f, Black);
        c.Circle(15, 16, 1.6f, new Color4(0.95f, 0.55f, 0.5f, 1));
        c.Circle(10.5f, 15.5f, 1.8f, new Color4(1, 0.5f, 0.5f, 0.5f));
        c.Circle(19.5f, 15.5f, 1.8f, new Color4(1, 0.5f, 0.5f, 0.5f));
    }

    static void DrawCandyCane(Canvas c)
    {
        static void Cane(ID2D1GeometrySink s)
        {
            s.BeginFigure(P(13, 3), FigureBegin.Hollow);
            s.AddLine(P(13, 24));
            s.AddArc(new ArcSegment(P(4, 24), new Vortice.Mathematics.Size(4.5f, 4.5f), 0, SweepDirection.Clockwise, ArcSize.Small));
            s.AddLine(P(4, 20));
            s.EndFigure(FigureEnd.Open);
        }
        // 테두리 → 흰 바탕 → 빨간 줄무늬
        c.Stroke(new Color4(0.8f, 0.8f, 0.82f, 1), 7, Cane);
        c.Stroke(White, 5.5f, Cane);
        c.Stroke(Red, 5.5f, Cane, dash: [3, 3]);
    }

    static void DrawCookie(Canvas c)
    {
        var dough = new Color4(0.74f, 0.46f, 0.22f, 1);
        c.Lines(dough, 6, P(5, 19), P(23, 19));
        c.Lines(dough, 6, P(11, 12), P(7, 4));
        c.Lines(dough, 6, P(17, 12), P(21, 4));
        c.RoundRect(8, 9, 12, 14, 5, dough);
        c.Circle(14, 27, 6, dough);
        // 아이싱
        var icing = White;
        c.Circle(12, 28, 1, icing);
        c.Circle(16, 28, 1, icing);
        c.Stroke(icing, 0.9f, s =>
        {
            float a0 = MathF.PI * 1.15f, a1 = MathF.PI * 1.85f, r = 2.4f;
            s.BeginFigure(P(14 + MathF.Cos(a0) * r, 26.5f + MathF.Sin(a0) * r), FigureBegin.Hollow);
            s.AddArc(new ArcSegment(P(14 + MathF.Cos(a1) * r, 26.5f + MathF.Sin(a1) * r), new Vortice.Mathematics.Size(r, r), 0,
                                    SweepDirection.Clockwise, ArcSize.Small));
            s.EndFigure(FigureEnd.Open);
        });
        c.Circle(14, 18, 1.2f, Red);
        c.Circle(14, 14, 1.2f, Green);
        c.Lines(icing, 0.9f, P(6, 17), P(4.8f, 19), P(6, 21));
        c.Lines(icing, 0.9f, P(22, 17), P(23.2f, 19), P(22, 21));
        c.Lines(icing, 0.9f, P(5.5f, 5.5f), P(8.5f, 6.5f));
        c.Lines(icing, 0.9f, P(22.5f, 5.5f), P(19.5f, 6.5f));
    }

    static void DrawRudolph(Canvas c)
    {
        var antler = new Color4(0.42f, 0.26f, 0.12f, 1);
        var fur = new Color4(0.62f, 0.39f, 0.2f, 1);
        c.Lines(antler, 2.2f, P(11, 24), P(6, 33));
        c.Lines(antler, 2.2f, P(8.2f, 28.5f), P(3, 30));
        c.Lines(antler, 2.2f, P(19, 24), P(24, 33));
        c.Lines(antler, 2.2f, P(21.8f, 28.5f), P(27, 30));
        c.Oval(3, 19, 8, 4.5f, fur);
        c.Oval(19, 19, 8, 4.5f, fur);
        c.Oval(7, 7, 16, 19, fur);
        c.Oval(9.5f, 5.5f, 11, 8.5f, new Color4(0.86f, 0.7f, 0.52f, 1));
        c.Circle(11.8f, 18.5f, 2.2f, White);
        c.Circle(18.2f, 18.5f, 2.2f, White);
        c.Circle(12.1f, 18.3f, 1.1f, Black);
        c.Circle(17.9f, 18.3f, 1.1f, Black);
        c.Circle(15, 9.5f, 3, new Color4(0.95f, 0.08f, 0.08f, 1));
        c.Circle(14, 10.5f, 0.9f, new Color4(1, 0.7f, 0.7f, 0.9f));
    }

    static void DrawTree(Canvas c)
    {
        c.Rect(12, 1, 4, 6, new Color4(0.45f, 0.28f, 0.12f, 1));
        foreach (var (bottom, top, half) in new[] { (6f, 18f, 12f), (13f, 24f, 10f), (19.5f, 30f, 8f) })
        {
            c.Fill(Green, s =>
            {
                s.BeginFigure(P(14 - half, bottom), FigureBegin.Filled);
                s.AddLine(P(14 + half, bottom));
                s.AddLine(P(14, top));
                s.EndFigure(FigureEnd.Closed);
            });
        }
        c.Circle(9, 9, 1.4f, Red);
        c.Circle(19, 10, 1.4f, Gold);
        c.Circle(12, 16, 1.4f, new Color4(0.3f, 0.6f, 1, 1));
        c.Circle(17, 20, 1.4f, Red);
        c.Circle(13, 24, 1.4f, new Color4(1, 0.45f, 0.85f, 1));
        c.Fill(Gold, s => Star(s, P(14, 31.5f), 4.2f, 1.8f));
    }

    static void DrawStar(Canvas c)
    {
        c.Fill(Gold, s => Star(s, P(13, 13), 12, 5));
        c.Fill(new Color4(1, 0.95f, 0.6f, 1), s => Star(s, P(13, 13), 6, 2.5f));
    }

    static void DrawGift(Canvas c)
    {
        c.Rect(3, 2, 18, 13, Red);
        c.Rect(2, 14, 20, 4.5f, new Color4(0.72f, 0.06f, 0.1f, 1));
        c.Rect(10.5f, 2, 3, 16.5f, Gold);
        c.Rect(3, 7.5f, 18, 2.5f, Gold);
        foreach (float angle in new[] { MathF.PI * 0.2f, -MathF.PI * 0.2f })
        {
            c.SetTransform(Matrix3x2.CreateRotation(angle) * Matrix3x2.CreateTranslation(12, 20.5f));
            c.Oval(-2.5f, 0, 5, 5.5f, Gold);
        }
        c.SetTransform(null);
    }

    static void DrawBell(Canvas c)
    {
        c.Fill(Gold, s =>
        {
            s.BeginFigure(P(3, 6), FigureBegin.Filled);
            s.AddQuadraticBezier(Quad(6.5f, 8, 8, 19));
            s.AddQuadraticBezier(Quad(12, 24, 16, 19));
            s.AddQuadraticBezier(Quad(17.5f, 8, 21, 6));
            s.EndFigure(FigureEnd.Closed);
        });
        c.Oval(8, 9, 2.5f, 7, new Color4(1, 0.93f, 0.6f, 0.8f));
        c.Circle(12, 4.5f, 2.5f, new Color4(0.8f, 0.6f, 0.1f, 1));
        // 호랑가시나무 잎과 열매
        c.Oval(5.5f, 19.5f, 7, 3.5f, Green);
        c.Oval(11.5f, 19.5f, 7, 3.5f, Green);
        c.Circle(11, 22.5f, 1.5f, Red);
        c.Circle(13.2f, 23, 1.5f, Red);
    }
}
