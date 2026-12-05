using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnowDesk;

/// 설정 창에서 바꿀 수 있는 모든 값. %APPDATA%\SnowDesk\config.json에 저장된다.
/// 바꿀 때는 `with`로 새 값을 만들어 ConfigStore.Update에 넘긴다 (그리기 스레드와 안전하게 나눠 쓰기 위해).
public sealed record SnowConfig
{
    // 눈
    public bool Snowing { get; init; } = true;
    /// 화면 폭 1000pt당 초당 눈송이 수
    public double FlakesPerSecond { get; init; } = 55;
    public double FlakeMinSize { get; init; } = 1.5;
    public double FlakeMaxSize { get; init; } = 5;
    public double FallSpeed { get; init; } = 1;
    public double Wind { get; init; } = 5;
    /// 쌓이는 속도 배율
    public double Accumulation { get; init; } = 1;
    public double MaxPile { get; init; } = 160;

    // 마우스 상호작용
    public bool PushPile { get; init; } = true;
    public double HandRadius { get; init; } = 16;
    /// 커서로 밀어 모은 눈 더미의 최대 높이 (원래 쌓여 있던 눈은 그대로 둔다)
    public double HandMaxHeight { get; init; } = 30;
    public bool SprayPowder { get; init; } = true;
    public bool MouseWindOnFlakes { get; init; }

    // 조명
    public bool LightsOn { get; init; } = true;
    /// 조명을 다른 창 앞에 둘지 (끄면 다른 창 뒤, 바탕화면 아이콘 바로 위)
    public bool LightsInFront { get; init; } = true;
    public double BulbSpacing { get; init; } = 44;
    public double LightBrightness { get; init; } = 0.6;
    public double TwinkleSpeed { get; init; } = 1;
    public LightTheme LightTheme { get; init; } = LightTheme.Classic;
    /// 크리스마스 장식 크기 배율
    public double OrnamentScale { get; init; } = 1;

    // 모니터
    /// 효과를 끈 모니터들의 장치 이름 (\\.\DISPLAY1 등)
    public string[] DisabledDisplays { get; init; } = [];

    // 성능
    public int FrameRate { get; init; } = 60;
    /// 화면 넓이 100만 pt²당 최대 눈송이 수. 화면마다 넓이에 비례한 상한을 써서 모니터 간 밀도를 맞춘다.
    public double MaxFlakeDensity { get; init; } = 2000;
}

public enum LightTheme
{
    /// 색 전구만
    Classic,
    /// 산타·막대사탕·쿠키·루돌프·트리 등 장식과 작은 전구를 번갈아 매단다
    Christmas,
}

/// 설정을 읽고 저장한다. 바뀌면 Changed로 알린다 (UI 스레드에서만 부른다).
public sealed class ConfigStore
{
    static readonly JsonSerializerOptions Options = new()
    {
        WriteIndented = true,
        Converters = { new JsonStringEnumConverter() },
    };

    public static string Folder { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "SnowDesk");
    static string FilePath => Path.Combine(Folder, "config.json");

    public SnowConfig Current { get; private set; }
    public event Action<SnowConfig>? Changed;

    public ConfigStore()
    {
        Current = Load();
    }

    /// 버전이 바뀌어 새 항목이 생겨도 기존 저장값을 살린다 (없는 항목은 기본값, 읽을 수 없으면 전부 기본값).
    static SnowConfig Load()
    {
        try
        {
            if (File.Exists(FilePath))
                return JsonSerializer.Deserialize<SnowConfig>(File.ReadAllText(FilePath), Options) ?? new SnowConfig();
        }
        catch (Exception e)
        {
            Log.Write("설정 읽기 실패", e);
        }
        return new SnowConfig();
    }

    public void Update(Func<SnowConfig, SnowConfig> change)
    {
        var next = change(Current);
        if (next == Current) return;
        Current = next;
        try
        {
            Directory.CreateDirectory(Folder);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(next, Options));
        }
        catch (Exception e)
        {
            Log.Write("설정 저장 실패", e);
        }
        Changed?.Invoke(next);
    }
}

/// 테스트하는 분이 문제를 알려 줄 수 있도록 오류를 %APPDATA%\SnowDesk\log.txt에 남긴다.
public static class Log
{
    static readonly object Gate = new();

    public static string FilePath => Path.Combine(ConfigStore.Folder, "log.txt");

    public static void Write(string message, Exception? error = null)
    {
        try
        {
            lock (Gate)
            {
                Directory.CreateDirectory(ConfigStore.Folder);
                File.AppendAllText(FilePath, $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {message}{(error is null ? "" : "\n" + error)}\n");
            }
        }
        catch
        {
            // 로그를 못 남겨도 앱은 계속 돈다
        }
    }
}
