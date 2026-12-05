# SnowDesk for Windows 11

Mac판 SnowDesk를 Windows 11용으로 옮긴 것. 지금은 1단계다.

- 화면에 눈이 내리고 **작업 표시줄 위에** 쌓인다. 가파른 곳은 자연스럽게 흘러내린다
- 마우스 커서를 쌓인 눈에 대면 눈이 옆으로 밀리고 가루가 튄다 (클릭 불필요, 클릭은 아래 창으로 그대로 전달)
- 화면 위쪽에 조명: 클래식 전구 또는 크리스마스 장식(산타, 막대사탕, 쿠키, 루돌프, 트리, 별, 선물, 종)
- 모니터마다 따로 동작하고, 모니터별로 끌 수 있다
- 작업 표시줄 오른쪽 알림 영역의 아이콘: 눈·조명 켜기/끄기, 쌓인 눈 치우기, 설정, 종료 (더블클릭하면 설정)

다음 단계: 제설기, 창 위에 쌓이는 눈, 눈사람·눈오리.

## 설치

1. `SnowDesk.exe`를 받아 원하는 곳에 둔다 (설치 과정 없음, .NET 설치도 필요 없음).
2. 처음 실행할 때 "Windows의 PC 보호" 창이 뜨면 **추가 정보 → 실행**. (코드 서명이 없어서 뜨는 경고)
3. 알림 영역(시계 옆 ^ 안쪽)에 눈송이 아이콘이 생긴다.

## 문제가 생기면

설정과 로그는 `%APPDATA%\SnowDesk`에 있다. 오류가 나면 `log.txt`에 기록되니 그 파일을 보내 주면 된다.

## 빌드

GitHub Actions(`.github/workflows/windows.yml`)가 `windows/` 아래가 바뀔 때마다 Windows에서 빌드하고,
실제로 40초 동안 실행해 화면을 찍어 둔다. 결과 exe는 그 실행의 Artifacts에서 받는다.

직접 빌드하려면 .NET 10 SDK로:

```
dotnet publish windows/SnowDesk/SnowDesk.csproj -c Release -r win-x64 --self-contained -p:PublishSingleFile=true -p:EnableCompressionInSingleFile=true -o out
```

Mac에서도 같은 명령으로 Windows용 exe를 만들 수 있다 (실행은 Windows에서만).

## 구조

| 파일 | 내용 |
|---|---|
| `SnowSurface.cs`, `SnowScene.cs` | 쌓인 눈 계산과 눈송이·마우스 (Mac판에서 그대로 옮김) |
| `Lights.cs`, `Ornaments.cs` | 조명과 크리스마스 장식 그림 |
| `Overlay.cs` | 클릭이 통과하는 투명 창, 그리기 스레드 |
| `Gpu.cs` | Direct3D 11 + Direct2D + DirectComposition |
| `TrayApp.cs`, `SettingsForm.cs`, `Config.cs` | 알림 영역 메뉴, 설정 창, 설정 저장 |
