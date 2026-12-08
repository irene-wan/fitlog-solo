# 08. FITLOG Solo v2 — Clean-Slate 시스템 아키텍처 설계서

> **문서 상태**: **설계 확정본 v1.1** (`docs/06` PRD · `docs/07` UX v2.4 최종 동기화 완료)
> **작성**: 수석 소프트웨어 아키텍트 (브리프 B — `docs/briefs/BRIEF-ARCHITECT.md`)
> **입력 문서**: `AGENTS.md`, `docs/01`~`docs/07`, `data/seed-readable.json`, fr55 SDK 프로필(`compiler.json`, `simulator.json`), Connect IQ SDK 9.3.0 API 문서
> **연동 산출물**: `docs/07-V2-UX-INTERACTION-SPEC.md` (v2.4 최종 확정본). `State / Action` 계약, 6대 기구 모델(`plate_heavy`·3단 단위 순환), Epley 1RM 정수 환산(`1~18회`), 초과 시간(15분 절전), 진동 파라미터까지 100% 정합화 완료(§1-4, §2-3, §4-2, §5-5, §7-4).
> **범위**: 아키텍처 설계 전용. 구현 코드 없음. 본문의 Monkey C 코드는 **의사코드**다. "가정"으로 표시한 수치는 `M0` 실기기 프로브로 보정한다(§2-1, §6-7).

---

## 0. 요약

### 0-1. 핵심 아키텍처 결정 (ADR 요약)

| # | 결정 | 근거 |
|---|---|---|
| **D1** | **세션 상태 전체를 고정 크기 `ByteArray` 1개(960B)로 표현하고, 그 버퍼를 그대로 저장한다** (메모리 표현 = 저장 포맷) | 직렬화 할당 0, flush당 `Storage.setValue` 1회, 동일 데이터를 Dictionary로 들 때보다 약 19배 작음(§2-2) |
| **D2** | **Dual-Anchor 입력 기본값(draft)은 저장하지 않고 매번 O(1) 순수 함수로 파생한다** | Undo diff 0B, 다음 세션 과부하 판정 오염 0, 불변식이 단순해짐(§4) |
| **D3** | **입력 핸들러는 `Dispatcher.dispatch(code, arg)`만 호출하고, Dispatcher는 I/O 모듈에 "정수 대입"만 한다** | Zero-I/O Input Path를 규칙이 아니라 **모듈 의존 구조와 lint**로 강제(§3-1, §6-6) |
| **D4** | **앱 전체에서 `Timer.Timer`는 단 1개다** — deadline 멀티플렉싱 `Scheduler`가 1Hz 틱·디바운스 flush·HOLD 판정·진동 펄스·후처리 작업을 모두 처리 | 유휴 0Hz, 기본 Timer 3개 한도 회피, 중복 리드로우 원천 차단(§5-3) |
| **D5** | **View는 1개뿐이며 모든 화면(메뉴 포함)을 커스텀 드로잉한다** — `pushView`/`Menu2`/XML Layout 미사용 | 화면 전환 = 상태 변경 + `requestUpdate()` 1회. 전환 비용과 할당이 0(§5-1) |
| **D6** | **모든 연산을 Hot / Warm / Cold 3등급 지연 클래스로 분류하고 등급별 허용 연산을 고정한다** | I/O는 Cold로, 리소스 로드는 Warm 프리페치로 밀어낸다(§1-3) |
| **D7** | **히스토리 2계층**: L1 요약 인덱스(전 종목, 상주 480B) + L2 상세(종목별 키, 세션 시작 시 일시 로드 후 해제) | 운동 중 종목 전환 디스크 읽기 0회 + 운동 중 상주 RAM 0(§2-6) |
| **D8** | **Phase 2+ 기능은 Port(EventBus 소비자·Dispatcher 라우트 범위·`Planner` 함수)에만 붙는 플러그인이다** | Phase 1 핫패스 코드를 고치지 않고 확장(§1-6) |
| **D9** | **측정 먼저**: 본 구현 전에 별도 프로브 앱(`FITPROBE`)으로 실기기 비용을 계측한다 | 시뮬레이터 ≠ 실기기. 이 문서의 가정 단가와 게이트 수치를 실측값으로 보정(§6-7 `M0`) |

### 0-2. v0.1 5대 렉 원인 → v2 구조적 봉쇄

| v0.1 원인 (`docs/04` §2) | v2 구조적 봉쇄 장치 | 검증 방법 |
|---|---|---|
| ① 버튼마다 동기 플래시 쓰기 | `ui/`·`core/`는 `Storage`를 참조할 수 없음. Dispatcher → `Persistence.markDirty(now)`는 **정수 2개 대입**. 실제 쓰기는 `Scheduler`의 유휴 1.5초 deadline에서만 | lint 금지 규칙 L1, 디버그 카운터 `ioInInput == 0`, 10연타 시 쓰기 1회 |
| ② 1칸짜리 폭 캐시 + 매 프레임 글자 루프 측정 | 다중 슬롯 `TextCache` + 네이티브 `Graphics.fitTextToArea()`(API 3.1). 측정은 종목·메뉴가 바뀔 때 1회, ViewModel은 **잘린 문자열 참조**를 보관 | lint L3(`toCharArray`/`getTextWidthInPixels`는 `TextCache` 외 금지), 프레임 할당 계측 |
| ③ 50ms 상시 타이머 + 중복 리드로우 | Timer 1개 + deadline 멀티플렉싱. 정적 화면 0Hz, 카운트다운 중에만 1Hz. 심박은 별도 센서 콜백 없이 **기존 틱에서 폴링**. `dc.clear()`는 `MainView.onUpdate`에서만 1회 | lint L2·L4·L7, 디버그 카운터 `wakeups/min`(정적 화면 0) |
| ④ 화면 전환 시 동기 스토리지·리소스 로드 | 세션 워킹셋(계획·이름·L1)을 세션 시작 Cold 단계에서 프리로드. 화면 전환은 단일 View의 상태 변경일 뿐. 메뉴 이름은 Warm 프리페치 | `input_to_draw_ms`(Warm 등급) p95 게이트 |
| ⑤ 21컬럼 배열·행 복제·undo diff·3슬롯 CoW 페이징 | 세트당 12B 패킹 레코드, 파생 draft로 undo diff 불필요, A/B 2슬롯 평면 저장(flush당 `setValue` 1회) | RAM 예산 게이트(§2-7), 저장 바이트·`save_ms` 로그 |

### 0-3. 이번 설계에서 직접 검증한 플랫폼 사실

출처는 이 Mac에 설치된 SDK 9.3.0(`connectiq-sdk-mac-9.3.0-2026-10-20-95888f262`)의 `doc/` 및 `Devices/fr55/*.json`이다.

| 사실 | 값 / 내용 | 설계 영향 |
|---|---|---|
| Watch-App 메모리 상한 | `compiler.json` `appTypes.watchApp.memoryLimit = 131072` | RAM 예산 기준 |
| **코드도 앱 힙에 로드됨** | `Annotations.html`: `:extendedCode`(API 5.1+)가 "힙에 로드되는 코드 외" 추가 공간을 제공. **fr55는 API 3.4.2 → 코드가 128KB 힙을 같이 사용** | 코드 크기가 RAM 예산의 최대 항목(§2-7) |
| 메모리 관리 | `Objects_and_Memory.html`: **참조 카운팅**, 순환 참조는 누수 → `weak()` 사용 | 플러그인·콜백의 역참조 금지 규칙(§1-6) |
| 앱 저장소 용량(시뮬레이터) | `simulator.json` `appStorageCapacity = 131072` | 플래시 예산(§2-8) |
| `Storage` 값 크기 | 값당 **32KB 상한**, `ByteArray` 저장 가능(API 2.4+), 공간 부족 시 `StorageFullException` | ByteArray 직접 저장, 예외 처리(§3-3) |
| `Storage` 키 타입 | `Number`·`String` 등 허용 | **정수 키** 사용 → 키 문자열 생성 할당 0 |
| Timer | 가용 Timer **기본 3개**, 최소 주기 **50ms**(호스트 의존) | 단일 Timer 멀티플렉싱(D4) |
| 진동 | `Attention.vibrate()`는 `VibeProfile` 최대 **8개**. **"Forerunner는 진동 패턴을 지원하지 않고 duty cycle이 항상 동일"** | 5회 펄스를 `vibrate()` 5회 개별 호출로 구현(§5-5) |
| Watchdog | `simulator.json` `watchdogCount = 120000` | 한 콜백 안 긴 루프 금지 → Cold 작업 시분할(§1-3) |
| 문자열 맞춤 | `Graphics.fitTextToArea()` **API 3.1.0** (네이티브) | 글자 루프 폭 측정 제거(§5-2) |
| ByteArray 수치 인코딩 | `encodeNumber`/`decodeNumber` API 3.1.0, 단 **옵션 Dictionary 인자 필요(호출마다 할당)** | 핫패스에서는 비트 연산으로 직접 접근(§2-2) |
| Base64 → ByteArray | `StringUtil.convertEncodedString()` + `REPRESENTATION_STRING_BASE64 → REPRESENTATION_BYTE_ARRAY` (API 3.0.0, 네이티브) | 카탈로그 바이너리를 리소스 문자열에서 한 번에 복원(§2-3) |
| JSON 리소스 | `<jsonData>`를 `Application.loadResource()`로 **필요할 때** 로드 | 종목명 등 온디맨드 리소스(§2-4) |
| 메모리 통계 | `System.Stats`에 `usedMemory`/`freeMemory`/`totalMemory`만 있음 — **`peakMemory` 필드 없음** | 피크는 체크포인트 샘플링으로 추적(§5-10) |
| 키 이벤트 | `InputDelegate.onKeyPressed`/`onKeyReleased` (API 1.1.2) | HOLD START/BACK 원샷 판정(§5-6) |
| FIT 기록 | `ActivityRecording` + `FitContributor`, **fr55 지원 목록 포함**, `Fit` 권한, 앱당 메시지 **256B 상한**, `SPORT_TRAINING`/`SUB_SPORT_STRENGTH_TRAINING` 존재 | 6B LAP 필드 설계(§5-9) |
| 빌드 어노테이션 | `(:debug)`는 릴리즈 빌드에서, `(:release)`는 디버그 빌드에서 제외, `(:test)`는 앱에서 제외 | 계측 코드 릴리즈 오버헤드 0(§5-10) |
| 화면·폰트 | 208×208 round, 4bpp, 8색, `antiAliasedFontSupport=false`. `apac_kor` 폰트셋: `FNT_NANUM_GOTHIC_BOLD_KOR_16B/18B/22B/26B`(xtiny~large), 숫자 폰트는 Roboto | 시스템 폰트만 사용(커스텀 한글 폰트 금지) |
| 펌웨어 변형 | `006-B3869-00`(CIQ 3.4.2, ww), **`006-B4033-00`(3.4.2, apac_kor 포함)**, `006-B4838-00`(3.4.6, ww) | WW 펌웨어 기기는 한글 글리프 없음 → 스토어 확장 시 영문 이름 리소스 필요(Phase 3) |
| 테스트 러너 버그 대상 jar | `monkeybrains.jar` SHA-256 = `e1a6f9018b0c2f7552e25a41b7a6e621e4322bda6916bfd7177e9f7538c385c8` — `docs/05`와 **일치** | 조건부 exit code 예외 처리(§6-4) |

### 0-4. 용어

| 용어 | 의미 |
|---|---|
| **Slot** | 오늘 세션에 들어간 종목 1개(최대 16). 종목 ID·휴식·반복 범위·세트 범위를 가짐 |
| **Set 레코드** | 세트 1개(최대 60). `plan`(코칭 목표, 불변)과 `val`(완료 시 실제값 / 미완료 시 수동 입력값)을 가짐 |
| **Draft** | 화면 중앙에 표시되는 "입력 기본값(prefill)". 미완료 세트에 대해 `deriveDraft()`가 매번 파생. **저장 안 함** |
| **Anchor** | Draft 파생 기준이 되는 같은 Slot의 "마지막 완료 본세트" |
| **Phase(도메인)** | 세션 진행 상태(`PREP`, `IN_SET`, `RESTING`, `REST_OVERTIME`, `REST_OVERTIME_SLEEP` …). 화면(Screen)과 별개 |
| **ChangeMask** | reducer가 반환하는 비트마스크. 어떤 ViewModel 필드·부수효과가 필요한지 표시 |
| **Hot / Warm / Cold** | 지연 등급(§1-3) |
| **L1 / L2** | 히스토리 요약 인덱스 / 종목별 상세 기록(§2-6) |
| **Overlay** | 내장 시드를 덮어쓰지 않는 사용자 변경분(휴식 고정·루틴 업데이트 등) 저장소(§3-7) |

---

## 1. 전체 시스템 아키텍처 & Phase 1~3 모듈 경계

### 1-1. 레이어와 의존 규칙

```mermaid
flowchart TB
    subgraph UI["ui/ — UX 소유 영역 (docs/07 바인딩)"]
        IA["InputAdapter<br/>+ Keymap"]
        US["UiState<br/>(화면·오버레이·포커스·커서)"]
        VM["ViewModel<br/>+ TextCache"]
        MV["MainView<br/>+ Screen Renderers"]
    end
    subgraph APP["app/ — 오케스트레이션 (I/O의 유일한 소유자)"]
        DP["Dispatcher"]
        SCH["Scheduler<br/>(단일 Timer)"]
        PS["Persistence<br/>(A/B · Debounce)"]
        PL["Preloader<br/>+ TaskQueue"]
        FB["Feedback<br/>(진동)"]
        EB["EventBus<br/>(링 버퍼)"]
    end
    subgraph CORE["core/ — 순수 도메인 (Storage·WatchUi·Timer 참조 금지, 단위 테스트 대상)"]
        SS["SessionStore<br/>(ByteArray 960B)"]
        SCO["SessionCore<br/>(Hot reducer)"]
        DA["DualAnchor"]
        WM["WeightModel"]
        CT["Catalog"]
        PG["Planner / Progression"]
    end
    subgraph PLUG["plugins/ — Phase 2+"]
        ED["SessionEdit"]
        FIT["FitSink"]
        HR["HrSource"]
        CA["CardioEngine"]
    end
    IA --> DP
    DP --> US
    DP --> SCO
    DP --> ED
    DP --> CA
    SCO --> SS
    SCO --> DA
    DA --> WM
    WM --> CT
    PG --> WM
    ED --> SS
    ED --> PG
    DP --> PS
    DP --> SCH
    DP --> EB
    EB --> FB
    EB --> FIT
    SCH --> PS
    SCH --> PL
    SCH --> HR
    PL --> PG
    PS --> SS
    MV --> VM
    VM --> SS
    VM --> US
```

**의존 규칙 (lint로 강제, §6-6)**

1. `core/`는 `Toybox.Lang`·`Toybox.Math`만 import한다. `Storage`·`WatchUi`·`Timer`·`System.getTimer()` 호출 금지 — 현재 시각은 **인자로 주입**(`nowMs`)받아 순수 함수로 유지한다.
2. `ui/`는 `core/`를 **읽기 전용 질의 함수**로만 접근한다. 상태 변경은 오직 `Dispatcher.dispatch()` 경유.
3. `Storage`·`Application.loadResource`는 `app/Persistence.mc`·`app/Preloader.mc`에만 존재한다.
4. `new Timer.Timer()`는 `app/Scheduler.mc`에만 존재한다.
5. `plugins/`는 `app/`의 Port에만 의존하고, `core/`·`app/`는 `plugins/`를 직접 import하지 않는다(등록된 핸들러로만 호출).

### 1-2. 단방향 데이터 흐름

```mermaid
flowchart LR
    K["물리 버튼<br/>(FR55 OS)"] --> ID["InputDelegate<br/>InputAdapter + Keymap"]
    ID -->|"Action 코드 + Number 인자 (할당 0)"| AD["Action Dispatcher"]
    TM["Smart Timer<br/>Scheduler · 단일 Timer"] -->|"SYS_TICK · SYS_REST_DUE · SYS_REST_SLEEP"| AD
    AD --> EN["Session / Domain Engine<br/>순수 reducer · O(1)"]
    EN --> ST[("SessionStore<br/>ByteArray 960B")]
    EN -->|"ChangeMask"| AD
    ST --> VM["Derived ViewModel<br/>dirty 필드만 갱신"]
    VM --> VR["View Renderer<br/>dc.clear 1회 · 그리기 할당 0"]
    AD -->|"markDirty (정수 대입)"| DPS["Debounced Persistence<br/>A/B · 유휴 1.5s flush"]
    AD -->|"deadline 등록"| TM
    AD -->|"EventBus"| HF["Hardware Feedback<br/>진동 5회 펄스"]
    AD -->|"EventBus (Phase 2)"| FIT["FitSink<br/>6B LAP"]
    TM -->|"유휴 deadline 도달"| DPS
    DPS -->|"Storage.setValue x1"| FL[("SPI Flash")]
```

한 번의 버튼 입력이 거치는 전체 경로(Hot 등급):

```mermaid
sequenceDiagram
    autonumber
    participant OS as FR55 OS
    participant IA as InputAdapter
    participant DP as Dispatcher
    participant EN as SessionCore
    participant SCH as Scheduler
    participant MV as MainView
    participant PS as Persistence
    OS->>IA: onPreviousPage (UP 짧게)
    IA->>DP: dispatch(ADJ_REPS, +1)
    DP->>EN: reduce(ADJ_REPS, +1, now)
    EN-->>DP: CM_DRAFT + CM_PERSIST
    DP->>PS: markDirty(now) — 정수 대입만
    DP->>SCH: set(FLUSH, now+1500) — 이미 무장돼 있으면 재무장 없음
    DP->>MV: WatchUi.requestUpdate()
    OS->>MV: onUpdate(dc)
    MV->>MV: ViewModel.refresh(dirty) 후 그리기 (dc.clear 1회)
    Note over OS,PS: 1.5초 동안 추가 입력 없음
    SCH->>PS: flush() — Storage.setValue 1회 (A/B 교대)
```

### 1-3. 지연 등급(Latency Class)과 허용 연산

| 등급 | 대상 | 허용 | 금지 | 목표(FR55, 잠정 — `M0` 후 확정) |
|---|---|---|---|---|
| **Hot** | 횟수/중량 ±, 3단 단위 순환, 세트 완료, 세트 진입, 휴식 ±, 포커스 전환, 직전 취소 | O(1) 또는 상수 상한(≤20회) 루프, 상태 대입, 이미 캐시된 문자열 참조, 변경된 값의 `toString()` 1회 | `Storage.*`, `loadResource`, `new` 객체(문자열 제외), Dictionary, `fitTextToArea` | `input_to_draw` p95 ≤ 60ms, max ≤ 120ms |
| **Warm** | 다음 종목 전환, 메뉴 열기/커서, 대체·추가 선택, 순서 변경 | Hot 허용 + `TextCache` 미스 시 `fitTextToArea` 1~2회(원문이 메모리에 있을 때) + **TaskQueue에 프리페치 예약** | 입력 핸들러 안의 `Storage.*`·`loadResource` | 첫 프레임 p95 ≤ 120ms, 보조 정보(이름)가 2번째 프레임에 채워지는 경우 +100ms 이내 |
| **Cold** | 앱 부팅, 세션 시작/재개, 세션 종료 커밋, 루틴 업데이트 저장 | `Storage.*`, `loadResource`, 수천 회 루프 — 단, **TaskQueue로 시분할**(틱당 ≤120ms, 한 콜백 ≤ watchdog 한도의 1/4) | 사용자에게 300ms 넘게 멈춘 화면 노출 | 부팅→홈 목록 ≤ 0.6s, 세션 시작→첫 세트 화면 ≤ 1.0s |

`TaskQueue`는 고정 크기 링(작업 코드 + 인자)이며 `Scheduler`의 `TASK` deadline(직전 프레임 + 50ms)에서 소비된다. 사용자의 입력 이벤트는 작업 사이사이에 처리되므로 Cold 작업 중에도 버튼 반응이 막히지 않는다(최악 지연 = 작업 1개 길이).

### 1-4. `State / Action` 계약 — UX와의 분리면

UX(`docs/07`)가 바꿀 수 있는 것과 엔진이 보장하는 것을 다음처럼 나눈다.

| 층 | 소유 | 내용 | docs/07 변경 시 |
|---|---|---|---|
| **Domain Action 카탈로그** | 아키텍트 | 도메인이 할 수 있는 모든 일(아래 표). 코드 + `Number` 인자 1개 | 원칙적으로 불변. 새 능력이 필요하면 **액션 추가**만 |
| **Domain Phase** | 아키텍트 | `PREP`·`IN_SET`·`RESTING`·`REST_OVERTIME`·`REST_OVERTIME_SLEEP`… 세션 진행 상태 | 불변 |
| **질의(Query) API** | 아키텍트 | ViewModel이 읽는 순수 함수(`draft(i)`, `plan(i)`, `restRemaining(now)` …) | 불변 |
| **UiState** | UX | 화면 ID, 오버레이 스택(메뉴), 포커스(횟수/중량), 커서 | `UiState.mc` 수정 |
| **Keymap** | UX | `(화면, 키) → (Action, 인자)` 표 | `Keymap.mc` 표만 수정 |
| **ViewModel 사용·레이아웃** | UX | 어떤 필드를 어디에 어떤 폰트·색으로 | `screens/*.mc` 수정 |

#### Domain Action 카탈로그

모든 액션은 `dispatch(code as Number, arg as Number)` 형태다(객체 생성 0). 코드 범위로 reducer를 라우팅한다.

| 코드 | 액션 | 인자 | 등급 | 허용 Phase | 효과 요약 | Phase |
|---|---|---|---|---|---|---|
| `0x01` | `ADJ_REPS` | ±n | Hot | `IN_SET`, `PREP`/`RESTING`/`REST_OVERTIME`/`REST_OVERTIME_SLEEP`(다음 세트) | 현재 대상 세트의 횟수(초) 수동 입력(`timed`는 `stepIdx`에 따라 ±5/10/1초). `manualReps` 세팅 | P1 |
| `0x02` | `ADJ_WEIGHT` | `dir(±1) \| stepIdx<<4 \| ARG_MIN_STEP(bit8)` | Hot | 동일 | 기구별 3단 단위(`stepIdx`) 또는 최소 단위(`ARG_MIN_STEP`, `IN_SET` 강제)로 이동. `manualKg` 세팅. 웜업 격리 + 본세트 Epley(`1~18회`) 파생 | P1 |
| `0x03` | `SET_WEIGHT` | kg×10 | Hot | 동일 | 절대값 지정(0kg 초기 세팅·프리셋 점프용) | P1 |
| `0x04` | `SET_REPS` | n | Hot | 동일 | 절대값 지정 | P1 |
| `0x05` | `ENTER_SET` | – | Hot | `PREP`, `RESTING`, `REST_OVERTIME`, `REST_OVERTIME_SLEEP` | 휴식 종료(조기 진입/초과 진입 포함) → `IN_SET` | P1 |
| `0x06` | `COMPLETE_SET` | – | Hot | `IN_SET`, `TIMED_DONE` | draft를 `val`로 확정, `seq` 부여, 휴식 시작 또는 `ALL_DONE`(마지막 세트 수동 완료 무진동) | P1 |
| `0x07` | `UNDO_LAST` | – | Hot | `RESTING`, `REST_OVERTIME`, `REST_OVERTIME_SLEEP`, `PREP`, `ALL_DONE` | 최대 `seq` 세트를 미완료로 되돌림(§4-4). 완료 후 10초 내 `설정` #1 부스팅 | P1 |
| `0x08` | `REST_ADJ` | ±초 | Hot | `RESTING`, `REST_OVERTIME`, `PREP` | 오늘만 휴식 변경(경과 시간 기준 즉시 재계산) | P1 |
| `0x09` | `(예약 — 구 REST_EXTEND)` | – | – | – | **v2.4 폐기**: `+15초` 연장 삭제 → `REST_OVERTIME` 초과 시간 카운트업으로 대체 | 미사용 |
| `0x0A` | `TIMED_START` | – | Hot | `IN_SET`(초 종목) | 시간 세트 카운트다운 시작 | P1 |
| `0x0B` | `TIMED_PAUSE` | – | Hot | `TIMED_RUNNING`/`TIMED_PAUSED` | 일시정지 토글 | P1 |
| `0x0C` | `TIMED_FINISH` | – | Hot | `TIMED_*` | 조기 완료(경과 초 기록) | P1 |
| `0x0D` | `SKIP_SET` | – | Hot | `PREP`/`RESTING`/`REST_OVERTIME`/`IN_SET` | 현재 미완료 세트를 생략 처리 | P1 |
| `0x0E` | `RESET_DRAFT` | – | Hot | 동일 | 수동 입력 해제 → 파생값으로 복귀 | P1 |
| `0x10`~`0x17` | `SYS_TICK`, `SYS_REST_DUE`, `SYS_REST_SLEEP`, `SYS_TIMED_DONE`, `SYS_READY` | – | (시스템) | – | Scheduler/TaskQueue 발행 전용(사용자 키 매핑 금지). `SYS_REST_SLEEP`: +15분 0Hz 절전 | P1 |
| `0x20` | `MOVE_NEXT` | slot | Warm | 세션 중 | 해당 종목을 다음 순서로 끌어오기(`slotOrder` 16B만 수정) | **P1** (07 v2.4: `HOLD BACK` 종목 전환, 미지원 시 `설정` 폴백) |
| `0x21` | `SWAP_EXERCISE` | `slot<<8 \| exId` | Warm | 세션 중 | 대체. 완료 세트는 원 종목에 보존, 미완료만 새 Slot으로 분할 | P2 |
| `0x22` | `ADD_EXERCISE` | exId | Warm | 세션 중 | 종목 추가(이미 있으면 1세트 추가) | P2 |
| `0x23` | `ADJ_SET_COUNT` | ±1 | Warm | 세션 중 | 본세트 수 증감(완료 수 미만 불가, ≤20) | P2 |
| `0x24` | `INSERT_SET` | kind | Warm | 세션 중 | 현실 웜업 처방(`WeightModel.warmupSpec`, 예: 빈봉 20kg × 12회, 휴식 60초, 본세트 격리) / 드롭 삽입 | **P1 승격** (07 v2.4 `설정` #1) |
| `0x25` | `REMOVE_REMAINING` | slot | Warm | 세션 중 | 해당 종목 미완료 세트 제거(완료 보존) | P2 |
| `0x26` | `(보류 — 구 LINK_GROUP)` | – | – | – | **v2.4 보류**: 별도 슈퍼세트 교대 토글 폐기(직전 미완료 종목 #1 ★ 핀으로 대체) | 미사용 |
| `0x27` | `REST_PIN` | 초 | Warm | 세션 중 | **종목별 영구 휴식 고정** + 현재 휴식 경과 시간 기준 즉시 차감/초과 재계산(오늘 + Overlay) | P1 |
| `0x28` | `END_EXERCISE` | – | Warm | 세션 중 | 현재 종목 남은 세트 생략 후 다음 종목 | P1 |
| `0x29` | `PIN_WARMUP` | – | Warm | 웜업 세트 중 | 현재 웜업 세트(`W1`)의 중량·횟수·60초 휴식을 프로필 Overlay(`warmupPins`)에 영구 고정 | P1/P2 |
| `0x40` | `START_SESSION` | routineId | Cold | `IDLE` | 세션 구성 + 프리로드 작업 예약 | P1 |
| `0x41` | `RESUME_SESSION` | – | Cold | `IDLE` | A/B에서 복원된 세션 재개 | P1 |
| `0x42` | `FINISH_SESSION` | – | Cold | 세션 중 | 요약 → 히스토리 커밋(시분할) | P1 |
| `0x43` | `DISCARD_SESSION` | – | Cold | 세션 중 | 기록 없이 폐기 | P1 |
| `0x44` | `COMMIT_ROUTINE` | – | Cold | 세션 중/종료 | 「오늘 구성으로 기본 루틴 업데이트」 | P2 |
| `0x45` | `SET_SETTING` | `key<<16 \| value` | Cold | 언제나 | 전략 플래그·체중·심박 임계치 | P1(전략 플래그) |
| `0x50`~`0x5F` | `CARDIO_*` | 프리셋 등 | Hot/Cold | 유산소 | 인터벌·인클라인 워킹(§1-6) | P2 |
| `0x80`~`0x9F` | `NAV_OPEN`, `NAV_BACK`, `CURSOR`, `SELECT`, `FOCUS_TOGGLE`, `STEP_CYCLE`, `CONSUME` | 화면 ID 등 | Hot | – | **UiState 전용**(도메인 불변). `STEP_CYCLE`: `stepIdx = (stepIdx+1)%3` | P1 |

> `ADJ_*`/`SET_*`의 "대상 세트"는 Phase가 `IN_SET`이면 현재 세트, 휴식 계열이면 **다음 세트**다. 즉 PRD의 "휴식 중 다음 세트 중량 미리 조정"과 "운동 화면에서 횟수 조정"이 같은 액션으로 처리된다. UX는 포커스(`FOCUS_TOGGLE`)와 키 매핑만 결정하면 된다.

#### Domain Phase 상태 머신

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> PREPARING : START_SESSION
    IDLE --> PREP : RESUME_SESSION
    PREPARING --> PREP : SYS_READY (프리로드 완료)
    PREP --> IN_SET : ENTER_SET 또는 UNDO_LAST
    IN_SET --> RESTING : COMPLETE_SET
    IN_SET --> ALL_DONE : COMPLETE_SET (마지막 세트 · 무진동)
    IN_SET --> TIMED_RUNNING : TIMED_START (초 종목)
    TIMED_RUNNING --> TIMED_PAUSED : TIMED_PAUSE
    TIMED_PAUSED --> TIMED_RUNNING : TIMED_PAUSE
    TIMED_RUNNING --> TIMED_DONE : SYS_TIMED_DONE (차분 진동 2회, 0Hz)
    TIMED_DONE --> RESTING : COMPLETE_SET (07: START로 확정)
    TIMED_DONE --> ALL_DONE : COMPLETE_SET (마지막 세트 · 무진동)
    TIMED_RUNNING --> RESTING : TIMED_FINISH
    TIMED_PAUSED --> RESTING : TIMED_FINISH
    RESTING --> REST_OVERTIME : SYS_REST_DUE (여유 진동 5회, 1Hz 초과 카운트업)
    REST_OVERTIME --> REST_OVERTIME_SLEEP : SYS_REST_SLEEP (+15분 경과, 0Hz 절전)
    RESTING --> IN_SET : ENTER_SET (조기 진입)
    REST_OVERTIME --> IN_SET : ENTER_SET
    REST_OVERTIME_SLEEP --> IN_SET : ENTER_SET
    RESTING --> IN_SET : UNDO_LAST
    REST_OVERTIME --> IN_SET : UNDO_LAST
    REST_OVERTIME_SLEEP --> IN_SET : UNDO_LAST
    ALL_DONE --> IN_SET : UNDO_LAST
    ALL_DONE --> FINISHING : FINISH_SESSION
    RESTING --> FINISHING : FINISH_SESSION
    REST_OVERTIME --> FINISHING : FINISH_SESSION
    REST_OVERTIME_SLEEP --> FINISHING : FINISH_SESSION
    PREP --> FINISHING : FINISH_SESSION
    FINISHING --> FINISHED : 히스토리 커밋 완료
    FINISHED --> [*]
```

- `PREP`은 **① 운동 전 중량 선택(0Hz · 다크)**(세션 첫 세트, 재개 직후, 순서 변경 직후)이며 `RESTING`/`REST_OVERTIME`과 쌍둥이 레이아웃을 쓴다.
- `REST_OVERTIME`은 v2.4 확정에 따라 0초 도달 시 여유 5회 진동 직후 **초과 시간(`+00:01`…)을 1Hz로 카운트업**한다. 15분(`900초`) 이상 미조작 시 `SYS_REST_SLEEP`으로 **`REST_OVERTIME_SLEEP` (`+15:00+`, 정적 0Hz 절전)**에 자동 진입해 방치 배터리를 차단한다.

#### Screen = f(Phase, Overlay)

`UiState`는 Phase에서 기본 화면을 파생하고 메뉴 같은 오버레이만 스스로 보관한다. 예: `PREP` → ① 「운동 전 중량 선택(`SCR_PREP`, 다크·0Hz)」, `IN_SET` → ② 「세트 기록(`SCR_WORK`, 화이트 반전 + `기록`·0Hz)」, `RESTING`/`REST_OVERTIME`/`REST_OVERTIME_SLEEP` → ③ 「휴식 · 중량 선택(`SCR_REST`, 다크)」, `TIMED_*` → 시간 세트 화면, `ALL_DONE`/`FINISHED` → 요약. 2원화 메뉴(`설정` / `종목 전환`·대체·추가·휴식·세트 수·종료 확인)는 오버레이 스택(깊이 ≤ 3)으로 그 위에 얹는다.

#### ViewModel 필드 카탈로그 (UX v2.4 확정 표시 재료)

| 필드 | 타입 | 갱신 조건(ChangeMask) | 비고 |
|---|---|---|---|
| `exTitle`, `exTitleNext` | 잘린 String 참조 | `CM_CURSOR`, `CM_ORDER` | `TextCache` 결과(폭·줄 수는 UX 레이아웃 박스 기준) |
| `phaseBadgeStr` | 고정 String 참조 | `CM_PHASE`, `CM_CURSOR` | `"중량 선택"`(PREP/REST), `"웜업"`, `"기록"`, `"웜업 기록"` |
| `setDoneCount`, `setTotal`, `setKind` | Number | `CM_CURSOR` | 세트 도트(`● ● ○`) 및 본/웜업/드롭 구분 |
| `draftKgStr`, `draftRepsStr`, `unit` | String/Number | `CM_DRAFT` | 초 종목은 `repsStr`이 초 |
| `focus` | Number | `CM_UI` | 기록 화면 `횟수` ↔ `무게(최소단위 고정)` |
| `stepIdx`, `stepLabelStr`, `minStepLabelStr` | Number / String | `CM_UI`, `CM_CURSOR` | 4시 단위 배지(`"±2.5"`/`"±10"`/`"1칸"`/`"5초"` + 3점 `●○○`), 기록 수정 배지(`"무게 수정 (±2.5)"`) |
| `prevRecordStr` | String 또는 null | `CM_CURSOR` | **`"직전 40kg × 10회"`** 또는 `"직전 45초"` (없으면 `"첫 기록"`) |
| `recRepsStr`, `isEpleyRec` | String / Boolean | `CM_DRAFT`, `CM_CURSOR` | **`"11회 추천"`** (`목표`·`(환산)`·`↑+1회` 삭제). `isEpleyRec`이면 노랑, 아니면 초록 강조 |
| `hintStr` | String 또는 null | `CM_DRAFT` | 하한 대폭 미달 시 **`"직전 6회 · 감량 권장"`** (빨강 필) |
| `restStr`, `restState` | String/Number | `CM_TIMER`, `CM_PHASE` | 카운트다운 `"02:18"` 또는 초과 **`"+00:20"`** / 절전 **`"+15:00+"`**. 초가 바뀔 때만 갱신 |
| `hrAlert`, `hrBpmStr` | Boolean / String | Phase 2 | 165bpm 이상(히스테리시스 160), 평소 0px 완전 숨김 |
| `menuTitle`, `menuItems[≤8]`, `menuCursor` | String 배열/Number | `CM_UI` | 행 폭 기준 잘린 문자열 (`설정` 3~4행 / `종목 전환` 리스트) |
| `summary*` | Number/String | `CM_PHASE` | 완료 세트 수·시간·열량·루틴 변경 여부 |
| `persistWarn` | Boolean | 저장 오류 시 | 저장 공간 부족 등 |

### 1-5. Dispatcher

```monkeyc
// app/Dispatcher.mc — 모든 상태 변경의 유일한 입구
module Dispatcher {
    function dispatch(act as Number, arg as Number) as Void {
        var now = System.getTimer();
        Perf.inputStart(act, now);                       // (:debug) 구현, (:release)는 빈 함수
        var cm;
        if (act >= 0x80)      { cm = UiState.reduce(act, arg); }
        else if (act < 0x20)  { cm = SessionCore.reduce(act, arg, now, Clocks.epoch(now)); }  // epoch: 할당 없는 산술(§2-2)
        else if (act < 0x40)  { cm = Routes.edit(act, arg, now); }     // P1: REST_PIN(+07이 앞당긴 편집 액션), P2: SessionEdit
        else if (act < 0x50)  { cm = Lifecycle.reduce(act, arg, now); } // Cold: TaskQueue 예약만
        else                  { cm = Routes.cardio(act, arg, now); }   // P2
        if (cm == 0) { return; }
        if ((cm & CM_PERSIST) != 0) { Persistence.markDirty(now); }        // 정수 대입 2개
        if ((cm & CM_PROFILE) != 0) { Persistence.markProfileDirty(now); }
        if ((cm & CM_TIMERS)  != 0) { Clocks.sync(now); }                  // 1Hz on/off, deadline 재계산
        if ((cm & CM_EVENTS)  != 0) { Scheduler.set(SL_TASK, now + 50); }  // 프레임 뒤 EventBus 소비
        if ((cm & CM_VISIBLE) != 0) { ViewModel.invalidate(cm); WatchUi.requestUpdate(); }
    }
}
```

- `Routes.edit`/`Routes.cardio`는 부팅 시 등록되는 함수 참조가 아니라 **컴파일 타임 분기**(코드 범위 `switch`)다. Phase 2 모듈이 없으면 `CM_REJECT`만 반환한다. `Method` 객체를 핫패스에서 만들지 않기 위해서다.
- 여러 입력이 한 프레임 사이에 몰리면 `invalidate`가 마스크를 OR로 누적하고, `onUpdate`에서 한 번만 `refresh`한다(입력 병합).

### 1-6. Phase 1 / 2 / 3 모듈 격리 전략

Phase 2·3 기능은 아래 **4개의 Port**에만 붙는다. Phase 1 핫패스(`SessionCore`, `DualAnchor`, `Dispatcher`, `Scheduler`, `MainView`)의 코드는 바뀌지 않는다.

| Port | 형태 | 붙는 기능 |
|---|---|---|
| **P-Route** | Dispatcher 코드 범위(`0x20–0x3F` 편집, `0x50–0x5F` 유산소) | `SessionEdit`(대체·추가·세트 수·제거·슈퍼세트·루틴 커밋), `CardioEngine` |
| **P-Event** | `EventBus` 링 버퍼(8칸 × 8B ByteArray) 소비자 | `Feedback`(P1), `FitSink`(P2), `Perf`(debug) |
| **P-Tick** | Scheduler 1Hz 틱 / 입력 시점 훅 `onTickSample(now)` | `HrSource`(P2, 별도 센서 콜백 없음) |
| **P-Plan** | `Planner.plan(slot, l2, cfg)` 순수 함수 1개 | P1: 직전 값 유지 스텁 → P2: `Progression`(조건부 1회 달성 등 전략) |

| 모듈 | Phase | Port | 미장착 시 | 예상 코드 / 힙 |
|---|---|---|---|---|
| `SessionCore`·`DualAnchor`·`WeightModel`·`Catalog`·`SessionStore` | P1 | (코어) | — | 코어 |
| `Persistence`·`Scheduler`·`Feedback`·`TextCache`·`Preloader` | P1 | (코어) | — | 코어 |
| `Planner` 스텁(직전 완료값/루틴 기본값) | P1 | P-Plan | — | ~0.5KB |
| `Progression`(전략 3종) | P2 | P-Plan | 스텁 동작 | +2KB 코드 |
| `SessionEdit`(대체 그래프·부위별 2단·세트 수·제거·슈퍼세트·커밋) | P2 | P-Route | `CM_REJECT` | +4KB 코드 |
| `FitSink`(6B LAP) | P2 | P-Event + Lifecycle 훅 `begin/end` | `NullSink` | +1.5KB 코드, +1.5KB 힙 |
| `HrSource`(고심박 배지) | P2 | P-Tick | 항상 null | +0.5KB 코드 |
| `CardioEngine`(인터벌·인클라인) | P2 | P-Route + `SessionStore.kind=2` | 메뉴 미노출 | +2.5KB 코드, +0.3KB 힙 |
| 시각 폴리싱 렌더러 | P3 | `screens/*` 교체 | 와이어프레임 | 비트맵 상주 금지 |
| App Settings 연동 | P3 | Boot 단계 Overlay 병합 | 시드/Overlay | +1KB 코드 |
| PC FIT 리포트 파서 | P3 | 6B LAP + `sess_id` 계약(§5-9) | — | PC 측 |

**누수 방지 규칙(참조 카운팅 대응)**: 플러그인은 모듈 수준 싱글턴이며 소유자에 대한 역참조를 갖지 않는다. 불가피한 역참조는 `weak()`를 쓴다. `ActivityRecording` 세션 등 큰 객체는 `end()`에서 반드시 `null`로 끊는다. `Method` 객체는 부팅 시 1회 만들어 재사용한다.

### 1-7. 단일 View 전략

- `getInitialView()`는 `[MainView, InputAdapter]` 한 쌍만 반환한다. 이후 `pushView`/`switchToView`를 쓰지 않는다.
- 메뉴·확인 대화상자도 `MainView` 안의 리스트 렌더러로 그린다. 네이티브 `Menu2`는 push/pop 전환 비용, 레이아웃 로드, 외형 불일치가 있어 쓰지 않는다.
- 앱 종료는 `HOME`에서 `onBack`이 `false`를 반환해 OS가 뷰를 pop하게 하는 경로 **하나뿐**이다. 세션 중 루트 화면에서 `BACK`은 항상 소비된다(실수로 앱을 나가면 휴식 종료 진동을 받을 수 없기 때문).

---

## 2. 128KB 친화적 데이터 모델 & 정량적 RAM 예산 (목표 피크 `< 50KB`)

### 2-1. Monkey C 메모리 비용 모델 (가정 단가 → `M0`에서 실측 보정)

| 표현 | 가정 비용 | 비고 |
|---|---|---|
| 값 슬롯(Number/Float/Boolean/Char/null) | ≈ 5B | 타입 태그 + 4B 값 |
| `Array` | 헤더 ≈ 16B + 슬롯 × 5B | 중첩 시 행마다 헤더 |
| `ByteArray` | 헤더 ≈ 16B + 1B/원소 | 패킹 대상 |
| `String` | 헤더 ≈ 16B + UTF-8 바이트(한글 3B/자) | 시드 종목명 평균 16B, 최대 32B(실측) |
| `Dictionary` | 헤더 ≈ 32B + 엔트리당 ≈ 25B | 런타임 상태에 사용 금지 |
| 클래스 인스턴스 | 헤더 ≈ 24B + 멤버 × 5B | 런타임에 여러 개 만들지 않음 |
| `Long`/`Double` | 박싱 객체 ≈ 16B | 사용 금지(정수 ×10 고정소수) |
| `Method` | ≈ 16~24B | 부팅 시 1회 생성·재사용 |

`M0`의 `MemProbe`가 각 표현을 100개씩 만들고 `System.getSystemStats().usedMemory` 차이를 100으로 나누어 실측 단가를 구한다. 실측이 가정보다 크면 §2-7 표를 다시 쓰고 게이트를 재평가한다.

### 2-2. 패킹 원칙 — 같은 60세트를 네 가지로 들었을 때 (위 가정 단가 적용)

| 표현 | 계산 | 크기 |
|---|---|---|
| 세트마다 Dictionary(8키) | 60 × (32 + 8×25) + 배열 316 | ≈ 14.2KB |
| Array of Arrays(8슬롯) | 60 × (16 + 8×5) + 316 | ≈ 3.7KB |
| Flat parallel arrays(8개 × 60) | 8 × (16 + 60×5) | ≈ 2.5KB |
| **패킹 ByteArray(12B/세트)** | 60 × 12 + 16 | **≈ 0.74KB** — 게다가 **그대로 저장 포맷** |

규칙:

1. 런타임 상태는 **고정 크기 `ByteArray` + 오프셋 상수(`const`)**로 표현한다. 컴파일러가 상수를 치환하므로 오프셋 계산 비용은 0이다.
2. 무게는 **`kg × 10` 정수**(UINT16, 0.1kg 해상도, 최대 6553.5kg)로 통일한다. FIT `weight_x10`과 같은 단위다.
3. 핫패스의 다바이트 읽기/쓰기는 `encodeNumber`/`decodeNumber`(옵션 Dictionary 할당) 대신 **비트 연산 헬퍼**를 쓴다.
4. 시각은 실행 중에는 `System.getTimer()`(ms, 랩어라운드 안전하도록 항상 **차이**로 비교), 저장 시에는 epoch 초(UINT32)를 쓴다. `Time.now()`는 호출마다 `Moment` 객체를 만들므로 핫패스에서 쓰지 않는다. 부팅·`onShow`·세션 시작 때만 `_epoch0 = Time.now().value()`, `_t0 = getTimer()`를 기록하고, 이후 `Clocks.epoch(now) = _epoch0 + (now − _t0) / 1000`으로 할당 없이 계산한다.

```monkeyc
// core/Bytes.mc — 할당 0 헬퍼 (리틀 엔디언)
module Bytes {
    function u16(b as ByteArray, o as Number) as Number { return b[o] | (b[o + 1] << 8); }
    function put16(b as ByteArray, o as Number, v as Number) as Void { b[o] = v & 0xFF; b[o + 1] = (v >> 8) & 0xFF; }
    function u32(b as ByteArray, o as Number) as Number { return u16(b, o) | (u16(b, o + 2) << 16); }
    function put32(b as ByteArray, o as Number, v as Number) as Void { put16(b, o, v & 0xFFFF); put16(b, o + 2, (v >> 16) & 0xFFFF); }
    function fletcher16(b as ByteArray, from as Number, to as Number) as Number {
        var s1 = 0;
        var s2 = 0;
        for (var i = from; i < to; i++) { s1 = (s1 + b[i]) % 255; s2 = (s2 + s1) % 255; }
        return (s2 << 8) | s1;   // 960B 기준 약 6천 바이트코드 → watchdog(120,000) 대비 5%
    }
}
```

### 2-3. 카탈로그(50~60종) · 근육군 · 대체 그래프 · 기구 프리셋 · 오버라이드 · 비균등 무게표

#### 카탈로그 레코드 (종목당 16B, 60종 = 960B)

| 오프셋 | 크기 | 필드 | 인코딩 |
|---|---|---|---|
| 0 | 1 | `equip` | bit0-2 기구(0 barbell, 1 pin, 2 dumbbell, 3 assisted, 4 bodyweight, 5 timed, **6 plate_heavy**) · bit3 단위=초 · bit4 tombstone(삭제됨) |
| 1 | 1 | `group` | bit0-2 근육군(0~5) · bit4-7 그룹 내 이름 인덱스(0~15) |
| 2 | 1 | `stepX10` | 0 = 기구 프리셋 사용, 그 외 오버라이드(2.5kg → 25) |
| 3 | 1 | `tableId` | 비균등 무게표 ID, `0xFF` = 없음 |
| 4 | 2 | `minKgX10` | `0xFFFF` = 프리셋 |
| 6 | 2 | `maxKgX10` | `0xFFFF` = 프리셋 |
| 8 | 1 | `defMinReps` | 카탈로그에서 추가할 때 기본값 |
| 9 | 1 | `defMaxReps` | 〃 |
| 10 | 1 | `defRest5` | 휴식 ÷ 5초(최대 1275초) |
| 11 | 1 | `metX10` | MET × 10(요약 열량 참고용) |
| 12 | 4 | `swap[4]` | **대체 그래프** 이웃 종목 ID 4개, `0xFF` = 없음 |

- **근육군 6종**은 이름 문자열만 리소스에 있고 런타임에는 ID(0~5)뿐이다. 「종목 추가」 1단계 정렬("오늘 루틴 부위 최상단")은 세션 Slot들의 `group` 비트를 OR한 6비트 마스크로 O(16)에 계산한다.
- **대체 그래프**는 종목마다 이웃 4개 고정 배열이므로 「이 운동 대체」 후보 계산은 O(1), 메모리는 종목당 4B다. 방향성 그래프이며 대칭은 생성기가 경고만 한다.
- **기구 프리셋 6종 + timed**는 코드 상수 표(기구별 3단 순환/최소단위/범위/역방향)이며, `plate_heavy`는 기존 3비트 `equip(0~7)`에 편입되어 **RAM 증가 0B**다. 종목 레코드가 오버라이드하지 않으면 프리셋을 쓴다.

| 기구 | 준비/휴식 3단 순환 (`BACK`) | 기본 시작 | 기록 수정 고정(`ARG_MIN_STEP`) | 범위(기본) | 특이 |
|---|---|---|---|---|---|
| `barbell` | `±2.5 → ±5 → ±10` | `±2.5` *(0kg 시 `±10`)* | **`±2.5kg`** | 0~300kg | 웜업 최소 빈봉 20kg |
| `plate_heavy` | **`±10 → ±5 → ±2.5`** | **`±10`** | **`±2.5kg`** | 0~500kg | 레그프레스·핵스쿼트 등 |
| `pin` | `±1 → ±5 → ±10` | `±1` *(0kg 시 `±5`)* | **`±1kg`** | 0~200kg | 머신별 비균등 스택은 `tableId`로 |
| `dumbbell` | `1칸 → 2칸 → 3칸` | `1칸` | **`1칸`** | 0~60kg | 헬스장 랙은 `tableId`로(예: 12→13→15→17.5) |
| `assisted` | `±2.5 → ±5 → ±10` | `±2.5` | **`±2.5kg`** | 0~150kg | 숫자가 작을수록 무거움(방향 반전) |
| `bodyweight` | — | — | — | 0kg = 맨몸 | 추가 중량 허용, 0kg은 자동 증량 금지 |
| `timed` | **`5초 → 10초 → 1초`** | **`5초`** | *(일시정지 5초/1초)* | — | 단위 초, 무게 `kg` 미표시 |

#### 비균등 무게표

`wtBin` ByteArray: `[테이블 수 n][테이블0: 길이 L, kgX10 × L (UINT16)]…`. 테이블 ≤ 8개 × 항목 ≤ 32개 → 최대 520B. 정렬·중복 없음은 생성기가 검증한다.

#### `WeightModel` — 균등/비균등/보조 · 3단 순환 · 웜업 처방을 하나의 순수 모듈로

```monkeyc
// core/WeightModel.mc
// 모든 무게 모델을 "정수 인덱스 ↔ kg×10"으로 추상화 → Dual-Anchor·Progression·UI가 모델 종류를 몰라도 됨
function idxFloor(ex, kgX10) as Number   // kg 이하 최대 격자 인덱스 (균등: 산술 O(1), 표: 이진 탐색 ≤5회)
function idxCeil(ex, kgX10) as Number    // kg 이상 최소 격자 인덱스
function kgAt(ex, idx) as Number         // 범위 클램프 후 kg×10
function offset(ex, kgX10, steps) as Number {
    if (steps == 0) { return kgX10; }
    // 격자 밖 값(예: 랫풀다운 41.3kg)에서 +1은 "바로 위 격자"(42.5), -1은 "바로 아래 격자"(40.0)
    var i = (steps > 0) ? idxCeil(ex, kgX10 + 1) + (steps - 1) : idxFloor(ex, kgX10 - 1) + (steps + 1);
    return kgAt(ex, i);
}
function stepsBetween(ex, a, b) as Number { return idxFloor(ex, b) - idxFloor(ex, a); } // 앵커 편차
function defaultStepIdx(ex, kgX10) as Number {                                          // 07 v2.4 시작 단위
    var eq = equip(ex);
    if (eq == EQ_PLATE_HEAVY) { return 0; }                                             // 항상 ±10
    if (kgX10 == 0 && eq == EQ_BARBELL) { return 2; }                                   // 0kg 바벨 → ±10
    if (kgX10 == 0 && eq == EQ_PIN)     { return 1; }                                   // 0kg 핀 → ±5
    return 0;
}
function stepMin(ex, kgX10, dir) as Number { return offset(ex, kgX10, dir); }           // 기록 화면(IN_SET) 최소단위 고정
function stepByIndex(ex, kgX10, dir, stepIdx) as Number {                               // 준비/휴식 3단 순환
    var eq = equip(ex);
    if (eq == EQ_DUMBBELL || hasTable(ex)) { return offset(ex, kgX10, dir * (stepIdx + 1)); } // 1/2/3칸
    var deltaX10 = STEP_TABLE_X10[eq * 3 + stepIdx];                                    // 예: barbell [25,50,100], plate_heavy [100,50,25]
    return clampKg(ex, kgX10 + dir * deltaX10);
}
function warmupSpec(ex, mainKgX10) as Number {                                          // 패킹 반환: kgX10 | (reps << 16)
    var eq = equip(ex);
    if (eq == EQ_BARBELL)     { return (mainKgX10 <= 450) ? (200 | (12 << 16)) : (round50(mainKgX10 / 2) | (10 << 16)); }
    if (eq == EQ_PLATE_HEAVY) { return max(200, round100(mainKgX10 / 2)) | (12 << 16); }
    if (eq == EQ_PIN)         { return max(50,  round50(mainKgX10 / 2))  | (12 << 16); }
    if (eq == EQ_DUMBBELL)    { return kgAt(ex, idxFloor(ex, mainKgX10 * 55 / 100)) | (12 << 16); }
    if (eq == EQ_ASSISTED)    { return clampKg(ex, mainKgX10 + 100) | (10 << 16); }
    return 0 | (12 << 16);
}
function easier(ex, a, b) as Boolean { return isAssisted(ex) ? (a > b) : (a < b); }    // a가 b보다 쉬움
function effLoad(ex, kgX10, bodyX10) as Number { return isAssisted(ex) ? (bodyX10 - kgX10) : kgX10; }
```

### 2-4. 상주 vs 온디맨드 트레이드오프

| 데이터 | 크기 | 위치 | 결정 | 이유 |
|---|---|---|---|---|
| 카탈로그 숫자 메타 | 960B | `jsonData` Base64 문자열 → 부팅 시 `convertEncodedString`로 ByteArray 1개 | **상주** | 대체·추가·무게 이동·핫패스 전부에서 참조. 1KB로 I/O 0회 확보 |
| 비균등 무게표 | ≤ 520B | 〃 | **상주** | 핫패스(`ADJ_WEIGHT`)에서 사용 |
| 종목명(60개, 평균 16B) | 원문 ≈ 1KB(String 객체 기준 ≈ 2KB) | 근육군별 `jsonData` 배열 6개(그룹당 ≤ 15개, PRD 기대 6~10개) | **온디맨드 + 캐시** | 세션 Slot 이름은 세션 시작 Cold 단계에서 로드, 대체 후보는 휴식 중 Warm 프리페치, 「추가」 2단계는 그룹 1개 로드 |
| 코드 리터럴 문자열 | — | — | **금지(UI 고정 문구 제외)** | 코드/상수 섹션은 힙에 상주하므로 데이터 문자열은 리소스로 |
| ByteArray 리터럴 `[...]b` | — | — | **금지** | 원소마다 바이트코드가 생겨 코드 크기(=힙)를 키울 위험. 데이터는 리소스로 |
| 루틴 테이블 | 현재 264B, 최대 ≈ 0.9KB | `jsonData` Base64 | **상주(부팅 시)** | 홈 목록·세션 시작·루틴 커밋에 필요 |
| 루틴 이름 | 6 × ≈ 30B | `jsonData` 배열 | 상주 | 홈 화면 |
| L1 히스토리 인덱스 | 480B | Storage 키 4 | **상주** | 대체·추가 시 최근 기록 자동 로드를 I/O 0회로 |
| L2 히스토리 상세 | 종목당 ≤ 335B | Storage 키 `100+exId` | **일시 로드 후 해제** | 세션 시작 시 계획 계산에만 필요(§2-6) |
| 근육군·UI 문구 | 수백 B | `strings.xml` | 화면 진입 Warm 프리페치 | — |

카탈로그 숫자 메타를 코드 상수 배열 대신 Base64 리소스로 두는 이유는, 배열 리터럴이 원소 수만큼 바이트코드를 늘리고 그 코드가 다시 힙을 차지하기 때문이다(§0-3 "코드도 힙에 로드됨"). Base64 문자열(≈1.3KB)은 부팅 시 잠깐 존재하다 해제된다.

### 2-5. 활성 세션 저장소 레이아웃 (1회 세션 최대 60세트, 종목당 본세트 최대 20세트)

`SessionStore.buf` = **고정 960B ByteArray**. 메모리 표현이자 A/B 저장 포맷이다.

**헤더 (0~31, 32B)**

| 오프셋 | 크기 | 필드 | 설명 |
|---|---|---|---|
| 0 | 2 | `magic` | `'F','2'` |
| 2 | 1 | `schema` | 포맷 버전(마이그레이션 키) |
| 3 | 1 | `kind` | 0 없음, 1 근력, 2 유산소(P2) |
| 4 | 2 | `chk` | Fletcher-16, `[6, 960)` 범위 |
| 6 | 2 | `lastMin` | 마지막 상태 변경 시각(`startEpoch` 기준 분, UINT16, 상한 65535). 07 `SCR_RESUME_GATE`(마지막 조작 ≥ 30분) 판정용. 버퍼 길이는 `schema`별 상수와 `ByteArray.size()`로 검증한다 |
| 8 | 4 | `gen` | 단조 증가 세대. **슬롯 = gen 홀짝** |
| 12 | 2 | `seedRev` | 세션 시작 시 카탈로그 리비전 |
| 14 | 1 | `routineId` | |
| 15 | 1 | `phase` | 도메인 Phase |
| 16 | 4 | `startEpoch` | 세션 ID 겸용(히스토리·FIT 멱등 키) |
| 20 | 4 | `restEndEpoch` | 휴식 종료 시각(0 = 없음). 재개 시 남은 시간 복원 |
| 24 | 1 | `curSlot` | |
| 25 | 1 | `curSet` | 전역 세트 인덱스 |
| 26 | 1 | `seq` | 완료 순번 카운터 |
| 27 | 1 | `restTotal5` | 현재 휴식 기준 총시간 ÷ 5초(구 `extendCount` 재활용, 0B 증가). `REST_PIN` 경과 시간 즉시 차감 계산용 |
| 28 | 1 | `nSlots` | ≤ 16 |
| 29 | 1 | `nSets` | ≤ 60 |
| 30 | 2 | `histMask` | 종료 커밋 진행 비트마스크(Slot별) |

**Slot 순서 (32~47, 16B)**: `slotOrder[16]` — 수행 순서. 순서 변경(`MOVE_NEXT`)은 이 16B만 수정한다(O(16)).

**Slot 레코드 (48~239, 16 × 12B)**

| 오프셋 | 크기 | 필드 | 설명 |
|---|---|---|---|
| 0 | 1 | `exId` | 카탈로그 ID |
| 1 | 1 | `flags` | bit0-2 예약(구 슈퍼세트 그룹, v2.4 미사용) · bit3 제거됨 · bit4-5 계획 출처(시드/L1/L2) · bit6 L2 보정 대기 |
| 2 | 1 | `firstSet` | 세트 배열 시작 인덱스 |
| 3 | 1 | `nSets` | 이 Slot의 세트 수(웜업·드롭 포함) |
| 4 | 2 | `restSec` | 오늘 적용 휴식 |
| 6 | 1 | `minReps` | |
| 7 | 1 | `maxReps` | |
| 8 | 1 | `lastDone` | **Anchor 캐시**: 마지막 완료 본세트 인덱스, `0xFF` = 없음 |
| 9 | 1 | `reason` | bit0-3 추천 이유 코드 · bit4-5 배지 종류(신규/kg/회/유지) |
| 10 | 2 | `badgeDelta` | 지난번 대비 변화량(부호 있는 16비트: kg×10 또는 회) |

**Set 레코드 (240~959, 60 × 12B)** — 같은 Slot의 세트는 연속 구간(`firstSet`부터 `nSets`개)

| 오프셋 | 크기 | 필드 | 설명 |
|---|---|---|---|
| 0 | 1 | `slot` | 소속 Slot |
| 1 | 1 | `flags` | bit0-1 상태(0 미완료, 1 완료, 2 생략) · bit2-3 종류(0 본, 1 웜업, 2 드롭) · bit4 `manualKg` · bit5 `manualReps` |
| 2 | 1 | `seq` | 완료 순번(0 = 미완료). Undo는 최대 `seq`를 되돌림 |
| 3 | 1 | `prevReps` | 직전 세션 동일 세트 실제 횟수/초(`0xFF` = 기록 없음, 기존 예약 1B 재활용 → `직전 40kg × 10회` 0B·0 I/O 표시) |
| 4 | 2 | `planKgX10` | **코칭 목표 중량(불변)** |
| 6 | 2 | `planReps` | **코칭 목표 횟수/초(불변)** |
| 8 | 2 | `valKgX10` | 완료: 실제 수행값 / 미완료: `manualKg`일 때 수동값 |
| 10 | 2 | `valReps` | 〃 |

- 세트 삽입·제거·대체 분할은 960B 안에서 최대 720B 이동(`memmove` 루프)이며 **Warm 등급** 작업이다. Hot 액션은 레코드 이동이 없다.
- 한도 강제: `nSets == 60`이면 삽입·추가 거부(`CM_REJECT`), Slot당 본세트 20개 초과 거부. UX에는 거부 피드백만 노출한다.
- 유산소(`kind = 2`)는 같은 960B 버퍼의 다른 페이로드 해석을 쓴다(세그먼트 ≤ 32 × 3B, P2).

### 2-6. 히스토리 2계층 & 프리로드 전략 (종목당 최근 3회)

**L1 요약 인덱스** — Storage 키 `4`, 전 종목 × 8B = 480B, **상주**

| 오프셋 | 크기 | 필드 |
|---|---|---|
| 0 | 2 | `lastDay`(2024-01-01 기준 일수, 0 = 기록 없음) |
| 2 | 2 | `topKgX10`(최근 세션의 마지막 완료 본세트 중량) |
| 4 | 1 | `topReps` |
| 5 | 1 | `nMain`(완료 본세트 수) |
| 6 | 1 | `streak`(같은 중량·구성으로 전 세트 상한 달성 연속 횟수) |
| 7 | 1 | `flags`(기록 있음 · 최근 전부 생략 · 초 단위 · 보조 · 혼합 중량) |

**L2 상세** — Storage 키 `100 + exId`, 종목당 1개 값

```
[ver u8][n u8 (≤3, 최신 우선)]
레코드: sessionId u32 | cfgFlags u8 | plannedMain u8 | minReps u8 | maxReps u8 | rest5 u8 | stepX10 u8 | nSets u8
        + 세트 × 5B: kgX10 u16 | reps u8 | planReps u8 | status u8
→ 레코드 = 11 + 5n 바이트. 전형(3세트) 26B × 3 = 80B, 최악(20세트) 111B × 3 = 335B
```

`docs/03`의 판정(목표 미달, 2회 연속, 구성 동일성)에 필요한 정보만 남기고 RIR·reasonCode·policyApplied 같은 v0.1 필드는 버린다.

**프리로드 전략**

| 시점 | 읽기 | RAM 수명 |
|---|---|---|
| 앱 부팅(Cold) | 프로필 `3`, L1 `4`, 세션 A/B `1`·`2` | 프로필·L1 상주, A/B는 채택 후 사본 해제 |
| 세션 시작(Cold, 시분할) | 오늘 Slot 종목의 L2(≤ 12개) | **계획·배지 계산 후 즉시 해제** |
| 운동 중 세션 내 종목 전환 | **0회** | 계획이 세션 스토어에 이미 있음 |
| 대체·추가(Warm) | 입력 경로 **0회**: L1로 즉시 계획 → 프레임 후 TaskQueue가 L2 1개를 읽어 **보정**(해당 Slot에 완료·수동 입력이 없을 때만) | L2 1개(≤ 335B) 일시 |
| 세션 재개 | 0회(세션 스토어가 자급자족) | — |
| 세션 종료(Cold, 시분할) | Slot별 L2 read-modify-write 1개씩 + L1 1회 | 키당 ≤ 0.7KB 일시 |

`SWAP_L2_REFINE` 플래그를 끄면 대체·추가 시에도 디스크 읽기가 0회가 된다(대신 그날 그 종목은 L1 기반 "지난 기록 유지" 계획만 적용).

### 2-7. 컴포넌트별 정량적 RAM 예산 (릴리즈 빌드, 최악값, 단위 KB)

**상주(운동 중 정상 상태)**

| # | 컴포넌트 | P1 | P2 | P3 | 산출 근거 |
|---|---|---|---|---|---|
| A | VM·앱 기본(AppBase/View/Delegate 인스턴스, 시스템 객체, 스택) | 4.0 | 4.0 | 4.0 | 가정, `M0` 실측 |
| B | **코드 + 상수(PRG 코드·데이터 섹션, 힙 상주)** | **20.0** | **28.0** | **30.0** | **예산 게이트**(마일스톤마다 측정) |
| C | 카탈로그(960B) + 무게표(≤520B) + 헤더 | 1.5 | 1.5 | 1.5 | §2-3 |
| D | L1 인덱스 | 0.5 | 0.5 | 0.5 | 60 × 8B |
| E | 세션 스토어 | 1.0 | 1.0 | 1.0 | 960B + 16 |
| G | 종목명 캐시 + TextCache(≤ 24 × 48B) | 1.2 | 1.2 | 1.2 | 최대 32B 이름 기준 |
| H | 루틴 테이블 + 이름 | 0.9 | 0.9 | 0.9 | 최대 8루틴 × 16항목 × 7B |
| I | 프로필 Overlay | 1.1 | 1.1 | 1.1 | §3-7 |
| J | ViewModel · UiState | 0.8 | 1.0 | 1.2 | 문자열 ≤ 12개 |
| K | Scheduler · Input · Feedback · EventBus(Timer 1, Method 1, VibeProfile 1, 배열) | 0.4 | 0.5 | 0.5 | |
| L | FIT 세션 + 필드 5개 | – | 1.5 | 1.5 | 가정, P2 `M`단계 실측 |
| M | 유산소 엔진 상태 | – | 0.3 | 0.3 | |
| | **상주 합계** | **31.4** | **41.5** | **43.7** | |

**일시(Transient) 피크 — 시점별로 겹치지 않음**

| 시점 | 일시 항목 | 일시 크기 | 그 시점 상주 | 피크 P1 / P2 / P3 |
|---|---|---|---|---|
| 부팅 | A/B 사본 2 × 0.98 + 카탈로그 Base64 1.3 + 루틴·이름 1.0 | 4.3 | G·L·M 미적재(−1.2 / −3.0 / −3.0) | ≈ 34.5 / 42.8 / 45.0 |
| **세션 시작** | L2 ≤ 12 × 0.35 + 계산 임시 0.2 | **4.4** | FIT 아직 미생성(−1.5) | **≈ 35.8 / 44.4 / 46.6** |
| 운동 중 | 프레임 문자열 0.3 + 이름 청크 0.6 + L2 보정 0.4 | 1.3 | 전부 | ≈ 32.7 / 42.8 / 45.0 |
| 종료 커밋 | 키당 RMW 0.7 + 요약 0.2 | 0.9 | 전부 | ≈ 32.3 / 42.4 / 44.6 |

**결론**: 최악 피크는 세션 시작 시점이며 **P1 ≈ 35.8KB, P2 ≈ 44.4KB, P3 ≈ 46.6KB — 모두 목표 `< 50KB`** 이다(v0.1 시뮬레이터 피크 약 80KB 대비 P1은 약 45% 수준). 하드 상한 128KB 대비 최소 81KB 여유가 있어 가정 단가가 50% 틀려도 동작은 안전하다.

**지배 항목은 B(코드)다.** 이를 관리하는 장치:

1. 마일스톤마다 `onStart` 직후 `usedMemory`(= A + B + 전역)를 기록해 예산 대비 추적한다.
2. 초과 시 대응 순서: (a) 데이터성 문자열을 리소스로 이동, (b) 작은 클래스를 모듈 함수로 병합, (c) L2 세션 시작 로드를 6개씩 두 번에 나눠 일시 피크 −2.1KB, (d) P3 시각 요소는 비트맵 상주 대신 프리미티브 드로잉.
3. 디버그 빌드는 계측 링 버퍼(+0.8KB)와 계측 코드(+≈1.5KB)를 더한다. 게이트는 **`profile` 빌드**(릴리즈 + 메모리 체크포인트 로그만, §5-10)로 판정한다.

### 2-8. 플래시(Storage) 예산 — 용량 131,072B(시뮬레이터 기준)

| 키 | 내용 | 최악 | 전형 |
|---|---|---|---|
| `1`, `2` | 세션 A/B | 2 × 0.98KB | 동일 |
| `3` | 프로필 Overlay | 1.1KB | 0.2KB |
| `4` | L1 인덱스 | 0.5KB | 0.5KB |
| `100+exId` | L2(종목당) | 60 × 0.34 = 20.1KB | 25종 × 0.08 = 2.0KB |
| | **합계** | **≈ 23.7KB (18%)** | ≈ 4.7KB |

---

## 3. Zero-I/O 영속성 · 장애 복구 · 영구 설정 오버레이

### 3-1. 입력 3단계 계약

입력 핸들러 안에서 일어나는 일은 정확히 다음 셋뿐이다.

1. **메모리 상태 갱신**: `SessionCore.reduce()` — O(1), 세션 버퍼 바이트 대입.
2. **`dirty` 마킹**: `Persistence.markDirty(now)` — 모듈 변수 정수 2개 대입(`_dirty = true`, `_lastMut = now`)과 `Scheduler.set(SL_FLUSH, …)`(이미 더 이른 시각으로 무장돼 있으면 타이머 재무장 없음).
3. **`WatchUi.requestUpdate()`** — ChangeMask에 화면 영향 비트가 있을 때만.

이 계약은 세 겹으로 보장한다: (1) 모듈 의존 규칙(§1-1) — `ui/`·`core/`에서 `Storage` 심볼 사용 시 lint 실패, (2) 디버그 빌드의 `Perf.ioInInput` 카운터 — `Persistence`가 쓰기 직전에 "현재 입력 콜백 내부인가"를 검사해 위반을 기록하고 게이트에서 0을 요구, (3) 코드 리뷰 체크리스트(부록).

### 3-2. 디바운스 · 병합 flush 정책

| 파라미터 | 값 | 의미 |
|---|---|---|
| `DEBOUNCE_MS` | 1500(1500~2000 조정 가능) | 마지막 변경 후 이만큼 입력이 없으면 flush |
| `MAX_DIRTY_MS` | 8000 | 연속 조작이 길어져도 첫 변경 후 8초 안에 1회는 flush(입력 사이 틈에서 실행) |
| `KEY_DOWN_DEFER_MS` | 300 | 키가 눌린 상태(HOLD 판정 중)이면 flush를 미룸 |
| `RETRY_BACKOFF` | 5s → 30s | `StorageFullException` 등 실패 시 |

- 10번 연타 → 마지막 입력 1.5초 뒤 **쓰기 1회**.
- 휴식 카운트다운 중 1Hz 틱과 flush가 겹치면 같은 Timer 콜백에서 렌더 요청 후 flush한다. 틱은 deadline 기반이라 flush 지연이 누적 드리프트를 만들지 않는다(§5-4).
- 입력과 flush가 정확히 겹칠 때의 최악 입력 지연 = `save_ms` 1회. 페이로드를 960B로 묶고 flush 빈도를 유휴 구간 1회로 제한해 최소화하며, `M0` `FlashProbe`로 크기별 `save_ms`를 실측해 960B가 고정 비용 구간인지 확인한다.

```monkeyc
// app/Persistence.mc (발췌)
function _dueAt() as Number {                              // min(마지막 변경 + 1.5s, 첫 변경 + 8s)
    var due = _lastMut + DEBOUNCE_MS;
    var cap = _firstMut + MAX_DIRTY_MS;
    return ((due - cap) > 0) ? cap : due;
}

function markDirty(now as Number) as Void {                // 입력 경로: 정수 대입 + deadline 등록뿐
    if (!_dirty) { _dirty = true; _firstMut = now; }
    _lastMut = now;
    Scheduler.set(SL_FLUSH, _dueAt());
}

function onFlushDue(now as Number) as Void {              // Scheduler 콜백(입력 콜백 아님)
    if (!_dirty && !_profileDirty) { return; }
    if (InputAdapter.isKeyDown()) { Scheduler.set(SL_FLUSH, now + KEY_DOWN_DEFER_MS); return; }
    if ((now - _dueAt()) < 0) { Scheduler.set(SL_FLUSH, _dueAt()); return; }   // 그 사이 새 입력이 있었음
    flushNow();
}

function flushNow() as Void {                              // onHide/onStop에서도 직접 호출
    if (_dirty) {
        var b = SessionStore.buf;
        _gen += 1;
        Bytes.put32(b, H_GEN, _gen);
        Bytes.put16(b, H_LASTMIN, Clocks.minutesSinceStart(_lastMut));         // 재개 게이트용(할당 없는 산술)
        Bytes.put16(b, H_CHK, Bytes.fletcher16(b, H_CHK_FROM, SessionStore.LEN)); // [6, 960)
        var key = ((_gen & 1) == 0) ? K_SESS_A : K_SESS_B;                     // 슬롯 = gen 홀짝
        var t0 = Perf.now();
        try {
            Storage.setValue(key, b);                                          // setValue 1회
            _dirty = false;
        } catch (e instanceof Lang.StorageFullException) {
            _gen -= 1;                                                         // 같은 세대·같은 슬롯으로 재시도
            _onWriteFail();                                                    // persistWarn + 백오프 재무장
            return;
        }
        Perf.save(key, SessionStore.LEN, t0);                                  // (:debug)/(:profile)
    }
    if (_profileDirty) {                                                       // 상한: 합계 setValue 2회
        try { Storage.setValue(K_PROFILE, Profile.buf); _profileDirty = false; }
        catch (e instanceof Lang.StorageFullException) { _onWriteFail(); }
    }
}
```

### 3-3. 더블 버퍼 A/B 평면 저장 포맷 & 복구

- **쓰기**: `gen`을 1 올리고 `gen` 홀짝으로 슬롯을 고른다. 마지막으로 유효했던 세대는 반대 홀짝 슬롯에 있으므로 **항상 직전 정상 슬롯을 덮어쓰지 않는다.** 헤드 포인터 키가 없어 flush당 `setValue`는 1회다.
- **읽기**: 부팅 시에만 두 키를 읽는다.

```mermaid
flowchart TD
    A["부팅: getValue(1), getValue(2)"] --> B{"슬롯 검증<br/>magic · schema · size() · checksum"}
    B -->|"둘 다 유효"| C["gen이 큰 슬롯 채택"]
    B -->|"하나만 유효"| D["유효 슬롯 채택<br/>손상 슬롯은 다음 flush가 덮어씀"]
    B -->|"둘 다 무효 또는 없음"| E["세션 없음 → HOME<br/>오류 로그 기록"]
    C --> F{"schema가 구버전?"}
    D --> F
    F -->|"예"| G["메모리 내 마이그레이션 후 dirty"]
    F -->|"아니오"| H["phase 복원 · 휴식 남은 시간 재계산"]
    G --> H
    H --> I["재개 화면(PREP, RESTING, REST_OVERTIME 또는 +15분 REST_OVERTIME_SLEEP)"]
```

**장애 복구 매트릭스**

| 장애 | 결과 | 복구 / 최대 손실 |
|---|---|---|
| 앱 정상 종료(메뉴 종료, `onStop`) | `dirty`면 즉시 flush | 손실 0 |
| 알림 오버레이 등 `onHide` | `dirty`면 즉시 flush | 손실 0 |
| flush 도중 전원 차단·크래시(찢어진 쓰기) | 쓰던 슬롯 checksum 불일치 | 반대 슬롯(직전 세대) 채택 → 최대 손실 = 직전 flush 이후 입력(≤ 1.5s, 연속 조작 시 ≤ 8s). **손상 0** |
| 일반 크래시(예외) | `CIQ_LOG.YAML` 기록 | 마지막 flush 상태로 재개 |
| `StorageFullException` | `dirty` 유지 | 백오프 재시도 + `persistWarn` 표시, 메모리 상태로 운동 계속 |
| 앱 업데이트로 `schema` 상승 | 구 schema 감지 | 메모리 내 마이그레이터 후 즉시 dirty |
| 카탈로그 갱신(`seedRev` 변경) 후 재개 | 세션은 `exId`로만 참조 | tombstone 종목도 완료 세트는 보존(이름 placeholder) |
| 두 슬롯 모두 손상 | 세션 없음 | 프로필·히스토리는 별도 키라 무사 |
| 종료 커밋 도중 중단 | `phase = FINISHING`, `histMask` 일부 | 재시작 시 남은 Slot만 이어서 커밋(§3-6). **중복 기록 0** |

**중단 후 이어하기 100% 복원**: 세션 스토어가 계획·실제값·수동 입력·순서·Phase·휴식 종료 시각(epoch)·`restTotal5`를 모두 담고 draft는 파생값이므로, 저장된 960B만으로 화면이 비트 단위로 동일하게 재구성된다. 휴식 중 앱이 꺼져 있었다면 `restEndEpoch`와 현재 시각으로 `RESTING`(남은 시간), `REST_OVERTIME`(0~15분 초과), 또는 `REST_OVERTIME_SLEEP`(15분 이상 초과, 0Hz)으로 복원한다. 앱이 꺼져 있던 동안의 0초 진동은 OS 제약상 울릴 수 없다.

### 3-4. `Storage.setValue` 횟수 상한

| 상황 | 1회 flush의 `setValue` |
|---|---|
| 운동 중 일반 flush | **1** (세션) |
| 프로필이 함께 dirty(휴식 고정 등) | **2** (세션 + 프로필) — 상한 |
| 세션 종료 커밋 | 작업 단위마다 1회씩 분할(L2 키 1개 / L1 1개 / 세션 1개). 각 작업은 별도 Scheduler 틱에서 실행 |
| 루틴 업데이트 저장 | 1 (프로필) |

### 3-5. 생명주기 훅

| 훅 | 동작 |
|---|---|
| `onStart` | 아무 I/O도 하지 않음. 부팅 작업(프로필·L1·A/B·카탈로그·루틴)을 TaskQueue에 예약 |
| `getInitialView` | `MainView` + `InputAdapter` 반환 → 첫 프레임은 정적 스켈레톤(I/O 전) |
| `onShow` | `ViewModel.invalidate(ALL)`, 필요 시 `awayStr` 1회 계산, HOLD 가드 해제 |
| `onHide` | HOLD 가드 해제, `dirty`면 `flushNow()` |
| `onStop` | `dirty`면 `flushNow()`, (P2) FIT `stop()` + `save()` 후 참조 `null` |

### 3-6. 세션 종료 → 히스토리 커밋 (멱등)

1. `FINISH_SESSION` → `phase = FINISHING`, 요약 ViewModel 즉시 렌더(메모리 계산만), `dirty`.
2. TaskQueue가 Slot마다 한 틱씩: L2(`100+exId`) 읽기 → `sessionId == startEpoch`인 레코드가 이미 맨 앞에 있으면 **교체**, 없으면 앞에 넣고 4번째를 버림 → 쓰기 → `histMask` 비트 세팅 → `dirty`.
3. 마지막에 L1 1회 쓰기 → `phase = FINISHED` → 세션 슬롯을 `kind = 0`으로 flush.

중간에 꺼져도 재시작 시 `FINISHING` + `histMask`를 보고 남은 Slot만 이어서 처리하며, `sessionId` 비교 덕분에 같은 세션이 두 번 기록되지 않는다. 히스토리에는 **본세트만** 기록한다(웜업·드롭 제외).

### 3-7. 영구 설정 오버레이(Override Storage) — 시드를 덮어쓰지 않는 델타

프로필 키 `3` = ByteArray(최대 ≈ 1.1KB)

| 구간 | 내용 | 크기 |
|---|---|---|
| 헤더 | `magic 'P','2'`, schema, chk, len, **`baseSeedRev`**(마지막 병합 시드 리비전) | 10B |
| 설정 | `bodyKgX10`, 전략 바이트(Anchor 모드 2비트 · 과부하 모드 2비트 · 구성동일성에 휴식 포함 · `OVERTIME_TICK` · `SWAP_L2_REFINE`), 심박 임계치 | 6B |
| **휴식 고정** | `(exId, rest5)` 쌍 × ≤ 64 | ≤ 128B |
| **웜업 고정** | `(exId, kgX10, reps)` × ≤ 16 (`PIN_WARMUP` 영구 저장, 60초 휴식 고정) | ≤ 64B |
| **루틴 오버라이드** | 루틴별 `(routineId, nItems, 항목 × 7B[exId, sets, minReps, maxReps, rest5, startKgX10])` | ≤ 8 × 114B |
| 종목 오버라이드(P2/P3) | `(exId, 필드마스크, stepX10, minKgX10, maxKgX10, tableId)` | 항목당 9B |

**유효값 결정 규칙 (위가 우선)**

| 값 | 우선순위 |
|---|---|
| 종목 휴식 | 휴식 고정(exId) → 루틴 오버라이드 항목 → 시드 루틴 항목 → 카탈로그 `defRest` |
| 웜업 기본값 | 웜업 고정(exId) → 최근 세션 기억 웜업 → `WeightModel.warmupSpec(ex, mainKg)` |
| 루틴 구성 | 루틴 오버라이드(통째 교체) → 시드 루틴 |
| 무게 모델 | 종목 오버라이드 → 카탈로그 레코드 → 기구 프리셋 |
| 체중 | 프로필 → 시드 메타 |

- **`REST_PIN(newSec)`**: 현재 휴식 중이면 `elapsed = (phase == RESTING) ? (oldTotal - rem) : (oldTotal + overtime)`를 계산해 `newSec > elapsed`이면 `restEndEpoch = epoch + (newSec - elapsed)`(`RESTING`), 아니면 `restEndEpoch = epoch - (elapsed - newSec)`(`REST_OVERTIME` 또는 900초 이상 시 `SLEEP`)으로 즉시 차감·반영한다. `H.restTotal5 = newSec / 5`, 해당 종목 Slot `restSec`, 프로필 휴식 고정 쌍을 함께 갱신 → `CM_PERSIST | CM_PROFILE` → 다음 flush에서 `setValue` 2회.
- **`PIN_WARMUP`**: 현재 웜업 세트(`W1`)의 `(exId, kgX10, reps)`를 프로필의 `warmupPins`에 저장 → `CM_PROFILE`. 이후 해당 종목 시작 시 `W1`이 자동 포함된다.
- **`COMMIT_ROUTINE`**(「오늘 구성으로 기본 루틴 업데이트」): 현재 `slotOrder` 순서대로 제거되지 않은 Slot을 항목으로 변환(세트 수 = 본세트 수, 반복 범위·휴식은 Slot 값, `startKg`는 첫 본세트 계획 중량) → 해당 `routineId` 오버라이드를 통째 교체 → `CM_PROFILE`. 루틴 오버라이드를 **필드 단위가 아니라 루틴 단위로 통째 교체**하는 이유는 병합 규칙이 단순하고 크기 상한이 명확하기 때문이다.
- **시드 업그레이드 시 사용자 커스텀 보존**:
  1. `exId`는 영구 불변·재사용 금지(생성기가 잠금 파일로 강제, §6-3). 삭제 종목은 카탈로그에 tombstone으로 남긴다.
  2. Overlay는 시드 업그레이드로 자동 삭제되지 않는다. tombstone 종목을 가리키는 휴식 고정·루틴 항목은 **읽을 때 건너뛰고**, 다음 프로필 쓰기 때 정리한다.
  3. 사용자가 오버라이드한 루틴은 시드 쪽 변경보다 우선한다. 시드 변경을 받으려면 「기본값으로 복원」(오버라이드 삭제, P2 UI)을 사용한다.
  4. 부팅 시 `baseSeedRev < SEED_REV`이면 위 정리를 수행하고 `baseSeedRev`를 갱신한다(프로필 쓰기 1회, Cold).

### 3-8. Storage 키 맵

| 키(Number) | 용도 | 쓰기 시점 |
|---|---|---|
| `1` / `2` | 세션 A / B | 유휴 flush, `onHide`, `onStop` |
| `3` | 프로필 Overlay | 휴식 고정·루틴 커밋·설정 변경 후 flush |
| `4` | L1 인덱스 | 세션 종료 커밋 |
| `100 + exId` | L2 상세 | 세션 종료 커밋(종목별) |
| `9` | (debug) 계측 메타 | 사용 안 함 — 계측은 `System.println` 로그 파일로만 |

---

## 4. Pure O(1) Dual-Anchor 파생 엔진 & 조건부 과부하 정책 모듈

### 4-1. 상태 불변식

| ID | 불변식 |
|---|---|
| **I1** | 완료(`status = 1`) 세트의 `val`은 파생 로직이 절대 바꾸지 않는다. 바꾸는 유일한 경로는 `UNDO_LAST` 후 재완료다. |
| **I2** | 미완료 세트에 표시되는 draft는 `deriveDraft(i)`의 결과이며, `(plan[i], manual 플래그와 val[i], Anchor 세트, 종목 메타, 전략)`만의 순수 함수다. 숨은 상태가 없다. |
| **I3** | `plan[i]`(`planKgX10`, `planReps`)는 Hot 액션에서 바뀌지 않는다. 바뀌는 경로는 세션 시작 계획, 대체·추가·세트 수 변경(Warm), L2 보정(해당 Slot에 완료·수동 입력이 없을 때)뿐이다. |
| **I4** | `seq`는 완료 시 전역 카운터로 부여되며 엄격히 증가한다. `UNDO_LAST`는 최대 `seq` 세트를 되돌린다. |
| **I5** | `slot.lastDone`은 "그 Slot의 완료 **본세트** 중 `seq`가 최대인 세트"다(캐시). 디버그 빌드는 매 액션 후 검사기로 확인한다. |
| **I6** | 웜업·드롭 세트는 Anchor가 되지 않고, 웜업 무게 수정은 본세트에 절대 전파되지 않으며, 히스토리·과부하 판정에 들어가지 않는다. |

### 4-2. `deriveDraft` — 의사코드 (Dual-Anchor + Epley 1RM 순수 정수 환산)

반환값은 할당 없이 **정수 1개로 패킹**한다: `kgX10`(16비트, 0..15) | `reps`(11비트, 16..26) | `hint`(2비트, 27..28) | `isEpley`(1비트, 29).

```monkeyc
// core/DualAnchor.mc — 순수 함수. 입력: 세션 버퍼(읽기 전용), 종목 메타, 전략. 출력: 패킹 정수(할당 0, Float 0).
function epleyReps(ex as Number, refKg as Number, refReps as Number, newKg as Number, bodyX10 as Number) as Number {
    var effRef = WeightModel.effLoad(ex, refKg, bodyX10);
    var effNew = WeightModel.effLoad(ex, newKg, bodyX10);
    if (effRef <= 0 || effNew <= 0 || refReps <= 0) { return 0; }
    // 순수 정수 반올림: round(effRef * (30 + refReps) / effNew) - 30  (32비트 오버플로 없음, 최대 ~90만)
    var e1rm_x300 = effRef * (30 + refReps);
    var raw = ((e1rm_x300 + (effNew / 2)) / effNew) - 30;
    return clamp(raw, 1, 18);                                                   // 07 v2.4 확정 상한 18회 · 하한 1회
}

function deriveDraft(i as Number) as Number {
    var f = Sess.setFlags(i);
    if (status(f) != PENDING) { return pack(Sess.valKg(i), Sess.valReps(i), HINT_NONE, 0); } // 완료·생략은 실제값

    var s = Sess.slotOf(i);
    var ex = Sess.exId(s);
    var planKg = Sess.planKg(i);
    var planReps = Sess.planReps(i);
    var isWarmup = (kind(f) == KIND_WARMUP);
    var p = isWarmup ? NONE : Sess.lastDone(s);                                 // Anchor (O(1) 캐시, 웜업은 완전 격리)

    // ① 중량 — 사용자가 Anchor 세트에서 계획 대비 움직인 "격자 단계 수"를 그대로 전파 (상향·하향 대칭, 웜업 격리)
    var kg;
    if (manualKg(f))      { kg = Sess.valKg(i); }
    else if (p == NONE)   { kg = planKg; }
    else                  { kg = WeightModel.offset(ex, planKg, WeightModel.stepsBetween(ex, Sess.planKg(p), Sess.valKg(p))); }

    // ② 횟수 (Dual-Anchor + 중량 변경 시 Epley 1RM 1~18회 동적 추천)
    var reps = planReps;
    var hint = HINT_NONE;
    var isEpley = 0;
    var mode = Settings.anchorMode();
    if (manualReps(f)) {
        reps = Sess.valReps(i);
    } else if (!isWarmup && !Catalog.isTimed(ex)) {
        var dual = (mode == ANCHOR_DUAL);
        var minR = Sess.minReps(s);
        var maxR = Sess.maxReps(s);
        // 기준 앵커: 오늘 앞 세트에서 크게 미달했으면 오늘 실적, 아니면 직전 세션 기록(prevKg/prevReps)
        var hasPrev = (Sess.prevReps(i) != 0xFF) && (Sess.prevKg(s) > 0);
        var refKg = hasPrev ? Sess.prevKg(s) : planKg;
        var refReps = hasPrev ? Sess.prevReps(i) : planReps;

        if (p != NONE && mode != ANCHOR_OFF) {
            var prevKg = Sess.valKg(p);
            var prevReps = Sess.valReps(p);
            var outlier = prevReps < max(3, minR / 2);                          // 규칙 5: 1~2회 비정상 중단
            var low = (prevReps < 5) || (prevReps <= minR - 2);                 // 규칙 4: 하한 대폭 미달
            if (!outlier && prevReps < Sess.planReps(p)) { refKg = prevKg; refReps = prevReps; } // 오늘 미달 앵커 우선

            if (outlier) {
                reps = planReps;                                                // 계획 유지, 힌트 없음
            } else if (kg != prevKg) {
                var ep = epleyReps(ex, refKg, refReps, kg, Settings.bodyKgX10());
                if (ep > 0) { reps = ep; isEpley = 1; }
                else { reps = planReps; }
            } else if (prevReps < planReps) {
                reps = prevReps;                                                // 규칙 2: min(plan, prevActual)
                if (dual && low) { hint = Catalog.isAssisted(ex) ? HINT_MORE_ASSIST : HINT_LESS_WEIGHT; }
            } else if (dual && prevReps >= Sess.planReps(p) + 2) {
                reps = min(18, min(maxR, max(planReps, prevReps - 1)));         // 규칙 3: 큰 호조 소폭 상향 (≤18)
            }
        } else if (manualKg(f) && kg != planKg) {
            // Set 1 준비 화면(SCR_PREP)에서 중량 변경 시에도 즉시 Epley 환산(1~18회)
            var ep0 = epleyReps(ex, refKg, refReps, kg, Settings.bodyKgX10());
            if (ep0 > 0) { reps = ep0; isEpley = 1; }
        }
    }
    return pack(kg, reps, hint, isEpley);
}
```

**Phase별 대상 세트**: `IN_SET`이면 현재 세트, 휴식 계열이면 다음 미완료 세트다. 다음 미완료 세트를 넘어선 뒤쪽 세트들도 모두 같은 Anchor에서 파생되므로 따로 저장할 값이 없다.

**`COMPLETE_SET`**: 현재 세트의 draft를 `val`에 기록(수동 플래그는 그대로 보존) → `status = 1`, `seq = ++H.seq` → 본세트면 `slot.lastDone = i` → 휴식 시작(`restEndEpoch = now + slot.restSec`, `H.restTotal5 = slot.restSec / 5`; 웜업이면 60초) 또는 `ALL_DONE`(마지막 세트 수동 완료 시 **무진동**) → `EV_SET_DONE` 이벤트 발행.

### 4-3. 결정표 (단위 테스트 벡터 겸용)

공통: `minReps 8`, `maxReps 12`, 바벨 step 2.5kg, 전략 `DUAL`(기본). "prev"는 Anchor 세트의 `계획 → 실제`.

| # | 상황 | plan(다음) | prev(계획 → 실제) | draft | 힌트 | 근거 |
|---|---|---|---|---|---|---|
| 1 | 계획대로 수행 | 70 × 8 | 70×8 → 70×8 | 70 × 8 | – | 기본 |
| 2 | 동일 중량 미달(PRD 예시) | 70 × 8 | 70×8 → 70×6 | 70 × **6** (`6회 추천`) | `직전 6회 · 감량 권장` | 규칙 2, 6 ≤ minReps−2 |
| 3 | 동일 중량 큰 호조 | 70 × 8 | 70×8 → 70×10 | 70 × **9** | – | 규칙 3: min(18, min(12, max(8, 9))) |
| 4 | 동일 중량 +1 호조 | 70 × 8 | 70×8 → 70×9 | 70 × 8 | – | +2 미만 |
| 5 | 앞 세트 **상향** 전파(v0.1 버그 수정) | 70 × 8 | 70×8 → **72.5**×8 | **72.5** × 8 | – | 규칙 1: +1단계 전파 |
| 6 | 앞 세트 **하향** 전파 | 70 × 8 | 70×8 → **67.5**×8 | **67.5** × 8 | – | 규칙 1 |
| 7 | 피라미드 계획 유지(덤벨 랙 표) | 15 × 10 | 13×10 → 13×10 | 15 × 10 | – | 단계 편차 0 |
| 8 | 피라미드 + 상향 | 15 × 10 | 13×10 → 15×10 | **17.5** × 10 | – | 표 인덱스 +1 전파 |
| 9 | 이상치(통증 2회 중단) | 70 × 8 | 70×8 → 70×2 | 70 × 8 | – | 규칙 5: 2 < max(3, 4) |
| 10 | 하한 대폭 미달 | 70 × 8 | 70×8 → 70×4 | 70 × 4 | `직전 4회 · 감량 권장` | 규칙 4: 4 < 5 |
| 11 | #10 이후 사용자가 직접 감량 (Epley 연동) | 70 × 8 | 70×8 → 70×4 | 사용자 65 → **65 × 7** (`7회 추천`) | – | 오늘 미달 앵커(70×4) Epley 환산 |
| 12 | 보조 중량 하한 미달 | 40 × 8 | 40×8 → 40×4 | 40 × 4 | 감량(보조 증가) 권장 | 보조는 방향 반전 |
| 13 | 수동 편집 보호 | 70 × 8 | 70×8 → 70×6 | 사용자 10회 → 70 × **10** | – | `manualReps` |
| 14 | 시간 종목 | 60초 | 60 → 45 | **60초** | – | 시간 종목 예외 |
| 15 | 웜업 세트 무게 변경 격리 | 40 × 11(본), 20 × 12(웜업) | 웜업 20 → 25kg | 본세트 **40kg 유지** | – | I6: 웜업 전파 금지 |
| 16 | 전략 `CONSERVATIVE`, 큰 호조 | 70 × 8 | 70×8 → 70×10 | 70 × 8 | – | 미달 캡핑만 |
| 17 | 전략 `OFF`, 상향 + 미달 | 70 × 8 | 70×8 → 72.5×6 | **72.5** × 8 | – | 중량 전파는 항상 유지(사용자 요구 버그 수정) |
| 18 | 격자 밖 중량에서 +1 | 41.3 → ADJ +1 | – | **42.5** | – | `offset`의 ceil 규칙 |
| 19 | 준비 화면 Epley 증량·극저중량 상한 | 직전 40×10, plan 40×11 | – | 45kg → **6회**, 10kg → **18회**(상한) | – | Epley 정수 연산 + `[1..18]` 클램프 |
| 20 | Set 1 미달 후 감량 Epley | 직전 40×10, plan 40×11 | 40×11 → 40×6 | 사용자 35kg → **35 × 11** (`11회 추천`) | – | 오늘 미달 앵커(40×6) Epley 환산 |

### 4-4. Undo 0바이트 원복 증명

`UNDO_LAST`:
1. `seq`가 최대인 세트 `j`를 찾는다(O(60), Hot 상한 내).
2. `status = PENDING`, `seq = 0`. **`val`과 수동 플래그는 그대로 둔다.**
3. `slot.lastDone`을 그 Slot의 남은 완료 본세트 중 최대 `seq`로 재계산(O(20)).
4. 커서를 `j`로, Phase를 `IN_SET`으로. 휴식 취소. `EV_SET_UNDONE` 발행.

**증명**: 완료 직전 화면의 draft는 `deriveDraft(j)` = f(`plan[j]`, 수동 플래그·`val[j]`, Anchor = 완료 직전 `lastDone`)였다. Undo 후 `lastDone`은 정확히 그 값으로 돌아가고(I4·I5), `plan[j]`는 불변(I3), 수동 플래그·`val[j]`는 보존되었다. 수동 플래그가 없던 필드는 `val`을 읽지 않고 같은 Anchor에서 다시 파생되므로 **완료 직전 draft와 비트 단위로 같다.** 뒤쪽 세트들도 같은 Anchor에서 파생되므로 자동으로 원복된다. 원복을 위해 추가로 저장한 바이트 = 0.

### 4-5. 전략 플래그 (설정 바이트 bit0-1, 실행 중 전환 가능)

| 값 | 이름 | 규칙 |
|---|---|---|
| 0 | `DUAL`(기본) | 규칙 1~5 전부 |
| 1 | `CONSERVATIVE`(안 1) | 중량 전파 + 규칙 2(미달 캡핑) + 규칙 5(이상치)만. 규칙 3 호조 상향·규칙 4 힌트 끔 |
| 2 | `OFF` | 중량 전파만(사용자 요구 버그 수정이므로 유지), 횟수는 항상 plan |

전략은 `deriveDraft` 내부 분기 1개다. 객체 다형성(Strategy 클래스)을 쓰지 않는 이유는 인스턴스·`Method` 할당과 가상 호출 비용을 핫패스에 넣지 않기 위해서다.

### 4-6. 세션 간 점진적 과부하 엔진 (`Planner` P2 구현 = `Progression`)

세션 시작(Cold) 시 Slot마다 한 번 실행되어 세트별 `plan`과 `reason`·배지를 세션 스토어에 기록한다. 입력: L2 레코드 `r[0..n-1]`(최신 우선), 루틴 항목 구성, 종목 메타, 체중, 설정.

```monkeyc
// core/Progression.mc — 순수 함수. 규칙은 docs/03 우선순위 + PRD 4-3
function plan(slot, r, n, cfg, ex, bodyX10, mode) {
    if (n == 0)                         { return fromRoutine(cfg, R_NONE, BADGE_NEW); }            // 기록 없음
    var L = r[0];
    if (completedCount(L) == 0)         { return fromRoutineOrHold(cfg, r, n, R_FALLBACK); }      // 최근 전부 생략: 증량 금지(§4-7 C3)
    if (!sameConfig(L, cfg) || !allPlannedDone(L)) { return holdLast(L, R_CONFIG); }              // 규칙 3 (Reason 5)
    if (isTimed(ex))                    { return holdLast(L, R_TIMED); }                          // Reason 7
    if (mixedWeight(L))                 { return holdLast(L, R_MIXED); }                          // Reason 4
    if (anyBelowMinOrTarget(L))         { return holdLast(L, R_RETRY); }                          // Reason 3 (RIR 조건 삭제)

    if (!topMet(L, cfg, mode))          { return plusOneLowest(L, R_PLUS1); }                     // Reason 1: 최저 반복 세트 1곳 +1 (동률 시 앞 세트)
    // topMet: COND_ONCE·TWO_CONSEC = 전 세트 maxReps 달성 / TOTAL_REPS = 총 반복 ≥ 세트 수 × maxReps

    var kg = L.kg;
    if (kg == 0 && !isAssisted(ex))     { return holdLast(L, R_BODYWEIGHT); }                     // Reason 9
    if (stepMismatch(L, ex))            { return holdLast(L, R_STEP); }                           // Reason 11
    var next = WeightModel.offset(ex, kg, isAssisted(ex) ? -1 : +1);                              // 보조는 역방향, 표 인식
    if (next == kg)                     { return holdLast(L, R_STEP); }                           // 범위 끝
    var jumpPermille = abs(next - kg) * 1000 / max(1, WeightModel.effLoad(ex, kg, bodyX10));      // 보조: bodyKg − assistedKg 기준

    var needTwo = (mode == PROG_TWO_CONSEC) ? true : (jumpPermille > 50);                         // v0.1은 항상, 그 외는 5% 초과만
    if (needTwo && !(n >= 2 && sameConfigAndWeight(r[1], L) && topMet(r[1], cfg, mode))) {
        return holdLast(L, R_CONFIRM);                                                            // Reason 8: 1회차 확인
    }
    if (mode == PROG_TWO_CONSEC && abs(next - kg) * 10 > kg) { return holdLast(L, R_JUMP); }       // Reason 10: v0.1 모드에서만 (§4-7 C1)
    if (next > 15000)                 { return holdLast(L, R_JUMP); }                             // 1500kg 위생 상한
    return uniform(next, cfg.minReps, L.plannedMain, R_INCREASE);                                 // Reason 2: 전 세트 nextKg × minReps
}
```

| 전략(설정 bit2-3) | 증량 조건 |
|---|---|
| `PROG_COND_ONCE`(기본) | 전 세트 `maxReps` 1회 달성 시 즉시 1단계 증량 + `minReps` 리셋. 단 `step / 유효부하 > 5%`면 2회 연속 확인 |
| `PROG_TWO_CONSEC`(v0.1) | 항상 2회 연속 + `> 10%` 급변 가드 |
| `PROG_TOTAL_REPS` | 총 반복 ≥ `세트 수 × maxReps`면 증량(분포 무관), 하한 미달 세트가 있으면 유지. 5% 규칙은 `COND_ONCE`와 동일 |

**과부하 결정표 (테스트 벡터, 범위 8~12, 체중 63kg)**

| # | 직전(·이전) 기록 | 결과 | 이유 |
|---|---|---|---|
| P1 | 기록 없음 | 루틴 기본값 | 신규 |
| P2 | 최근 세션 전부 생략, 그 이전 12·12·12 | 루틴 기본값(미설정이면 최근 완료 중량을 증량 없이 유지, C3) | 최근 생략 보호 |
| P3 | 세트 수 3 → 4로 구성 변경 | 직전 완료값 유지 | Reason 5 |
| P4 | 40kg 10·10·7 | 유지 | Reason 3(하한 미달) |
| P5 | 40kg 10·10·9 | 10·10·10 | Reason 1 |
| P6 | 40kg 12·12·12 (1회차) | 유지(2.5/40 = 6.25% > 5%) | Reason 8 |
| P7 | 40kg 12·12·12 ·· 40kg 12·12·12 | **42.5kg 8·8·8** | Reason 2 |
| P8 | 80kg 12·12·12 (1회차) | **82.5kg 8·8·8**(3.1% ≤ 5%) | Reason 2(즉시) |
| P9 | 보조 40kg 12·12·12 (1회차, 유효부하 23kg) | 유지(10.9%) | Reason 8 |
| P10 | P9 2회 연속 | **보조 37.5kg 8·8·8** | Reason 2(역방향) |
| P11 | 0kg 맨몸 12·12·12 ×2 | 유지 | Reason 9 |
| P12 | 13·15·15kg 혼합 | 세트별 유지 | Reason 4 |
| P13 | 플랭크 60·60초 | 유지 | Reason 7 |
| P14 | 덤벨 랙 표 12kg 12·12·12 ×2 | **13kg** 8·8·8(표 다음 항목) | 표 인식 증량 |
| P15 | `PROG_TWO_CONSEC`, 9kg 12·12·12 ×2, step 1 | 유지(11% > 10%) | Reason 10(v0.1 모드) |

**배지(지난번 대비)**: 계획 1세트와 L2 최신 레코드의 대응 세트를 비교해 kg 변화가 있으면 `kg` 배지, 아니면 총 반복 변화로 `회` 배지, 같으면 `유지`, 기록이 없으면 `신규`. Slot의 `reason`/`badgeDelta`에 저장하므로 운동 중 계산·I/O가 0이다.

### 4-7. 명세 충돌·해석 사항 (PM 확인 요청)

| ID | 충돌 / 모호점 | 제안(기본값으로 구현) |
|---|---|---|
| **C1** | PRD 4-3 "5% 초과는 2회 연속 확인 후 증량"과 `docs/03` Reason 10 "`> 10%` 급변 방지(유지)"를 함께 적용하면 가벼운 종목은 **영원히 증량되지 않는다**(예: 시드의 사이드 레터럴 레이즈 9kg + 1kg = 11%). | 기본 `PROG_COND_ONCE`에서는 10% 가드를 **5% 규칙(2회 연속 확인)으로 대체**하고, 10% 가드는 `PROG_TWO_CONSEC`(v0.1 재현 모드)에서만 적용. 데이터 이상 방지용으로 1500kg 상한만 공통 유지 |
| **C2** | Reason 5 구성 동일성에 `restSeconds`가 포함되는데, PRD는 휴식을 종목별 영구 설정으로 바꿨다 → 휴식 고정 직후 첫 세션은 과부하가 한 번 멈춘다. | 설정 플래그 `IDENTITY_INCLUDES_REST`(기본 **끔**) 제안. PM이 `docs/03` 엄격 계승을 원하면 켬 |
| **C3** | "최근 전부 생략 시 과거 기록 끌어오기 금지"인데 시드 루틴 항목 28개 중 19개의 기본 중량이 `0.0`(미설정)이라 루틴 기본값으로 가면 0kg이 표시된다. | **증량은 금지**하되 시작 중량은 "가장 최근 완료 기록의 중량을 증량 없이 유지"로 폴백(Reason 12). 시드 정제로 `0.0` → `null` 구분(§6-3) |
| **C4** | 규칙 4 힌트(`< 5` 또는 `≤ minReps − 2`)와 규칙 5 이상치(`< max(3, minReps/2)`)가 겹치는 구간의 우선순위가 명시되지 않음. | 이상치가 우선: 이상치면 계획 유지·힌트 없음(통증·장비 문제를 근력 신호로 해석하지 않음). §4-3 #9·#10 |
| **C5** | "사용자 직접 감량 시 `minReps`로 복원"의 적용 범위. | 힌트 조건(`low`)이 성립한 Anchor 이후 사용자가 수동으로 **쉬운 쪽**으로 바꾼 경우에만. 그 외 중량 변경은 `planReps` |

### 4-8. 테스트 전략

- `core/`는 Toybox UI·Storage·Timer에 의존하지 않으므로 `(:test)` 함수로 시뮬레이터에서 직접 검증한다. 시각은 인자로 주입한다.
- **표 기반 테스트**: §4-3(18건), §4-6(15건)을 그대로 테스트 벡터 배열로 옮긴다. 세션 버퍼를 테스트 헬퍼로 구성 → 액션 시퀀스 적용 → 패킹 결과 비교.
- **불변식 검사**: 의사난수 액션 시퀀스(ADJ·COMPLETE·UNDO·SKIP·MOVE_NEXT, 500스텝, 고정 시드)마다 I1~I6을 검사한다. 특히 "COMPLETE 후 즉시 UNDO 시 모든 미완료 세트의 draft가 완료 전과 동일"을 매번 확인한다.
- **코덱 왕복**: 세션 버퍼 → flush 바이트 → 로드 검증 → 동일 버퍼. 손상 주입(임의 바이트 뒤집기) 시 반대 슬롯 채택.
- SDK 9.3.0 `MonkeyDoDeux` exit code 버그 대응 러너는 §6-4.

---

## 5. 렌더링 · 타이머 · 하드웨어 버튼 · `.FIT` · 실기기 계측

### 5-1. 렌더링 프레임 계약

```monkeyc
// ui/MainView.mc
function onUpdate(dc as Dc) as Void {
    ViewModel.refresh();                              // 누적 dirty 필드만 재계산 (변경된 값의 toString만 할당)
    dc.setColor(Pal.FG, Pal.BG);
    dc.clear();                                       // 프레임당 정확히 1회 — 앱 전체에서 유일한 호출 지점
    Screens.draw(dc, UiState.screen());               // switch 분기 → 각 Renderer는 ViewModel 필드만 읽고 그린다
    Perf.frameEnd();                                  // (:debug) input_to_draw 계측
}
```

- **그리기 단계 할당 0**: Renderer는 문자열 연결·`Lang.format`·`toString`·배열 리터럴·Dictionary를 쓰지 않는다. 문자열은 ViewModel이 값이 바뀔 때만 만든다. 1Hz 휴식 카운트다운도 초가 바뀔 때 `m:ss` 문자열 1개만 새로 만든다.
- 다각형(예: ▼ 아이콘을 프리미티브로 그릴 때)용 좌표 배열은 부팅 시 미리 만들어 둔다.
- `View.onUpdate(dc)`(레이아웃 그리기 + 중복 clear)를 호출하지 않는다. XML Layout·Drawable을 쓰지 않는다.
- 208×208 4bpp 화면 전체를 담는 `BufferedBitmap`은 약 21KB라 사용하지 않는다.
- 시스템 폰트만 사용한다(`apac_kor` 펌웨어에서 `FONT_XTINY~LARGE` = 나눔고딕 볼드, 숫자는 `FONT_NUMBER_*` Roboto). 커스텀 한글 폰트 리소스는 로드 시 수 KB~수십 KB를 차지하므로 금지한다. `↑ ▼ ▲` 기호의 시스템 폰트 글리프 존재 여부는 `M0` `TextProbe`에서 확인하고, 없으면 프리미티브로 그린다.

### 5-2. Multi-Slot Pre-Truncated Render Cache (`TextCache`)

| 항목 | 설계 |
|---|---|
| 구조 | 평행 배열 24칸: `keys[24]`(Number), `vals[24]`(String), `stamp[24]`(LRU). 객체 없음 |
| 키 | `textId(12bit) \| fontIdx(3bit) << 12 \| boxW/4(6bit) << 15 \| lines(2bit) << 21` (정수 1개) |
| 계산 | 미스 시 `Graphics.fitTextToArea(raw, font, w, h, true)` 1회(네이티브, API 3.1). 가운데 정렬은 `TEXT_JUSTIFY_CENTER`로 처리하므로 **폭 측정 자체가 불필요** |
| 계산 시점 | (Cold) 세션 시작 시 모든 Slot 이름 × 화면 박스 / (Warm) 휴식 진입 시 현재 종목의 대체 후보 이름 프리페치 / (Warm) 메뉴 열 때 그룹 이름 |
| 렌더 시 | ViewModel이 잘린 문자열 **참조**를 보관 → `onUpdate`에서 조회 0회 |
| 미스 처리 | 원문이 메모리에 있으면 Warm 액션 안에서 즉시 맞춤. 원문이 없으면(리소스 미로드) placeholder `…`로 그리고 TaskQueue가 로드·맞춤 후 다시 `requestUpdate` |

v0.1의 1칸 캐시(매 줄 100% 미스) + `toCharArray()` 글자 루프를, 다중 슬롯 + 네이티브 맞춤 + 사전 계산으로 완전히 대체한다.

### 5-3. Smart Timer — 단일 Timer deadline 멀티플렉싱 `Scheduler`

| 슬롯 | 용도 | 활성 조건 |
|---|---|---|
| `SL_TICK` | 1Hz 카운트다운(휴식, 시간 세트, 유산소) | 카운트다운이 흐를 때만 |
| `SL_FLUSH` | 디바운스 flush | `dirty`일 때 |
| `SL_HOLD` | HOLD START/BACK 원샷 판정(500ms) | 키가 눌려 있고 해당 화면에 HOLD 바인딩이 있을 때 |
| `SL_VIBE` | 진동 펄스 간격 | 5회 펄스 진행 중 |
| `SL_TASK` | 프레임 후 작업(EventBus 소비, TaskQueue) | 대기 작업이 있을 때 |
| `SL_FIT` | FIT 쓰기 간격 보장(P2) | 대기 FIT 이벤트가 있을 때 |

```monkeyc
// app/Scheduler.mc — 앱 전체 유일한 Timer
module Scheduler {
    var _timer;                       // new Timer.Timer() 1회
    var _cb;                          // new Lang.Method(Scheduler, :onFire) 1회 (핫패스 할당 0)
    var _due = new [SL_COUNT];
    var _active = 0;                  // 활성 슬롯 비트마스크
    var _armed = false;
    var _armedAt = 0;

    function set(slot as Number, at as Number) as Void {
        _due[slot] = at;
        _active |= (1 << slot);
        if (!_armed || (at - _armedAt) < 0) { _arm(at); }       // 더 이른 deadline일 때만 재무장
    }
    function clear(slot as Number) as Void { _active &= ~(1 << slot); }  // 지연 해제: 빈 발화는 onFire가 흡수

    function _arm(at as Number) as Void {
        var now = System.getTimer();
        var d = at - now;
        if (d < 50) { d = 50; }                                  // 플랫폼 최소 주기
        _timer.stop();
        _timer.start(_cb, d, false);                             // 항상 one-shot (repeat=false)
        _armed = true;
        _armedAt = now + d;
    }

    function onFire() as Void {
        _armed = false;
        var now = System.getTimer();
        for (var s = 0; s < SL_COUNT; s++) {
            if ((_active & (1 << s)) != 0 && (_due[s] - now) <= 0) { _active &= ~(1 << s); _run(s, now); }
        }
        var has = false;
        var next = 0;
        for (var t = 0; t < SL_COUNT; t++) {
            if ((_active & (1 << t)) != 0 && (!has || (_due[t] - next) < 0)) { next = _due[t]; has = true; }
        }
        if (has) { _arm(next); }                                  // 없으면 정지 = 0Hz
        Perf.wake(now);                                           // (:debug) wakeups/min
    }
}
```

**깨어남 예산**: 정적 화면(홈, `PREP`, 운동 기록 `IN_SET`, `REST_OVERTIME_SLEEP`, 메뉴) = **0회/분**(flush 1회 제외). 휴식 카운트다운(`RESTING`) 및 초과 카운트업(`REST_OVERTIME`, 최대 15분) = 60회/분(1Hz), 매 틱 작업 = 남은/초과 초 계산 O(1) + 초가 바뀔 때 `requestUpdate` 1회.

### 5-4. 1Hz 카운트다운 · 초과 카운트업 드리프트 보정

- 휴식 시작 시 `restEndMs = getTimer() + rest × 1000`, 저장용 `restEndEpoch = epoch + rest`, `H.restTotal5 = rest / 5`.
- 카운트다운(`RESTING`): 남은 초 `rem = ceil((restEndMs − now) / 1000)`. 다음 틱은 **초 경계**에 맞춘다: `nextTick = restEndMs − (rem − 1) × 1000`. `rem ≤ 0`이면 `SYS_REST_DUE`를 dispatch한다.
- 초과 카운트업(`REST_OVERTIME`): 초과 초 `over = floor((now − restEndMs) / 1000)`. 다음 틱은 `restEndMs + (over + 1) × 1000`. **`over ≥ 900`(15분)** 도달 시 `SYS_REST_SLEEP`을 dispatch해 `SL_TICK`을 정지(0Hz, `+15:00+`)한다.
- 표시 문자열은 `rem`/`over`가 바뀔 때만 만든다. 재개 시 `restEndMs = getTimer() + (restEndEpoch − epoch) × 1000`으로 복원한다.

### 5-5. 여유 진동 5회 & 0초 초과 시간 상태 전이 (`+15초` 연장 폐기)

SDK 문서에 따르면 **Forerunner는 진동 패턴(duty cycle)을 지원하지 않는다.** 그래서 `VibeProfile(0, 간격)`으로 "쉬는 구간"을 만든 한 번의 `vibrate()` 호출은 FR55에서 **끊기지 않는 긴 진동 한 번**이 될 위험이 있다. 그래서 다음처럼 설계한다.

- `Feedback`은 부팅 시 `Attention has :vibrate` 검사를 1회만 수행해 캐시하고, 호출 시 단일 `VibeProfile(100, onMs)`을 `SL_VIBE` 슬롯으로 펄스마다 개별 실행한다(8-프로필 한도 무관).
- `EV_REST_DUE` (`VIBE_REST_DONE_CALM_5X`) → 펄스 0 즉시 `vibrate` → `SL_VIBE`에 `+PERIOD_MS` 등록 → 5회 반복. **v2.4 확정값(07 §5-3)**: **`PULSE_MS = 600`, `PERIOD_MS = 1100`** (600ms 켬 / 500ms 쉼 × 5, 여유 타이머 리듬). `M0` `VibeProbe`에서 실기기 체감을 최종 확인한다. 다른 패턴도 **(횟수, 켬 ms, 주기 ms)** 3개 숫자로만 표현한다(§7-4).
- **마지막 세트 수동 완료(`ALL_DONE`) = 무진동(0회)**. 펄스 도중 사용자가 아무 키나 누르면 남은 펄스를 취소한다(`SL_VIBE` clear).

휴식 0초 이후 전이:

| 현재 | 이벤트 | 다음 | 부수효과 |
|---|---|---|---|
| `RESTING` | 남은 초 0 | `REST_OVERTIME` | 여유 진동 5회(`600/1100`), 상단 `+00:01`… 1Hz 카운트업 |
| `REST_OVERTIME` | `+15분(900초)` 경과 | `REST_OVERTIME_SLEEP` | 상단 `+15:00+` 고정, **틱 정지(0Hz 절전)** |
| `RESTING` / `REST_OVERTIME` / `SLEEP` | `REST_PIN(newSec)` | `RESTING` 또는 `REST_OVERTIME` | 경과 시간 `elapsed` 기준 즉시 차감/초과 재계산 + 영구 고정 |
| `RESTING` / `REST_OVERTIME` / `SLEEP` | `ENTER_SET` | `IN_SET` | 틱 정지(0Hz), 진동 취소 |

### 5-6. 하드웨어 버튼 입력 전략

**기본(Phase 1 출시 경로) — Behavior 모드**: OS가 이미 짧게/길게를 구분해 주는 콜백을 사용한다. `onSelect` = START, `onBack` = BACK, `onPreviousPage` = UP, `onNextPage` = DOWN, `onMenu` = HOLD UP. v0.1에서 `onMenu`(HOLD UP)가 실기기에서 정상 동작한 것이 확인되어 있다. `LIGHT`와 `HOLD DOWN`은 바인딩 자체가 없다(Keymap 검증 테스트로 강제).

**선택(실기기 검증 통과 시) — Raw 모드(HOLD START / HOLD BACK 보너스)**: Keymap이 현재 화면에서 해당 키에 HOLD 바인딩을 가진 경우에만 `onKeyPressed`/`onKeyReleased`로 직접 판정한다.

```mermaid
stateDiagram-v2
    [*] --> RELEASED
    RELEASED --> PENDING : onKeyPressed (HOLD 바인딩 있는 START 또는 BACK)
    PENDING --> RELEASED : onKeyReleased (500ms 이전) → 짧게 액션 1회
    PENDING --> FIRED : SL_HOLD deadline (500ms) → 길게 액션 1회
    FIRED --> RELEASED : onKeyReleased (무시)
    PENDING --> RELEASED : 가드 발동 (onHide · 다른 키 · 3초 고착) → 액션 없음
    FIRED --> RELEASED : 가드 발동 (onHide · 다른 키 · 3초 고착)
```

- **50ms 폴링 없음**: 눌림 순간에 `SL_HOLD` 원샷 deadline 1개만 등록한다.
- **`onKeyReleased` 유실 가드**: (1) `onHide`·`onShow`, (2) 다른 키의 `onKeyPressed`, (3) 눌림 후 3초 경과 — 이 중 하나라도 발생하면 PENDING/FIRED 상태를 버리고 아무 액션도 하지 않는다. 키가 "눌린 채 고착"되어 flush가 계속 미뤄지는 일도 막는다(`isKeyDown()`이 false로 복귀).
- **중복 실행 가드**: Raw 경로에서 START/BACK을 소비(`return true`)했는데도 OS가 `onSelect`/`onBack`을 추가로 보내는 경우에 대비해, Raw 경로가 처리한 키의 Behavior 콜백은 같은 눌림 동안 무시한다(타임스탬프 비교).
- **무중단 폴백**: 실기기 검증에 실패하거나 Raw 모드를 끄면, Keymap의 HOLD 바인딩은 무시되고 같은 기능은 UX가 정의한 **비-HOLD 경로**(예: 메뉴)로만 접근된다. 따라서 UX는 모든 HOLD 보너스에 대해 비-HOLD 대체 경로를 반드시 정의해야 한다(§7).
- **짧게 누름 지연 주의**: HOLD 바인딩이 있는 키의 짧게 누름은 **떼는 순간** 실행되므로 손가락이 눌러 있는 시간(약 80~150ms)만큼 늦게 반응한다. 그래서 핫패스 키(횟수·중량 조절)에는 HOLD 보너스를 걸지 않는 것을 권장한다.

**실기기 검증 하네스 (`FITPROBE` KeyProbe 화면, `M0`)**

| 시험 | 방법 | 통과 기준(HOLD 보너스 승격) |
|---|---|---|
| 이벤트 순서 기록 | 모든 콜백(`onKeyPressed`/`onKeyReleased`/`onKey`/`onSelect`/`onBack`/`onMenu`/`onNextPage`/`onPreviousPage`)의 `(키, ms)`를 화면과 로그에 기록 | — |
| START·BACK 짧게 ×20 | | Pressed/Released 쌍 100% 전달 |
| START·BACK 길게 0.6s / 1.2s / 3s × 각 10 | | OS 기능(시스템 메뉴·랩·종료 등) 미발동, 유실 0 |
| 길게 누르는 도중 알림 수신·진동 동시 발생 | 수동 | 가드 경로로 안전하게 해제, 오동작 0 |
| `return true` 소비 시 `onSelect`/`onBack` 억제 여부 | | 억제되거나 중복 가드로 단일 실행 |
| UP 짧게 vs 길게(`onMenu`) 순서 | | UP 짧게 콜백이 HOLD UP 동안 발화하지 않음을 확인 (발화한다면 UP 짧게를 Release 시점 실행으로 변경) |
| 빠른 연타 10회/2초 | 각 키 | 이벤트 누락 0, 각 입력의 콜백 지연 기록 |

### 5-7. 심박 — 단일 소스, 기존 틱에서 폴링 (Phase 2)

- 근력 모드: `Sensor.setEnabledSensors([SENSOR_HEARTRATE])`만 켜고 **`enableSensorEvents` 콜백은 등록하지 않는다.** `HrSource.sample()`은 이미 존재하는 깨어남(1Hz 휴식 틱, 입력 직후)에서 `Sensor.getInfo().heartRate`를 읽는다. 초당 VM 웨이크업과 중복 `requestUpdate`가 사라진다(v0.1 원인 ③).
- FIT 기록 중에는 OS가 심박을 RECORD 메시지로 이미 기록하므로 앱 쪽 추가 기록은 필요 없다.
- 배지 상태 머신: `≥ 165bpm` → 켬, `≤ 160bpm` → 끔(히스테리시스). **상태가 바뀔 때만** `CM_HR`로 렌더한다.
- 정적 운동 기록 화면(0Hz)에서는 배지가 입력 시점에만 갱신된다. 이는 의도된 절충이며, 세트 중 실시간 경고가 꼭 필요하면 UX가 `IN_SET` 동안 1Hz 틱을 요청해야 한다(비용 명시, §7).
- 유산소 인클라인 워킹: 경과 시간 1Hz 틱과 심박 표시를 **같은 틱에서 한 번의 `requestUpdate`**로 처리한다.

### 5-8. 유산소 2종 (Phase 2)

`CardioEngine`은 같은 Scheduler·Feedback·Renderer·Persistence를 재사용한다. 세션 스토어 `kind = 2` 페이로드: 프리셋 ID, 세그먼트 배열(≤ 32 × 3B: 종류, 초), 현재 세그먼트, 세그먼트 종료 epoch, 일시정지 누적. 인터벌 프리셋 3종 + 커스텀(시간·라운드)은 리소스 상수다. 구간 전환은 `SYS_TICK`에서 감지해 `EV_SEGMENT`를 발행하고 Feedback이 강진동을 낸다. FIT 기록은 선택(PRD Out of Scope: 강제 기록 아님)이며, 켜면 `SPORT_RUNNING/SUB_SPORT_TREADMILL` 또는 `SPORT_WALKING/SUB_SPORT_INDOOR_WALKING`으로 `FitSink`를 재사용한다.

### 5-9. Phase 2 `.FIT` 6B LAP 모듈 격리 설계

**필드 정의**

| 필드 ID | 이름 | 타입 | 메시지 | 바이트 | 의미 |
|---|---|---|---|---|---|
| 0 | `ex_id` | `DATA_TYPE_UINT16` | `MESG_TYPE_LAP` | 2 | 카탈로그 `exId` |
| 1 | `set_num` | `DATA_TYPE_UINT8` | LAP | 1 | bit0-5 종목 내 세트 번호(1~63), bit6-7 종류(0 본, 1 웜업, 2 드롭) |
| 2 | `weight_x10` | `DATA_TYPE_UINT16` | LAP | 2 | kg × 10 |
| 3 | `reps` | `DATA_TYPE_UINT8` | LAP | 1 | 횟수 또는 초(최대 254로 클램프), **255 = 취소 표식(tombstone)** |
| | | | | **= 6B** | PRD 계약 그대로 |
| 4 | `sess_id` | `DATA_TYPE_UINT32` | `MESG_TYPE_SESSION` | 4 | 세션 `startEpoch` — **제안 추가**: 강제 종료로 FIT가 여러 파일로 나뉠 때 PC 파서가 이어 붙이는 키 |

**리소스 (`resources/fit/fitcontributions.xml`)** — SDK 문서상 블록 이름은 `<fitContributions>`이다.

```xml
<resources>
    <strings>
        <string id="fit_ex_label">Exercise</string>
        <string id="fit_ex_unit">id</string>
        <string id="fit_set_label">Set</string>
        <string id="fit_set_unit">set</string>
        <string id="fit_kg_label">Weight x10</string>
        <string id="fit_kg_unit">kg10</string>
        <string id="fit_reps_label">Reps</string>
        <string id="fit_reps_unit">rep</string>
    </strings>
    <fitContributions>
        <fitField id="0" displayInChart="false" displayInActivityLaps="true" sortOrder="0" precision="0" dataLabel="@Strings.fit_ex_label" unitLabel="@Strings.fit_ex_unit"/>
        <fitField id="1" displayInChart="false" displayInActivityLaps="true" sortOrder="1" precision="0" dataLabel="@Strings.fit_set_label" unitLabel="@Strings.fit_set_unit"/>
        <fitField id="2" displayInChart="false" displayInActivityLaps="true" sortOrder="2" precision="0" dataLabel="@Strings.fit_kg_label" unitLabel="@Strings.fit_kg_unit"/>
        <fitField id="3" displayInChart="false" displayInActivityLaps="true" sortOrder="3" precision="0" dataLabel="@Strings.fit_reps_label" unitLabel="@Strings.fit_reps_unit"/>
    </fitContributions>
</resources>
```

**인터페이스와 격리**

```monkeyc
// plugins/FitSink.mc — EventBus 소비자. SessionCore는 이 모듈을 모른다.
module FitSink {
    var _s = null;
    var _fEx;
    var _fSet;
    var _fKg;
    var _fReps;
    var _fSess;
    var _lastLapMs = 0;

    function begin(sessId as Number) as Void {                         // Cold: 세션 첫 화면이 그려진 뒤 TaskQueue에서
        _s = ActivityRecording.createSession({ :sport => Activity.SPORT_TRAINING,
                 :subSport => Activity.SUB_SPORT_STRENGTH_TRAINING, :name => "FITLOG" });  // Cold 경로라 Dictionary 허용
        _fEx   = _s.createField("ex_id", 0, FitContributor.DATA_TYPE_UINT16, { :mesgType => FitContributor.MESG_TYPE_LAP });
        _fSet  = _s.createField("set_num", 1, FitContributor.DATA_TYPE_UINT8, { :mesgType => FitContributor.MESG_TYPE_LAP });
        _fKg   = _s.createField("weight_x10", 2, FitContributor.DATA_TYPE_UINT16, { :mesgType => FitContributor.MESG_TYPE_LAP });
        _fReps = _s.createField("reps", 3, FitContributor.DATA_TYPE_UINT8, { :mesgType => FitContributor.MESG_TYPE_LAP });
        _fSess = _s.createField("sess_id", 4, FitContributor.DATA_TYPE_UINT32, { :mesgType => FitContributor.MESG_TYPE_SESSION });
        _fSess.setData(sessId);
        _s.start();
    }
    function onSetDone(ex, setNum, kgX10, reps, now) as Void {         // 프레임 뒤 SL_TASK/SL_FIT에서 실행 (입력 콜백 밖)
        _fEx.setData(ex);  _fSet.setData(setNum);  _fKg.setData(kgX10);  _fReps.setData(min(reps, 254));
        _s.addLap();                                                   // setData 4개가 반드시 addLap 이전
        _lastLapMs = now;
    }
    function onSetUndone(ex, setNum, now) as Boolean {                 // false = 아직 이르니 재시도
        if ((now - _lastLapMs) < FIT_MIN_GAP_MS) { return false; }     // 직전 랩이 기록되기 전에 값을 덮어쓰지 않음
        _fEx.setData(ex);  _fSet.setData(setNum);  _fKg.setData(0);  _fReps.setData(255);
        _s.addLap();
        _lastLapMs = now;
        return true;
    }
    function end(save as Boolean) as Void {                            // FINISH(Cold) 또는 onStop
        _s.stop();
        if (save) { _s.save(); } else { _s.discard(); }
        _s = null; _fEx = null; _fSet = null; _fKg = null; _fReps = null; _fSess = null;   // 참조 끊기
    }
}
```

**함정 회피 설계**

| 함정 | 대응 |
|---|---|
| `onTimerLap()` 시점 지연(off-by-one): `onTimerLap`은 DataField 콜백이며 랩 메시지가 기록된 **뒤**에 불리므로, 거기서 넣은 값은 다음 랩에 들어감 | **`onTimerLap`을 쓰지 않는다.** 워치 앱이 직접 `setData()` 4개 → `addLap()` 순서를 보장한다 |
| `setData`는 "다음 기록 시점에" 쓰이며 그 전에 다시 `setData`하면 이전 값이 사라진다(SDK `Field` 문서) | 랩 사이 최소 간격 `FIT_MIN_GAP_MS = 1500`. 세트 완료 직후 1.5초 안의 Undo tombstone은 `SL_FIT`로 미룬다 |
| FIT 네이티브 호출(파일 쓰기 가능성)이 입력 지연을 만듦 | 입력 핸들러는 `EV_SET_DONE`만 발행 → 프레임 후 50ms에 FitSink 실행 |
| 앱 강제 종료 시 FIT 유실 | `onStop`에서 `stop()` + `save()` → **파트 1** FIT 저장. 재개 시 같은 `sess_id`로 새 세션 시작 → **파트 2**. PC 파서가 `sess_id`로 병합 |
| 세트 완료 직후 오클릭 Undo가 유령 랩을 남김(07 §5-5 #1) | **유예 커밋**: `EV_SET_DONE`은 바로 `addLap()`하지 않고 대기 1건으로 둔다. `ENTER_SET`·다음 `COMPLETE_SET`·`FINISH_SESSION`·완료 후 `FIT_COMMIT_DELAY_MS = 10000` 중 가장 이른 시점에 커밋한다. 그 전에 Undo되면 대기 건만 버린다(FIT 쓰기 0회). 대가: 랩 경계가 최대 10초 늦게 찍힐 수 있다(맞춤 필드 값에는 영향 없음) |
| Undo는 이미 기록된 랩을 지울 수 없음 | **추가 전용 이벤트 로그 계약**(유예 이후의 늦은 Undo에만 해당): `reps = 255` 랩은 `(ex_id, set_num)` 취소 표식. PC 파서는 같은 키의 **마지막 기록이 이긴다**(취소 후 재완료하면 재완료 값) |
| 대용량 세션 객체 | `end()`에서 모든 참조 `null`. 생성은 세션 첫 화면 후(Cold) — 세션 시작 L2 일시 피크와 겹치지 않음(§2-7) |

**PC 파서 계약(Phase 3)**: 같은 `sess_id`의 FIT 파일들을 시간순 병합 → LAP 메시지 중 `ex_id` 유효 레코드만 → `(ex_id, set_num)` 키로 마지막 값 채택 → `reps == 255`면 삭제. 랩 경과 시간 = 직전 랩 이후 시간(휴식 + 세트)이다.

**Phase 2 게이트**: 시뮬레이터 FIT 시뮬레이션과 실기기 각각에서 만든 FIT를 FIT SDK 디코더로 해체해 **세션의 전 세트 종목·중량·횟수가 세션 스토어와 100% 일치**(Undo·강제 종료·재개 시나리오 포함).

### 5-10. 실기기 계측 프레임워크 (`APPS/LOGS/FITSOLO2.TXT`)

| 빌드 | 어노테이션 | 포함 |
|---|---|---|
| `debug` | `(:release)` 제외 | 전체 계측 + 불변식 검사기 |
| `profile` | 릴리즈(`-r`, `(:debug)` 제외) + `(:profile)` 포함 | 메모리 체크포인트 + 저장 시간만(게이트 판정용) |
| `release` | `(:debug)`, `(:profile)` 제외 | 계측 0 (`Perf`는 빈 함수 스텁) |

**지표**

| 지표 | 측정 지점 |
|---|---|
| `input_to_draw_ms` | `Dispatcher` 진입 `t0` → `MainView.onUpdate` 끝. 액션 코드로 Hot/Warm 분류 |
| `save_ms` | `Storage.setValue` 전후(체크섬 계산 포함·불포함 분리) |
| `load_ms` | 부팅·세션 시작의 각 `getValue`/`loadResource` |
| `usedMemory` | 체크포인트: `onStart` 직후(코드+기본), 부팅 완료, 세션 시작 L2 로드 직후(피크 후보), 운동 중 매 10프레임, flush 직전, 종료 커밋 중 |
| `peakMemory` | **API에 없음** → 위 체크포인트의 최대값을 `Perf.peak`로 유지. 시뮬레이터 메모리 뷰어의 피크와 교차 확인 |
| `wakeups/min` | `Scheduler.onFire` 횟수 |
| `ioInInput` | 입력 콜백 안에서 발생한 Storage 접근 횟수(반드시 0) |

**기록 방식**: `System.println()`은 실기기에서 로그 파일에 **플래시 쓰기**를 하므로, 측정값을 RAM 링 버퍼(64건 × 12B ByteArray)에 쌓고 **유휴 구간(flush 다음 TaskQueue)과 `onStop`에서만** 몰아서 출력한다. `println` 1회 비용은 `M0` `LogProbe`로 따로 측정한다.

**로그 포맷(CSV, 한 줄 1이벤트)**

```
B,<epoch>,<appVer>,<seedRev>,<totalMem>          # 부팅
I,<ms>,<act>,<i2d_ms>,<usedMem>                  # 입력→그리기
S,<ms>,<key>,<bytes>,<save_ms>,<chk_ms>          # 저장
L,<ms>,<what>,<load_ms>,<bytes>                  # 로드
M,<ms>,<tag>,<usedMem>,<peakSoFar>               # 메모리 체크포인트
W,<ms>,<wakeups_last_60s>,<screen>               # 깨어남
E,<ms>,<code>,<detail>                           # 오류
```

`tools/perflog.py`가 USB로 가져온 로그를 파싱해 등급별 p50/p95/max, 저장 횟수·시간, 메모리 피크, 화면별 wakeups/min 리포트를 만든다.

---

## 6. 빌드 · 시드 파이프라인 · 단위 테스트 · Phase 1 실행 청사진

### 6-1. 소스 디렉터리 트리 (Phase 1 대상 굵게)

```
fitlog-solo/
├─ manifest.xml                      # 새 UUID, FITLOG v2
├─ monkey.jungle                     # 기본(디버그/릴리즈 공통)
├─ profile.jungle                    # 오버레이: (:profile) 포함
├─ test.jungle                       # 오버레이: sourcePath에 test/ 추가
├─ canary.jungle                     # 오버레이: 일부러 실패하는 (:canary) 테스트 포함(러너 자가 점검)
├─ source/
│  ├─ App.mc                         # AppBase: 생명주기 훅, 부팅 작업 예약
│  ├─ core/                          # 순수 · 단위 테스트 대상
│  │  ├─ Ids.mc                      # 액션 코드, Phase, ChangeMask, 오프셋 const
│  │  ├─ Bytes.mc                    # u8/u16/u32, fletcher16
│  │  ├─ Catalog.mc                  # 카탈로그·무게표 접근자, 기구 프리셋
│  │  ├─ WeightModel.mc              # idx/offset/easier/effLoad
│  │  ├─ SessionStore.mc             # 960B 레이아웃, 질의 API, 구조 연산(삽입/이동)
│  │  ├─ SessionCore.mc              # Hot reducer
│  │  ├─ DualAnchor.mc               # deriveDraft
│  │  ├─ Planner.mc                  # P1: 직전값/루틴 기본값 스텁
│  │  ├─ HistoryCodec.mc             # L1/L2 인코딩
│  │  └─ Progression.mc              # (P2)
│  ├─ app/
│  │  ├─ Dispatcher.mc
│  │  ├─ Scheduler.mc                # 유일한 Timer
│  │  ├─ TaskQueue.mc
│  │  ├─ Persistence.mc              # 유일한 Storage 사용처(쓰기)
│  │  ├─ Preloader.mc                # 유일한 loadResource/getValue 사용처(읽기)
│  │  ├─ Lifecycle.mc                # START/RESUME/FINISH/COMMIT (Cold)
│  │  ├─ Clocks.mc                   # 1Hz on/off, epoch 래퍼
│  │  ├─ Feedback.mc                 # 진동 펄스
│  │  └─ EventBus.mc
│  ├─ ui/
│  │  ├─ MainView.mc                 # 유일한 View, 유일한 dc.clear
│  │  ├─ InputAdapter.mc             # Behavior/Raw 모드, HOLD 가드
│  │  ├─ Keymap.mc                   # (UX 계약) 화면×키 → 액션 표
│  │  ├─ UiState.mc                  # (UX 계약) 화면·오버레이·포커스·커서
│  │  ├─ ViewModel.mc
│  │  ├─ TextCache.mc
│  │  ├─ Pal.mc                      # 8색 팔레트 역할 상수
│  │  └─ screens/                    # Home, Prep/Rest, Work, Timed, List(메뉴), Summary 와이어프레임
│  ├─ plugins/                       # (P2) SessionEdit, FitSink, HrSource, cardio/
│  ├─ seed/SeedMeta.mc               # [생성물, 커밋] SEED_REV, 개수 상수
│  └─ debug/Perf.mc                  # (:debug)/(:profile) 구현 + (:release) 빈 스텁
├─ resources/
│  ├─ strings/strings.xml            # AppName="FITLOG v2", UI 고정 문구
│  ├─ drawables/                     # 런처 아이콘(reference/launcher-icon.svg 기반)
│  ├─ seed/seed.xml                  # [생성물, 커밋] jsonData: catBin, wtBin, rtBin, rtNames, names0~5, histSeed
│  └─ fit/fitcontributions.xml       # (P2)
├─ test/                             # (:test) 스위트
├─ harness/probe/                    # FITPROBE 프로브 앱(별도 manifest·UUID)
└─ tools/
   ├─ seedgen.py                     # 시드 검증·생성 (+ migrate-v1, --check)
   ├─ build.sh                       # 원클릭: seedgen --check → lint → 컴파일
   ├─ lint.py                        # Zero-Lag 정적 가드(§6-6)
   ├─ run_tests.py                   # MonkeyDoDeux exit code 버그 대응 + hang 복구
   ├─ install_device.py              # FITSOLO2.PRG 안전 설치
   └─ perflog.py                     # 실기기 로그 리포트
```

> **주의**: 현재 `.gitignore`에 `gen/` 패턴이 있어 어느 경로든 `gen/`이라는 디렉터리는 무시된다. 생성물은 `source/seed/`, `resources/seed/`에 두고 **커밋한다**(결정적 출력, diff 리뷰 가능, Python 없이도 빌드 가능). `build.sh`가 `seedgen --check`로 생성물이 최신인지 검증한다.

### 6-2. `manifest.xml` · jungle

```xml
<iq:manifest version="3" xmlns:iq="http://www.garmin.com/xml/connectiq">
    <!-- id: M0에서 uuidgen으로 새로 생성한 32자리 hex (v0.1 b1e9d978…6222와 달라야 함 → 저장소 완전 분리) -->
    <iq:application id="________________________________" type="watch-app" name="@Strings.AppName"
                    entry="FitApp" launcherIcon="@Drawables.LauncherIcon" minApiLevel="3.1.0">
        <iq:products>
            <iq:product id="fr55"/>
        </iq:products>
        <iq:permissions>
            <!-- Phase 1: 없음. Phase 2: <iq:uses-permission id="Fit"/> <iq:uses-permission id="Sensor"/> -->
        </iq:permissions>
        <iq:languages>
            <iq:language>kor</iq:language>
            <iq:language>eng</iq:language>
        </iq:languages>
        <iq:barrels/>
    </iq:application>
</iq:manifest>
```

- `minApiLevel 3.1.0`: `fitTextToArea`(3.1.0)·`convertEncodedString`(3.0.0)·`Storage`(2.4.0)를 쓰기 때문.
- 산출물은 `-o bin/FITSOLO2.prg`, 기기 설치 파일명 `FITSOLO2.PRG`, 표시명 `FITLOG v2`, 로그 파일 `APPS/LOGS/FITSOLO2.TXT`. 앱 저장소는 App ID별로 분리되므로 v0.1(`FITSOLO.PRG`) 데이터와 섞이지 않는다.

```
# monkey.jungle
project.manifest = manifest.xml
base.sourcePath = source
base.resourcePath = resources
base.excludeAnnotations = profile;canary

# profile.jungle   (monkey.jungle 뒤에 지정: -f "monkey.jungle;profile.jungle")
base.excludeAnnotations = canary

# test.jungle      (-f "monkey.jungle;test.jungle" --unit-test)
base.sourcePath = source;test

# canary.jungle    (러너 자가 점검 전용: -f "monkey.jungle;test.jungle;canary.jungle" --unit-test)
base.excludeAnnotations = profile
```

| 빌드 | 명령 요지 |
|---|---|
| debug | `monkeyc -f monkey.jungle -d fr55 -y signing/developer_key.der -o bin/FITSOLO2.prg -O 3z -w` (`docs/05` 기본형) |
| release | 위 + `-r` (`(:debug)` 제외) |
| profile | release + `-f "monkey.jungle;profile.jungle"` |
| test | debug + `-f "monkey.jungle;test.jungle" --unit-test -o bin/FITSOLO2-test.prg` |

`-r`의 `(:debug)` 제외 동작과 다중 jungle의 키 덮어쓰기 순서는 `M0`에서 빌드 산출물 크기 비교로 확인한다.

### 6-3. 시드 파이프라인 (`data/seed-readable.json` → Monkey C 컴팩트 시드)

PRD 5-3에 따라 사람이 편집하는 단일 원본은 계속 `data/seed-readable.json`이다. 이를 **v2 스키마**로 올린다(1회 마이그레이션 `seedgen.py migrate-v1`, 결과를 사용자가 검토 후 커밋).

**v2 스키마 개요**

```json
{
  "schemaVersion": 2,
  "seedRev": 1,
  "bodyKg": 63,
  "muscleGroups": ["가슴", "등", "하체", "어깨", "팔", "코어"],
  "equipmentPresets": { "barbell": {"step": 2.5}, "plate_heavy": {"step": 2.5, "steps": [10.0, 5.0, 2.5]},
                        "pin": {"step": 1.0}, "dumbbell": {"step": 2.0},
                        "assisted": {"step": 2.5, "inverse": true}, "bodyweight": {"step": 2.5}, "timed": {"unit": "sec"} },
  "weightTables": { "gym-dumbbell": [10, 12, 13, 15, 17.5, 20, 22.5, 25] },
  "exercises": [
    { "exId": 12, "name": "시티드로우", "equipment": "pin", "muscle": "등", "unit": "reps",
      "step": null, "minKg": null, "maxKg": null, "weightTable": null, "met": 3.5,
      "defaults": { "minReps": 8, "maxReps": 12, "restSec": 150 },
      "swaps": [5, 0, 19], "legacyIds": ["ex-2"] }
  ],
  "routines": [
    { "routineId": 0, "name": "가슴 + 등 A",
      "items": [ { "exId": 0, "sets": 3, "minReps": 8, "maxReps": 12, "restSec": 120, "startKg": 13.0 } ] }
  ],
  "history": { "12": [ { "sessionId": 1, "plannedMain": 3, "minReps": 8, "maxReps": 12, "restSec": 150,
                         "sets": [ { "kg": 50.0, "reps": 8, "planReps": 8, "status": "skipped" } ] } ] }
}
```

**`seedgen.py` 단계**

1. **검증(실패 시 빌드 중단)**: `exId` 유일·0~254, `data/exid.lock.json`과 비교해 **재할당·재사용 금지**, `swaps`는 존재하는 ID·자기 자신 제외·≤ 4, 근육군 그룹당 ≤ 15종(4비트 이름 인덱스, 10종 초과 시 경고), 무게표 오름차순·중복 없음·≤ 32항목·≤ 8개, 루틴 항목 세트 ≤ 20·루틴 합계 ≤ 60, `minReps ≤ maxReps`, 휴식 5초 배수 ≤ 1275, `timed` ⇒ 단위 초·무게 없음, 이름 UTF-8 ≤ 48B.
2. **인코딩**: 카탈로그 16B 레코드(§2-3), 무게표, 루틴(항목 7B), 히스토리 초기값(L2 + L1 — **최초 실행 시 1회만** Storage로 복사, 이후 시드 갱신은 사용자 기록을 덮지 않음) → 각각 Base64.
3. **출력(결정적: 정렬·고정 포맷)**: `resources/seed/seed.xml`(`<jsonData>` 항목들, 근육군별 이름 배열 6개), `source/seed/SeedMeta.mc`(`SEED_REV`, `EX_COUNT`, `ROUTINE_COUNT`).
4. **리포트**: 블롭별 바이트 수(RAM 예산 대조), 경고(대칭이 아닌 대체 그래프, 무게표가 없는 핀 머신의 격자 밖 기록 등).
5. `--check`: 메모리에서 다시 생성해 커밋된 파일과 다르면 실패.

**원클릭 빌드** `tools/build.sh [debug|release|profile|test] [--install]`: `seedgen --check`(또는 `--write`) → `lint.py` → 컴파일 → 메모리·코드 크기 출력 → (선택) `install_device.py`.

**기존 22종목 데이터 정제 포인트 (`seed-readable.json` 실측 기반)**

| # | 대상 | 현황 | v2 조치 |
|---|---|---|---|
| 1 | 매달리기 | index 1(단위 회, 카탈로그 전용)과 index 2(단위 초)가 **같은 이름으로 중복** | 초 종목(데드행)과 회 종목을 다른 이름으로 분리하거나 하나 제거 — **사용자 확인 필요** |
| 2 | 매달리기(초) 범위 | `하체 + 어깨 B`에서 1~40, `플랭크+매달리기`와 기록에서 30~60 | 루틴별 범위 확정 |
| 3 | 시간 종목의 step | 플랭크·매달리기에 `stepKg` 2.5/1.0 존재(의미 없음) | `equipment: timed`, 무게·step 제거 |
| 4 | 루틴 기본 중량 `0.0` | 28개 항목 중 **19개**가 0.0 — "미설정"과 "0kg 맨몸"이 구분 안 됨 | 미설정은 `null`, 진짜 맨몸만 `0`(Reason 9와 C3 폴백 정확성) |
| 5 | 랫풀다운 41.3kg | step 2.5 격자 밖 값(lb 환산 추정) | `pin` + 해당 머신 무게표 |
| 6 | 펙덱 32→39kg, 후면 어깨 머신 25→32kg | step 1.0인데 7kg 간격 기록 | 핀 스택 무게표(예: 7kg 판 + 1kg 보조추) |
| 7 | 덤벨로우 13→15, 해머컬 7, 불가리안 10kg | 균등 step 2.5로 표현 불가한 덤벨 랙 | `dumbbell` + `gym-dumbbell` 표 |
| 8 | 어시스트 풀업 | 최근 54kg(전부 생략) vs 이전 9/7kg — **단위·의미 불일치**, 체중 63kg | 보조 중량 의미(보조량 vs 카운터웨이트) 확인 후 정정 — **사용자 확인 필요** |
| 9 | 시티드로우(`가슴 + 등 B`) | `minReps = maxReps = 12`(퇴화 범위) → 매 세션 "전 세트 상한 달성" | 범위 수정 또는 의도 확인 |
| 10 | MET 0.0 | 덤벨로우·매달리기×2·해머컬·데드리프트 | 기본 MET 채움 |
| 11 | ID 체계 | UUID / `ex-N` / `solo-ben…` 혼재, 루틴 ID도 `day-N`과 UUID 혼재 | 안정적 `exId`(u8)·`routineId`(u8) + `legacyIds` |
| 12 | v0.1 전용 필드 | `defaultRir`, `rir`, `rirConfirmed`, `targetWeightKg`, `policyApplied`, `reasonCode`, `warmupSets` | 제거(RIR UI 삭제, 세트 종류는 v2 `kind`로) |
| 13 | 모호한 종목명 | 이두 운동, 삼두 운동, 후면 어깨 머신 | 기구가 드러나는 이름(대체 그래프·무게 모델에 필요) |
| 14 | step의 위치 | 루틴 항목마다 `stepKg` | 종목(기구) 속성으로 이동 |
| 15 | 구성 변화가 있는 기록 | 플랭크(30~60/90초/3세트 → 40~120/150초/2세트), 데드리프트(기록 4세트 vs 루틴 3세트) | 정상 — 첫 v2 세션은 Reason 5(유지)로 동작함을 인지 |
| 16 | 기록의 날짜 | `sessionId` -1/-2(상대값), 실제 날짜 없음 | 합성 sessionId(내림차순)·`lastDay = 0`(날짜 미상) |
| 17 | 생략 기록의 중량 | 시티드로우 최근 세션 50kg × 8 전부 생략 등 | 생략으로 보존(최근 생략 보호 규칙 입력) |
| 18 | 카탈로그 규모 | 22종, 근육군·기구·대체 이웃 없음 | 50~60종으로 확장 작성(벤치프레스 계열, 인클라인 덤벨/머신 프레스, 딥스 등). PRD 예시 `인클라인 벤치프레스 → [인클라인 덤벨 프레스, 인클라인 머신 프레스, 벤치프레스, 딥스]` 반영 |

### 6-4. 단위 테스트 스위트 & 러너

**스위트 구성(`test/`)**

| 스위트 | 대상 | 핵심 케이스 |
|---|---|---|
| `BytesTest` | u16/u32 왕복, Fletcher-16 알려진 벡터 | |
| `WeightModelTest` | 균등·표·보조·클램프·격자 밖 ±1(§4-3 #18) | |
| `DualAnchorTest` | §4-3 결정표 20건(Epley `1~18회` · 웜업 격리 포함) × 전략 3종 | |
| `UndoInvariantTest` | 의사난수 500스텝 I1~I6 | |
| `ProgressionTest` | §4-6 결정표 15건 + `docs/03` §3 체크리스트 전 항목 | P2 |
| `SessionCoreTest` | Phase 전이 표, 60세트·20세트 한도, `REST_OVERTIME`/15분 `SLEEP`, `REST_PIN` 경과 차감, `ARG_MIN_STEP` 고정 | |
| `PersistenceCodecTest` | 버퍼 왕복, 손상 주입, gen 홀짝 슬롯 선택, 종료 커밋 멱등(`histMask`) | |
| `SchedulerMathTest` | deadline 최소값, 랩어라운드(`getTimer` 음수 구간), 초 경계 정렬 | 가짜 시계 |
| `InputGuardTest` | HOLD 상태 머신 + 가드 3종 + 중복 실행 가드 | 가짜 이벤트 |
| `KeymapTest` | 모든 화면에서 `LIGHT`/`HOLD DOWN` 바인딩 0, 모든 HOLD 보너스에 비-HOLD 대체 경로 존재 | UX 계약 검증 |

**러너 `tools/run_tests.py` (SDK 9.3.0 `MonkeyDoDeux` exit code 1 버그 + 시뮬레이터 hang 대응)**

1. `monkeybrains.jar`의 SHA-256을 계산한다. `KNOWN_BUGGY = e1a6f9018b0c2f7552e25a41b7a6e621e4322bda6916bfd7177e9f7538c385c8`.
2. 테스트 PRG 빌드(`--unit-test`). 기대 테스트 수 `N_expected` = `test/` 소스의 `(:test)` 어노테이션 개수.
3. 시뮬레이터가 없으면 실행하고 연결 가능할 때까지 대기한다.
4. `monkeydo bin/FITSOLO2-test.prg fr55 -t`를 **타임아웃 180초**로 실행하고 출력을 저장한다.
5. **타임아웃(hang)** 시: 시뮬레이터 프로세스 종료 → 재실행 → 대기 → 재시도(최대 2회). 3회째도 실패하면 실패.
6. **파싱**: `RESULTS` 표의 각 행 `^(\w+)\s+(PASS|FAIL|ERROR)$`와 마지막 줄 `PASSED (passed=N, failed=0, errors=0)` 또는 `FAILED (…)`.
7. **판정**:
   - 통과 조건 = 모든 행이 `PASS` **그리고** 요약이 `failed=0, errors=0` **그리고** `N == N_expected`(테스트가 조용히 빠지는 것 방지).
   - exit code 0 → 위 조건으로 판정. exit code 1 → **jar SHA가 `KNOWN_BUGGY`와 같고** 위 조건을 모두 만족할 때만 통과(경고 출력). 그 외 모든 경우 실패.
8. **카나리**: `--canary`는 일부러 실패하는 테스트(`(:canary)` 어노테이션, 평소 제외)를 넣어 빌드하고 러너가 **실패를 보고하는지** 확인한다. 다른 SDK·러너 변경이 실패를 숨기는 일을 막는다. CI 성격의 첫 실행과 SDK 변경 시 필수.

### 6-5. 실기기 설치 안전 (`tools/install_device.py`)

- 대상 파일명이 `FITSOLO2.PRG`가 아니면 거부한다. **`FITSOLO.PRG`는 절대 쓰지 않는다.**
- 설치 전 `FITSOLO.PRG`의 SHA-256을 기록하고 설치 후 다시 비교한다(변경 시 경고·중단).
- 기존 `FITSOLO2.PRG`가 있으면 `backups/<타임스탬프>/`로 백업한다.
- 임시 파일 기록 → `fsync` → SHA-256 대조 → `os.replace` 원자적 교체.
- `APPS/LOGS/FITSOLO2.TXT`가 없으면 빈 파일을 만든다(실기기 계측 활성화).
- 실행 전 대상 경로·백업 위치를 출력하고 **사용자 확인(`--yes` 없으면 대화형 확인)**을 받는다.

### 6-6. Zero-Lag 정적 가드 (`tools/lint.py`, 빌드 전 필수)

| ID | 규칙 | 범위 |
|---|---|---|
| L1 | `Storage.` / `Application.Storage` / `loadResource` 금지 | `Persistence.mc`·`Preloader.mc` 외 전부 |
| L2 | `new Timer.Timer` 금지 | `Scheduler.mc` 외 전부 |
| L3 | `toCharArray`, `getTextWidthInPixels`, `fitTextToArea` 금지 | `TextCache.mc` 외 전부 |
| L4 | `dc.clear` 금지 | `MainView.mc` 외 전부(파일 내 1회) |
| L5 | Dictionary 리터럴(`=>`) 금지 | `core/`, `ui/`, `SessionCore`·`Dispatcher`·`Scheduler` (Cold 파일은 `// cold-ok` 표시 줄만 허용) |
| L6 | `Lang.format`, 문자열 `+` 연결, 배열 리터럴 금지 | `ui/screens/`(Renderer) |
| L7 | `enableSensorEvents` 금지 | 전부(심박은 폴링) |
| L8 | `pushView`/`switchToView`/`Menu2` 금지 | 전부 |
| L9 | `core/`에서 `Toybox.WatchUi`/`Toybox.Application`/`Toybox.Timer` import 및 `System.getTimer` 금지 | `core/` |
| L10 | 핫패스 파일에서 `encodeNumber`/`decodeNumber` 금지(옵션 Dictionary 할당) | `core/`, `ui/` |
| L11 | `Long`/`Double` 리터럴(`l`, `d` 접미사) 금지 | 전부 |

### 6-7. Phase 1 구현 순서 & 마일스톤 체크리스트

| 마일스톤 | 목표 | 체크리스트 | 통과 게이트 |
|---|---|---|---|
| **M0 측정 우선** | 가정을 실측으로 바꾼다 | ☐ 새 UUID·manifest·jungle 3종 ☐ `build.sh`·`run_tests.py`(카나리 포함)·`lint.py`·`install_device.py` ☐ `FITPROBE`(별도 UUID) 작성: **KeyProbe**(§5-6 표), **FlashProbe**(`setValue`/`getValue` × {64B, 960B, 4KB} × {ByteArray, Array, Dictionary} × 20회), **MemProbe**(§2-1 단가), **VibeProbe**(펄스 5회 개별 호출 vs 단일 호출 duty-0 간격), **TextProbe**(한글 이름 `fitTextToArea`·`drawText` 비용, `↑▼▲` 글리프), **LogProbe**(`println` 비용), **ResProbe**(jsonData 청크 로드), `-r`·다중 jungle 동작 확인 | 프로브 결과로 §2-1 단가·§2-7 예산·§6-8 수치 갱신, **HOLD START/BACK 승격 여부 결정**, 펄스 파라미터 확정 |
| **M1 순수 코어 + 시드** | 엔진이 UI 없이 맞다 | ☐ `seedgen`(migrate-v1·검증·생성·`--check`) ☐ `Bytes`·`Catalog`·`WeightModel`·`SessionStore`·`SessionCore`·`DualAnchor`·`Planner` 스텁·`HistoryCodec` ☐ §6-4 스위트(P1분) | 테스트 100% 통과(카나리 정상 실패), lint 0 |
| **M2 Zero-Lag 루프** | 입력→메모리→즉시 그리기→지연 저장 완성 | ☐ `MainView`·`InputAdapter`(Behavior 모드)·임시 `Keymap` ☐ `Dispatcher`·`ViewModel`·`TextCache`·`UiState` ☐ `Scheduler`·`TaskQueue`·`Feedback`·`Persistence`(A/B·디바운스·`onHide`/`onStop`)·`Preloader`(부팅·세션 시작) ☐ 와이어프레임: 홈/루틴 선택, 준비(`SCR_PREP`), 휴식(`RESTING`/`REST_OVERTIME`/`SLEEP`), 화이트 기록(`SCR_WORK`), 시간 세트, 요약 ☐ `Perf` + `perflog.py` | 시뮬레이터: 정적 화면 wakeups 0/분, 10연타 쓰기 1회, 강제 종료 30회 무작위 지점 재개 100% 일치, 손상 주입 시 반대 슬롯 복구, `profile` 빌드 피크 ≤ 36KB |
| **M3 실기기 성능 검증** | FR55에서 렉 0 확인 | ☐ `install_device.py`로 `FITSOLO2.PRG` 병행 설치(사용자 확인) ☐ 스크립트화된 운동 시나리오(≥ 200입력, 연타·전환 포함) 수행 ☐ 로그 회수·리포트 | §6-8 게이트 전 항목 |
| **M4 UX 바인딩** | `docs/07` v2.4 확정안 반영 | ☐ `Keymap`·`UiState`·`screens/*`를 07 v2.4 계약대로 교체(엔진 무변경) ☐ 3단 단위 순환(`STEP_CYCLE`)·기록 최소단위 고정(`ARG_MIN_STEP`)·Epley(`1~18회`)·웜업 처방/고정·`REST_PIN` 즉시 차감·초과 시간(+15분 절전)·2원화 메뉴(`설정`/`종목 전환`) ☐ HOLD 보너스는 M0 결과에 따라 활성(미지원 시 `설정` 하단 1줄 폴백) | 07의 6대 돌발 상황 시나리오 스크립트 시뮬레이터·실기기 통과, `KeymapTest` 통과 |
| **M5 헬스장 1차 실전** | 실제 사용 | ☐ 2주간 실사용 ☐ 로그·피드백 수집 | 사용자 체감 "렉 0", 데이터 손실 0, 이슈 목록화 → Phase 2 |

### 6-8. Phase 1 실기기 통과 게이트 (Acceptance Criteria)

| 항목 | 기준(잠정, M0 후 확정) | 측정 |
|---|---|---|
| Hot 입력→그리기 | FR55 `profile` 빌드 p50 ≤ 30ms, **p95 ≤ 60ms, max ≤ 120ms** (≥ 200입력, 10연타 버스트 포함) | `I` 로그 |
| Warm 전환 | 첫 프레임 p95 ≤ 120ms | `I` 로그(액션 분류) |
| Cold | 부팅→홈 목록 ≤ 0.6s, 세션 시작→첫 세트 화면 ≤ 1.0s, 멈춘 화면 300ms 초과 0회 | `L`·`I` 로그 |
| 입력 경로 I/O | `ioInInput == 0` | 디버그 카운터 |
| 쓰기 병합 | 10연타 → `setValue` 1회, 운동 중 flush당 ≤ 2회 | `S` 로그 |
| 유휴 0Hz | 정적 화면 wakeups 0/분(flush 제외), 휴식 중 ≤ 61/분 | `W` 로그 |
| 메모리 | `profile` 빌드 피크(샘플) ≤ 36KB(P1 예산), **하드 게이트 < 50KB**, 코드+기본(`onStart` 직후) ≤ 24KB | `M` 로그 |
| 재개 | 정상 종료 경로 손실 0, 찢어진 쓰기 시뮬레이션 손상 0·손실 ≤ 디바운스 구간 | 시나리오 테스트 |
| 진동 | `REST_OVERTIME` 진입 시 여유 5회 펄스(`600/1100`), 마지막 세트 수동 완료 무진동(사용자 확인) | 수동 |
| 버튼 제약 | `LIGHT`·`HOLD DOWN` 바인딩 0, HOLD 보너스 OFF 상태에서 모든 기능 접근 가능 | `KeymapTest` + 수동 |
| 테스트 | 단위 테스트 100% 통과, 카나리 실패 탐지 | `run_tests.py` |
| 실전 | 헬스장 1차 실전 테스트에서 사용자 체감 렉 0 | 사용자 피드백 |

> **시뮬레이터 수치는 실기기 합격이 아니다.** M2 게이트는 "실기기 측정을 시작해도 된다"는 뜻일 뿐이며, Phase 1 통과는 M3·M5에서만 판정한다.

---

## 7. UX(`docs/07`) 연동 포인트 & 열린 결정 사항

### 7-1. UX가 채워 넣을 계약 (엔진 수정 없이 매핑되는 지점)

| UX 산출물(07 섹션 5) | 아키텍처 바인딩 위치 | 형식 |
|---|---|---|
| 화면 목록 | `UiState` 화면 ID ↔ `(Phase, Overlay)` 매핑 | 표 |
| 화면별 5버튼 매핑(+ HOLD 보너스) | `Keymap`의 `(화면, 키) → (Action 코드, 인자)` | 표 — §1-4 카탈로그의 액션만 사용 |
| 화면별 표시 정보·위계 | `screens/*` 렌더러가 ViewModel 필드(§1-4) 사용 | 레이아웃 박스(좌표·폰트·색 역할) |
| 메뉴 구조(순서 변경·대체·추가·휴식 고정·종료) | 오버레이 스택 + `SELECT` 시 발행할 도메인 액션 | 트리 |
| 큰 중량 이동·웜업·드롭·0kg 초기 세팅 모델 | `ADJ_WEIGHT(dir \| stepIdx \| ARG_MIN_STEP)`, `STEP_CYCLE`, `INSERT_SET(KIND_WARMUP)`, `PIN_WARMUP`, `FOCUS_TOGGLE` 조합 | 액션 시퀀스 |
| 0초 이후 동작 | `REST_OVERTIME`(+00:01… 1Hz) → +15분 `REST_OVERTIME_SLEEP`(0Hz) + `REST_PIN` 경과 차감 | 표 |

07이 위 카탈로그에 없는 **새 도메인 능력**(예: "직전 세트 값 복사", "드롭 비율 자동 계산")을 요구하면 엔진에는 **액션 1개를 추가**하는 것으로 끝나며 핫패스 구조는 바뀌지 않는다.

### 7-2. UX 설계 시 주의사항 (아키텍처 제약에서 나오는 것)

1. **`HOLD DOWN`·`LIGHT` 금지.** HOLD START/BACK은 M0 검증 전까지 "보너스"이며, 같은 기능의 **비-HOLD 경로가 반드시** 있어야 한다.
2. **HOLD가 걸린 키의 짧게 누름은 떼는 순간 실행**되어 약 0.1초 늦다. 횟수·중량 같은 핫패스 키에는 HOLD를 걸지 않는 것을 권장한다.
3. **정적 화면은 0Hz다.** 운동 기록 화면(`SCR_WORK`)·운동 전 준비(`SCR_PREP`)는 0Hz다. 휴식 초과(`REST_OVERTIME`)는 1Hz로 카운트업하되 15분(`900s`) 미조작 시 `REST_OVERTIME_SLEEP`(0Hz 절전)으로 자동 전환해 배터리 소모를 차단한다.
4. **진동은 세기·패턴을 바꿀 수 없다**(Forerunner duty cycle 고정). 구분 수단은 **횟수·길이·간격**뿐이다.
5. **앱이 꺼져 있으면 휴식 종료 진동을 줄 수 없다.** 세션 중 `BACK`으로 앱이 종료되지 않도록(엔진은 세션 중 루트 `BACK`을 소비함) 종료는 메뉴의 명시적 동작으로만 설계해 달라.
6. **메뉴 한 화면 ≤ 8행**, 행 텍스트는 박스 폭에 맞춰 잘린다. 한글 이름은 최대 2줄을 권장한다(`TextCache` 키의 `lines` ≤ 3).
7. **8색 팔레트**(검·흰·빨·초·파·노·청록·자홍), 안티앨리어싱·알파 없음. 색 역할은 `Pal.mc` 상수 하나로 모아 07의 역할 규칙을 그대로 옮긴다.
8. 「추가」 2단계 목록과 처음 여는 대체 후보 목록은 **이름이 한 프레임 늦게 채워질 수 있다**(Warm 등급, 약 100ms 이내). 휴식 중 프리페치로 대부분 가려진다.
9. 큰 중량 이동은 `STEP_CYCLE` + `ADJ_WEIGHT(dir | stepIdx)`(기구별 3단 단위 순환)로 O(1)에 지원하며, 기록 화면(`IN_SET`) 무게 수정은 `ARG_MIN_STEP`으로 최소 단위를 강제 고정한다.

### 7-3. PM·사용자 결정이 필요한 열린 사항

| # | 사항 | 아키텍트 기본안 |
|---|---|---|
| O1 | 과부하 10% 가드 vs 5% 규칙 충돌(§4-7 C1) | `COND_ONCE`에서는 5% 규칙이 10% 가드를 대체 |
| O2 | 구성 동일성에 휴식 포함 여부(C2) | 제외(플래그로 복원 가능) |
| O3 | FIT 추가 필드 `sess_id`(SESSION, 4B)와 tombstone(`reps = 255`) 규약, 시간 종목 255초 이상 클램프 | 채택 |
| O4 | 시드 데이터: 매달리기 중복, 어시스트 풀업 중량 의미, 시티드로우 12~12 범위, 0.0kg 미설정값(§6-3 #1·#2·#4·#8·#9) | 사용자 확인 후 정제 |
| O5 | `REST_OVERTIME` 초과 시간 표시 및 절전 정책 | **✅ 확정 (`docs/07 v2.4`)**: 0초 여유 5회 진동 → `+00:01`… 1Hz 초과 표시 → 15분(`900s`) 미조작 시 `REST_OVERTIME_SLEEP`(`+15:00+`, 0Hz) 자동 절전 |
| O6 | 슈퍼세트 교대 수행 UX/도메인 방식 | **✅ 확정 (`docs/07 v2.4`)**: 별도 슈퍼세트 교대 토글(`LINK_GROUP`) 폐기. `HOLD BACK` 종목 전환 리스트의 **직전 미완료 종목 #1 ★ 핀**으로 자연 교대 지원 |
| O7 | Undo의 UI 노출 시점(엔진은 P1부터 지원) | **✅ 확정 (`docs/07 v2.4`)**: P1부터 `HOLD UP`(`설정`)에서 완료 후 10초 내 #1 부스팅으로 노출. Phase 2 `.FIT`은 10초 유예 커밋 적용 |

### 7-4. `docs/07` (v2.4 확정본) 계약 대조 및 100% 정합화 결과

`docs/07-V2-UX-INTERACTION-SPEC.md` (v2.4 최종 확정본)의 모든 `ActionId` · `ScreenId` · `HapticPattern`을 대조하고 **06 · 07 · 08 간 모든 불일치를 해소 완료**했다.

**ActionId → 도메인 Action 매핑** (07 `ACT_*`는 `Keymap` 테이블의 이름, 엔진에는 §1-4 코드 전달)

| 07 `ActionId` | 08 Action(코드) | 변환 / 동작 규칙 |
|---|---|---|
| `ACT_CYCLE_STEP_UNIT` | `STEP_CYCLE` (UI 전용, 0x80대) | 준비/휴식/시간대기에서 `stepIdx = (stepIdx + 1) % 3` (2비트, 미저장). 4시 `±2.5` + `●○○` 갱신 |
| `ACT_ADJ_WEIGHT(dir, forceMinStep)` | `ADJ_WEIGHT(dir \| stepIdx<<4 \| ARG_MIN_STEP)` (0x02) | 준비/휴식은 `WeightModel.stepByIndex`, 기록(`SCR_WORK`)은 **`ARG_MIN_STEP` 강제로 `WeightModel.stepMin`** 고정! 웜업(`KIND_WARMUP`)이면 본세트 전파 금지, 본세트면 Epley(`1~18회`) 즉시 파생 |
| `ACT_ADJ_REPS(±n)` | `ADJ_REPS`(0x01) | 기록 화면 횟수 ±1, 시간 종목은 `stepIdx`에 따라 ±5/10/1초 |
| `ACT_TOGGLE_WORK_FIELD` | `FOCUS_TOGGLE` (UI 전용) | 기록 화면 `BACK`: 4시 `[케틀벨]`(무게 수정, 최소단위 고정) ↔ `[↕회]`(횟수 복귀) |
| `ACT_COMPLETE_SET` | `COMPLETE_SET`(0x06) | `IN_SET`·`TIMED_DONE`에서 유효. 마지막 세트 수동 완료 시 `ALL_DONE` (무진동) |
| `ACT_UNDO_LAST_SET` | `UNDO_LAST`(0x07) | 완료 후 10초 내 `설정` #1 부스팅(`lastCompletedAtMs` UI 4B) + P2 `.FIT` 10초 유예 커밋 |
| `ACT_START_NEXT_SET` | `ENTER_SET`(0x05) | `PREP`/`RESTING`/`REST_OVERTIME`/`SLEEP`에서 `START` 100% 불변 |
| `ACT_SET_REST_PERMANENT(exId, newTotalSec)` | `REST_PIN(newTotalSec)`(0x27) | `H.restTotal5`와 경과 시간 `elapsed` 기준 `remain`/`overtime` 즉시 차감·재계산 + Profile Overlay 영구 저장 |
| `ACT_ADD_WARMUP_SET` | `INSERT_SET(KIND_WARMUP)`(0x24, **P1 승격**) | `WeightModel.warmupSpec(ex, mainKg)` (예: `빈봉 20kg × 12회`, 휴식 60초, 본세트 격리) |
| `ACT_PIN_WARMUP_TO_ROUTINE` | `PIN_WARMUP`(0x29) | 현재 `W1` `(exId, kgX10, reps)`를 프로필 `warmupPins`에 영구 고정 |
| `ACT_OPEN_SETTINGS` (`HOLD UP`) | `NAV_OPEN(SCR_SETTINGS_MENU)` (UI 전용) | 3~4개 초간결 설정만 빌드 (종목 전환 중복 0, `HOLD BACK` 미지원 시 하단 1줄 폴백) |
| `ACT_OPEN_EXERCISE_SWITCH` (`HOLD BACK`) | `NAV_OPEN(SCR_REORDER)` (UI 전용) | 미완료 종목(직전 종목 ★ #1 핀) · `SWAP_EXERCISE`(0x21) · `ADD_EXERCISE`(0x22) 통합 진입 |
| `ACT_REORDER_NEXT(slot)` | `MOVE_NEXT(slot)`(0x20, **P1**) | `slotOrder` 16B 수정, `lastSwitchedFromSlot` UI 1B 유지 |
| `ACT_SET_MAIN_COUNT(n)` / `ACT_SKIP_EXERCISE` | `ADJ_SET_COUNT`(0x23) / `END_EXERCISE`(0x28) | `설정` 메뉴에서 실행 |
| `ACT_CONFIRM_END(saveRoutine)` | `FINISH_SESSION`(0x42) [+ `COMMIT_ROUTINE`(0x44)] | 요약 화면 `기본 루틴 업데이트` 선택 시 순서대로 발행 |
| `ACT_CARDIO_*` | `CARDIO_*`(0x50대) | P2 |

**ScreenId ↔ (Phase, Overlay)**

| 07 `ScreenId` | 08 파생 규칙 | 타이머 / 시각 |
|---|---|---|
| `SCR_HOME` | `IDLE` | 0Hz · 루틴명 + 대표 종목 1줄 미리보기 |
| `SCR_RESUME_GATE` | `IDLE` + 복원 세션 + `≥ 30분` (`H.lastMin`) | 0Hz |
| `SCR_PREP` | `PREP` (횟수 종목) | **0Hz · 다크** · 상단 **`중량 선택`**(웜업 시 **`웜업`**) · `직전 40kg × 10회` / `11회 추천` |
| `SCR_WORK` | `IN_SET` (횟수 종목) + `UiState.focus` | **0Hz · 화이트 반전** + 상단 **`기록`** · 4시 `[케틀벨]`↔`[↕회]` |
| `SCR_WORK_TIMED` | `IN_SET`(PREP), `TIMED_RUNNING`(1Hz), `TIMED_PAUSED`, `TIMED_DONE` | 준비/일시정지/완료 0Hz, 진행 1Hz |
| `SCR_REST` | `RESTING`(1Hz), `REST_OVERTIME`(1Hz), `REST_OVERTIME_SLEEP`(0Hz) | **다크 쌍둥이 UI** · 상단 타이머/`+00:20`/`+15:00+` + **`중량 선택`** |
| `SCR_SETTINGS_MENU` / `SCR_REORDER` / `SCR_SWAP` / `SCR_ADD_*` / `SCR_EDIT_*` / `SCR_CONFIRM_END` | 오버레이 스택 (최대 깊이 3) | 휴식 진입 시 백그라운드 1Hz 유지(메뉴 행만 렌더) |
| `SCR_SUMMARY` | `ALL_DONE` · `FINISHING` · `FINISHED` | 0Hz · 마지막 세트 수동 완료 무진동 |
| `SCR_CARDIO_*` | `kind = 2` 세션의 Phase | P2 |

**HapticPattern → `Feedback` 파라미터 (FR55 고정 duty 대응 — 07 §5-3과 100% 일치)**

| 07 패턴 | 08 구현(횟수 × 켬 ms / 주기 ms) | 비고 |
|---|---|---|
| `VIBE_REST_DONE_CALM_5X` | **5 × 600 / 1100** | 600ms 켬 · 500ms 쉼 × 5 (여유 타이머 리듬, `SL_VIBE` 개별 호출) |
| `VIBE_TIMED_DONE` | **2 × 500 / 900** | 시간 운동 완주 |
| `VIBE_INTERVAL_START` | **1 × 120** | 인터벌 시작 가벼운 1틱 (P2) |
| `VIBE_INTERVAL_WARN` | **1 × 80** | 3·2·1초 예고 틱 (P2) |
| `VIBE_INTERVAL_SWITCH` | **2 × 250 / 430** | 질주↔회복 전환 (P2) |
| `VIBE_HIGH_HR` | **2 × 220 / 400** | 고심박 경고 (P2) |
| 마지막 세트 수동 완료 | **무진동 (0회)** | 사용자가 직접 `START` 누른 직후 불필요한 진동 제거 |

**기존 6개 불일치 항목 정합화 해소 기록 (v2.4)**

1. ✅ **진동 duty 제약 해소**: `docs/07 §5-3`에서 duty % 표기 및 3+2 분할 호출 전제를 제거하고, 08의 `SL_VIBE` 개별 호출(`횟수 × 켬 ms / 주기 ms`) 규격으로 완전 통일.
2. ✅ **시간 세트 완료 방식 합의**: 0초 도달 시 `TIMED_DONE`(0Hz, 2회 진동) → `START` 확정 유지.
3. ✅ **메뉴 깊이 ≤ 3 유지**: 2원화 메뉴로 재편되어 `종목 전환 → 종목 추가 → 부위 → 종목` 진입 시 `종목 전환` 오버레이를 치환(replace)하면 최대 스택 깊이 ≤ 3 엄수 가능.
4. ✅ **고심박 배지(`♥ 172`) 갱신**: `SCR_WORK` 0Hz 유지(입력 시 갱신, 필요 시 P2 0.2Hz 옵션), 평소 0px 완전 숨김 합의.
5. ✅ **배지 특수 글리프 의존 제거**: `↑+1회`·`▼-2.5kg 권장`을 **`직전 40kg × 10회` / `11회 추천` / `직전 6회 · 감량 권장`** 순수 텍스트로 교체 완료 (`♥`·`★`·`▶`만 `M0 TextProbe` 확인, 미지원 시 프리미티브/ASCII 대체).
6. ✅ **메뉴 위 백그라운드 1Hz**: 휴식 카운트다운/초과 틱은 메뉴 위에서도 계속 진행하되 메뉴가 덮고 있는 동안은 메뉴 행만 렌더(불필요 리드로우 차단).

---

## 부록 A. Zero-Lag 코딩 규칙 (리뷰 체크리스트)

1. 입력 콜백·`onUpdate`·`SessionCore`에서 `Storage`·`loadResource`·`pushView` 호출 0.
2. 런타임 상태에 Dictionary·중첩 Array·클래스 인스턴스 다수 생성 금지. ByteArray + `const` 오프셋.
3. `onUpdate` 그리기 단계 할당 0. 문자열은 ViewModel이 값이 바뀔 때만 생성.
4. `dc.clear()`는 `MainView.onUpdate`에서 1회.
5. Timer는 `Scheduler`의 1개뿐. 모든 지연 작업은 `Scheduler.set(slot, at)`.
6. 핫패스 루프 상한 ≤ 20회(Undo의 60회 스캔만 예외). 1,000회 넘는 루프는 TaskQueue 시분할.
7. `has` 검사·`Method` 생성·`VibeProfile` 생성은 부팅 시 1회.
8. 시간 비교는 항상 `(a - b) < 0` 형태(`getTimer` 랩어라운드 안전).
9. 무게는 `kg × 10` 정수, `Long`/`Double` 금지.
10. 플러그인은 소유자 역참조 금지(필요 시 `weak()`), 큰 객체는 종료 시 `null`.
11. 새 기능은 Port(§1-6)에만 붙이고 `SessionCore`·`Dispatcher` 본문은 건드리지 않는다.
12. 성능 주장은 실기기 `APPS/LOGS/` 실측으로만 한다. 시뮬레이터 수치는 참고치다.
