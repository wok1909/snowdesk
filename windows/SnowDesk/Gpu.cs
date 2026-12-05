using System.Numerics;
using System.Runtime.InteropServices;
using Vortice.Direct2D1;
using Vortice.Direct3D;
using FeatureLevel = Vortice.Direct3D.FeatureLevel;
using Vortice.Direct3D11;
using Vortice.DirectComposition;
using Vortice.DXGI;
using Vortice.Mathematics;
using D2DPixelFormat = Vortice.DCommon.PixelFormat;
using D2DAlphaMode = Vortice.DCommon.AlphaMode;

namespace SnowDesk;

/// Direct3D 장치와 그 위의 Direct2D·DirectComposition. 모든 창이 하나를 같이 쓴다.
/// 그리기 스레드에서만 만들고 쓴다.
sealed class Gpu : IDisposable
{
    public readonly ID3D11Device D3D;
    public readonly IDXGIDevice Dxgi;
    public readonly IDXGIFactory2 Factory;
    public readonly ID2D1Factory1 D2D;
    public readonly ID2D1Device D2DDevice;
    public readonly ID2D1DeviceContext Ctx;
    public readonly IDCompositionDevice Composition;
    public readonly ID2D1SolidColorBrush Brush;

    public Gpu()
    {
        FeatureLevel[] levels = [FeatureLevel.Level_11_1, FeatureLevel.Level_11_0, FeatureLevel.Level_10_1, FeatureLevel.Level_10_0];
        // 그래픽 카드를 못 쓰는 환경(원격 데스크톱 등)에서는 소프트웨어 렌더러로 대신한다
        if (D3D11.D3D11CreateDevice(IntPtr.Zero, DriverType.Hardware, DeviceCreationFlags.BgraSupport, levels, out var device).Failure)
            D3D11.D3D11CreateDevice(IntPtr.Zero, DriverType.Warp, DeviceCreationFlags.BgraSupport, levels, out device).CheckError();
        D3D = device!;
        Dxgi = D3D.QueryInterface<IDXGIDevice>();
        Factory = DXGI.CreateDXGIFactory2<IDXGIFactory2>(false);
        D2D = D2D1.D2D1CreateFactory<ID2D1Factory1>(FactoryType.SingleThreaded, DebugLevel.None);
        D2DDevice = D2D.CreateDevice(Dxgi);
        Ctx = D2DDevice.CreateDeviceContext(DeviceContextOptions.None);
        Composition = DComp.DCompositionCreateDevice<IDCompositionDevice>(Dxgi);
        Brush = Ctx.CreateSolidColorBrush(new Color4(1, 1, 1, 1));
    }

    /// 픽셀을 직접 계산해 비트맵을 만든다. pixel(x, y)는 곱하지 않은 (r, g, b, a)를 돌려준다.
    /// y는 아래에서 위로 센다 (장면 좌표처럼 원점이 왼쪽 아래인 그림을 그대로 옮기기 위해).
    public ID2D1Bitmap1 MakeBitmap(int width, int height, Func<float, float, Vector4> pixel)
    {
        var data = new byte[width * height * 4];
        for (int row = 0; row < height; row++)
        {
            for (int x = 0; x < width; x++)
            {
                var c = pixel(x + 0.5f, row + 0.5f);
                float a = Math.Clamp(c.W, 0, 1);
                int o = (row * width + x) * 4;
                data[o] = (byte)(Math.Clamp(c.Z, 0, 1) * a * 255 + 0.5f);
                data[o + 1] = (byte)(Math.Clamp(c.Y, 0, 1) * a * 255 + 0.5f);
                data[o + 2] = (byte)(Math.Clamp(c.X, 0, 1) * a * 255 + 0.5f);
                data[o + 3] = (byte)(a * 255 + 0.5f);
            }
        }
        var handle = GCHandle.Alloc(data, GCHandleType.Pinned);
        try
        {
            var props = new BitmapProperties1(new D2DPixelFormat(Format.B8G8R8A8_UNorm, D2DAlphaMode.Premultiplied));
            return Ctx.CreateBitmap(new SizeI(width, height), handle.AddrOfPinnedObject(), (uint)(width * 4), props);
        }
        finally
        {
            handle.Free();
        }
    }

    /// Direct2D로 그림을 그려 비트맵을 만든다. 그림 좌표(pt)는 원점이 왼쪽 아래이고, scale배 픽셀로 그린다.
    /// (장면에 그릴 때 위아래를 한 번 더 뒤집으므로 똑바로 보인다)
    public ID2D1Bitmap1 Render(SizeF size, float scale, Action<Canvas> draw)
    {
        int w = Math.Max(1, (int)MathF.Ceiling(size.Width * scale));
        int h = Math.Max(1, (int)MathF.Ceiling(size.Height * scale));
        var props = new BitmapProperties1(new D2DPixelFormat(Format.B8G8R8A8_UNorm, D2DAlphaMode.Premultiplied),
                                          96, 96, BitmapOptions.Target);
        var bitmap = Ctx.CreateBitmap(new SizeI(w, h), IntPtr.Zero, 0, props);
        Ctx.Target = bitmap;
        Ctx.Dpi = new Vortice.Mathematics.Size(96, 96);
        Ctx.BeginDraw();
        Ctx.Clear(new Color4(0, 0, 0, 0));
        Ctx.Transform = Matrix3x2.CreateScale(scale);
        draw(new Canvas(this, Matrix3x2.CreateScale(scale)));
        Ctx.EndDraw().CheckError();
        Ctx.Transform = Matrix3x2.Identity;
        Ctx.Target = null;
        return bitmap;
    }

    public void Dispose()
    {
        Brush.Dispose();
        Composition.Dispose();
        Ctx.Dispose();
        D2DDevice.Dispose();
        D2D.Dispose();
        Factory.Dispose();
        Dxgi.Dispose();
        D3D.Dispose();
    }
}

/// 투명 창 하나에 연결된 스왑체인. DirectComposition으로 창에 붙여서 픽셀 단위 투명도를 쓴다.
sealed class SwapSurface : IDisposable
{
    readonly IDXGISwapChain1 swapChain;
    readonly IDCompositionTarget target;
    readonly IDCompositionVisual visual;
    readonly ID2D1Bitmap1 bitmap;
    /// 모니터 배율 (DIP → 픽셀)
    public readonly float Scale;
    /// 이 창의 크기 (DIP)
    public readonly float Width, Height;

    public SwapSurface(Gpu gpu, IntPtr hwnd, int pixelWidth, int pixelHeight, float scale)
    {
        Scale = scale;
        Width = pixelWidth / scale;
        Height = pixelHeight / scale;
        var desc = new SwapChainDescription1
        {
            Width = (uint)pixelWidth,
            Height = (uint)pixelHeight,
            Format = Format.B8G8R8A8_UNorm,
            BufferUsage = Usage.RenderTargetOutput,
            BufferCount = 2,
            SampleDescription = new SampleDescription(1, 0),
            Scaling = Scaling.Stretch,
            SwapEffect = SwapEffect.FlipSequential,
            AlphaMode = Vortice.DXGI.AlphaMode.Premultiplied,
        };
        swapChain = gpu.Factory.CreateSwapChainForComposition(gpu.D3D, desc, null);
        gpu.Composition.CreateTargetForHwnd(hwnd, true, out target).CheckError();
        visual = gpu.Composition.CreateVisual();
        visual.SetContent(swapChain).CheckError();
        target.SetRoot(visual).CheckError();
        gpu.Composition.Commit().CheckError();

        using var surface = swapChain.GetBuffer<IDXGISurface>(0);
        var props = new BitmapProperties1(new D2DPixelFormat(Format.B8G8R8A8_UNorm, D2DAlphaMode.Premultiplied),
                                          96 * scale, 96 * scale, BitmapOptions.Target | BitmapOptions.CannotDraw);
        bitmap = gpu.Ctx.CreateBitmapFromDxgiSurface(surface, props);
    }

    /// 그리기 시작. 좌표는 DIP이고 원점은 왼쪽 아래(y가 위로)인 장면 좌표를 쓴다.
    public void Begin(ID2D1DeviceContext ctx)
    {
        ctx.Target = bitmap;
        ctx.Dpi = new Vortice.Mathematics.Size(96 * Scale, 96 * Scale);
        ctx.BeginDraw();
        ctx.Clear(new Color4(0, 0, 0, 0));
        ctx.Transform = Flip;
    }

    /// 장면 좌표(원점 왼쪽 아래) → Direct2D 좌표(원점 왼쪽 위)
    public Matrix3x2 Flip => new(1, 0, 0, -1, 0, Height);

    public void End(ID2D1DeviceContext ctx)
    {
        ctx.EndDraw().CheckError();
        ctx.Target = null;
        swapChain.Present(0, PresentFlags.None);
    }

    public void Dispose()
    {
        bitmap.Dispose();
        visual.Dispose();
        target.Dispose();
        swapChain.Dispose();
    }
}

/// Mac판 CoreGraphics 그림 코드를 거의 그대로 옮길 수 있게 만든 작은 그리기 도구.
/// 좌표는 그리는 곳의 좌표(원점 왼쪽 아래 가정)를 그대로 쓴다.
sealed class Canvas
{
    readonly Gpu gpu;
    readonly Matrix3x2 baseTransform;
    readonly ID2D1StrokeStyle round;

    public Canvas(Gpu gpu, Matrix3x2 baseTransform)
    {
        this.gpu = gpu;
        this.baseTransform = baseTransform;
        round = gpu.D2D.CreateStrokeStyle(new StrokeStyleProperties1
        {
            StartCap = CapStyle.Round,
            EndCap = CapStyle.Round,
            DashCap = CapStyle.Flat,
            LineJoin = LineJoin.Round,
            MiterLimit = 10,
        });
    }

    ID2D1DeviceContext Ctx => gpu.Ctx;

    ID2D1SolidColorBrush Paint(Color4 color)
    {
        gpu.Brush.Color = color;
        gpu.Brush.Opacity = 1;
        return gpu.Brush;
    }

    /// 이후 그림에 추가로 적용할 변환 (CoreGraphics의 translate·rotate). null이면 원래대로.
    public void SetTransform(Matrix3x2? local) => Ctx.Transform = (local ?? Matrix3x2.Identity) * baseTransform;

    public void Circle(float x, float y, float r, Color4 color) =>
        Ctx.FillEllipse(new Ellipse(new Vector2(x, y), r, r), Paint(color));

    /// 사각형 (x, y, w, h)에 들어가는 타원
    public void Oval(float x, float y, float w, float h, Color4 color) =>
        Ctx.FillEllipse(new Ellipse(new Vector2(x + w / 2, y + h / 2), w / 2, h / 2), Paint(color));

    public void Rect(float x, float y, float w, float h, Color4 color) =>
        Ctx.FillRectangle(new Vortice.RawRectF(x, y, x + w, y + h), Paint(color));

    public void RoundRect(float x, float y, float w, float h, float r, Color4 color) =>
        Ctx.FillRoundedRectangle(new RoundedRectangle(new Vortice.RawRectF(x, y, x + w, y + h), r, r), Paint(color));

    public void Lines(Color4 color, float width, params Vector2[] points)
    {
        using var path = Path(sink =>
        {
            sink.BeginFigure(points[0], FigureBegin.Hollow);
            for (int i = 1; i < points.Length; i++) sink.AddLine(points[i]);
            sink.EndFigure(FigureEnd.Open);
        });
        Ctx.DrawGeometry(path, Paint(color), width, round);
    }

    public ID2D1PathGeometry Path(Action<ID2D1GeometrySink> build)
    {
        var path = gpu.D2D.CreatePathGeometry();
        using var sink = path.Open();
        build(sink);
        sink.Close();
        return path;
    }

    public void Fill(Color4 color, Action<ID2D1GeometrySink> build)
    {
        using var path = Path(build);
        Ctx.FillGeometry(path, Paint(color));
    }

    /// dash: 선 길이·빈 길이(pt). Direct2D는 선 굵기 단위라 바꿔서 넘긴다.
    public void Stroke(Color4 color, float width, Action<ID2D1GeometrySink> build, float[]? dash = null)
    {
        using var path = Path(build);
        if (dash is null)
        {
            Ctx.DrawGeometry(path, Paint(color), width, round);
            return;
        }
        using var style = gpu.D2D.CreateStrokeStyle(new StrokeStyleProperties1
        {
            StartCap = CapStyle.Flat,
            EndCap = CapStyle.Flat,
            DashCap = CapStyle.Flat,
            LineJoin = LineJoin.Round,
            MiterLimit = 10,
            DashStyle = DashStyle.Custom,
        }, dash.Select(d => d / width).ToArray());
        Ctx.DrawGeometry(path, Paint(color), width, style);
    }

    /// 꼭짓점 10개짜리 별
    public static void Star(ID2D1GeometrySink sink, Vector2 center, float outer, float inner)
    {
        for (int k = 0; k < 10; k++)
        {
            float r = k % 2 == 0 ? outer : inner;
            float a = MathF.PI / 2 + k * MathF.PI / 5;
            var p = new Vector2(center.X + MathF.Cos(a) * r, center.Y + MathF.Sin(a) * r);
            if (k == 0) sink.BeginFigure(p, FigureBegin.Filled);
            else sink.AddLine(p);
        }
        sink.EndFigure(FigureEnd.Closed);
    }

    public static Vector2 P(float x, float y) => new(x, y);
}
