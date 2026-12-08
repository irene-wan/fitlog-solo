# 12. FR55 실기기 지연 부검 & Zero-Lag 대수술 설계 (W1F)

- **작성**: 2026-12-08, 브리프 `docs/briefs/BRIEF-W1F-SPEED-SURGERY-DIAG.md` 대응
- **성격**: 읽기 전용 진단 + 설계. `source/`·`test/`·`data/`는 한 줄도 바꾸지 않았고, 시뮬레이터·`tools/run_tests.py`도 돌리지 않았다.
- **근거**: 실기기 로그 4개(아래 §1-1), 현재 소스(줄 번호 인용), SDK 9.3.0의 `fr55` 디바이스 프로필(`compiler.json`, `fr55.api.debug.xml`, `bin/projectInfo.xml`).
- **신뢰도 표기**: 【실측】 로그에서 바로 읽은 값 · 【코드】 소스에서 확인한 사실 · 【SDK】 SDK 파일에서 확인한 사실 · 【추론-높음/중간】 근거가 있는 추론 · 【미확정】 프로브 없이는 알 수 없음.

> 이 문서의 숫자 중 【추론】·【미확정】 값은 **설계 가설**이다. §9의 실기기 프로브로 확정하기 전에는 "속도 합격"으로 표현하지 않는다(AGENTS.md §2, 시뮬레이터 ≠ 실기기).
>
> **줄 번호 기준**: 이 문서가 인용하는 `source/` 줄 번호는 **로그를 만든 빌드의 소스**(2026-12-08 11:18 이전 스냅샷)다. 작성 도중 11:34~11:37에 다른 작업이 소스 14개 파일을 고쳤으므로 현재 파일과 줄 번호가 다를 수 있다. 관찰된 변경과 이 문서의 대응 관계는 §11에 적었다.

---

## 0. PM/대표님용 5줄 요약 (브리프 출력 ④)

1. **버튼 한 번마다 화면 전체를 처음부터 다시 계산**한다(글자 맞춤 3~4회 포함). FR55의 앱 실행기는 초당 약 10만 명령 수준이라, 이 계산과 그리기에 버튼 1회당 0.14초(홈)~0.32초(무게 조절)가 걸린다.
2. **빠르게 연타하면 화면이 멈춘다**: 시계는 화면 그리기보다 버튼 처리를 먼저 하는데, 버튼 1번 처리가 사람의 연타 간격만큼 오래 걸려 그림 차례가 오지 않는다. 그래서 최대 **2.1초** 동안 화면이 정지했다.
3. **자동 저장할 때마다 0.3초 멈춘다**: 1.2KB 데이터의 손상 검사값(CRC)을 앱 코드로 직접 계산해서 0.25초가 걸린다(저장 멈춤의 82%). FR55에 **내장된 C 해시 기능**으로 바꾸면 수 ms로 줄어들 것으로 본다(실기기 확인 필요). 또 연타 중에도 8초가 지나면 강제로 저장하는 규칙 때문에 연타 한가운데서 멈춘 적이 있다.
4. **위·아래·BACK은 손을 뗄 때 반응이 시작된다**: 손가락이 버튼을 누르고 있는 0.08~0.14초가 그대로 지연에 더해진다. 누르는 순간 반응하도록 바꿀 수 있다.
5. **고치면**: 1단계(P0)에서 연타 정지(최대 2.1초 → 0.4초 이하)와 저장 멈춤(0.3초 → 약 0.05초)이 사라지고, 2단계(P1)까지 마치면 한 번 누름의 체감은 **지금 약 0.52~0.60초 → 약 0.20~0.31초**가 목표다. 다만 화면 전송에 드는 약 0.12초는 하드웨어 한계라 0으로 만들 수 없고, 모든 숫자는 실기기 측정으로 확정한다.

---

## 1. 근거 데이터와 측정 구간 정의

### 1-1. 로그 4개의 관계 【실측】

| 파일 | 줄 수 | 내용 | 비고 |
|---|---:|---|---|
| `FITPROBE_run1.TXT` | 100 | KeyProbe(`K`), FlashProbe(`S`/`L`), ResProbe, LogProbe | `H`(홀드 타이머) 레코드가 없다 → **현재 `harness/probe/source/ProbeApp.mc`(홀드 타이머 포함)보다 이전 버전**으로 찍힌 로그다. `KEY_DOWN`은 측정되지 않았다. |
| `FITSOLO2_run1.TXT` | 143 | 부팅 2회, 홈 이동 24회, 세션 시작 2회 | |
| `FITSOLO2_run2.BAK` | 232 | **앞 143줄이 run1과 바이트 단위로 같고**, 이어서 3번째 부팅 + 운동 화면 89줄 | 로그 회전본 |
| `FITSOLO2_run2.TXT` | 62 | BAK 마지막 줄(`S,62967760`) 직후(`M,62967770`)부터 이어짐 | 겹침 없음 |

분석은 `BAK + TXT`를 이어 붙인 294개 레코드로 했다. `B` 레코드가 있으므로 `source-perf/profile/Perf.mc` 계측이 들어간 **profile 빌드**(`-r -O 3z`, `tools/build.sh:37`)의 로그다. 실기기 런타임은 FW 11.03 / Connect IQ 6.0.4(W1E 크래시 로그), `totalMemory = 126,992 B`다.

레코드 형식 (`source-perf/profile/Perf.mc:103-124`):

| 종류 | 필드 | 의미 |
|---|---|---|
| `I` | `t_end, action, ms, usedMem` | 입력 → 프레임 끝 |
| `S` | `t, key, bytes, io_ms, crc_ms` | 체크섬 시간(`_checksumMs`) + `Storage.setValue` 시간 |
| `L` | `t, key, ms, bytes` | 읽기 |
| `M` | `t, tag, used, peak` | 메모리 (tag 0 부팅, 1 프리로드, 2 플랜, 3 저장 직후) |
| `W` | `t, wakes, phase` | 60초 창의 타이머 기상 수 |

액션 코드: `2 = A_ADJ_WEIGHT`, `64 = A_START_SESSION`, `133 = U_STEP(0x85)`, `138 = U_HOME_MOVE(0x8A)` (`source/core/Ids.mc:84-107`, `source/ui/UiState.mc:16,21`).

### 1-2. `I` 구간에 정확히 무엇이 들어가나 (과제 1-②의 전반부) 【코드】

`I = Perf.frameEnd()` 시각 − `Perf.inputBegin()` 시각.

- 시작: `Dispatcher.key()` 안, **`Keymap.current()` 평가가 끝난 뒤** (`source/app/Dispatcher.mc:78`).
- 끝: `MainView.onUpdate()`의 마지막 줄 (`source/ui/MainView.mc:15`).
- `inputBegin()`은 아직 그려지지 않은 입력이 있으면 시작 시각을 갱신하지 않는다 (`source-perf/profile/Perf.mc:50-55`). 그래서 **연타 중에는 "첫 입력 → 첫 프레임"**을 잰다. 몇 번 눌렸는지는 기록되지 않는다(n_keys 필드 없음).

| 구간 | `I`에 포함? | 내용 |
|---|---|---|
| 손가락 누름 → OS 이벤트 | ✗ | UP/DOWN은 OS가 release 때 `onPreviousPage/onNextPage`를 보낸다. BACK/START는 앱(RawHold)이 release까지 미룬다(§6). |
| 큐 대기 (앞선 저장·타이머·그리기 때문에) | ✗ | 저장 중에 누른 버튼은 최대 ~0.46초 대기 후 처리된다(§7-2). |
| `Clocks.sync`, `normalize`, `Keymap.current` | ✗ | `Dispatcher.mc:62-72` (78줄 이전) |
| BACK/START의 `onKeyPressed`(RawHold.begin) | ✗ | `InputAdapter.mc:114-123` |
| 액션 + `_effects`(저장 예약·Timer 재무장) | ✓ | `Dispatcher.mc:80-82`, `89-117` |
| `ViewModel.refresh()` 전체 재구성 | ✓ | `Dispatcher.mc:128` — **입력마다** 실행 |
| `requestUpdate` → `onUpdate` 사이에 처리된 다른 입력·타이머 | ✓ | 연타 시 연쇄 입력의 핸들러 전부, 겹친 저장(CRC+쓰기) |
| `onUpdate` 그리기 | ✓ | `MainView.mc:10-16` |
| `onUpdate` 이후 화면 전송 | ✗ | 프레임 직후 ≥115ms 블록으로 추정(§2-3) |

따라서 **`I`는 사용자 체감 지연의 일부일 뿐**이다. 체감 지연은 대략 `탭 대기 + 큐 대기 + I + 화면 전송`이다. 브리프의 "145 + 320 = 465ms"는 고정 OS 지연 145ms를 가정했고 화면 전송을 빠뜨렸다(§6-2에서 정정).

### 1-3. FR55 VM 환율 (보정값) 【추론-높음】

- `Bytes._crcRun`(`source/core/Bytes.mc:67-80`)은 바이트당 바이트코드가 약 19.5개다(4바이트 언롤 본문 16+18+18+18개 + 루프 오버헤드 약 8개, 4로 나눔). 1,230바이트 ≈ **약 24,000 바이트코드 → 실측 248ms**.
- 따라서 FR55에서 산술 위주 Monkey C는 **바이트코드 1개당 약 10µs, 초당 약 10만 개**다.
- 교차 검증: `A_START_SESSION`은 `SessionStore.initEmpty()`의 `Bytes.fill` 두 번으로 1,232바이트를 채운다(`source/core/SessionStore.mc:328-329`, 바이트당 약 14 바이트코드 → 약 17,000개 → **모델 예측 약 178ms**). 화면은 "불러오는 중" 한 줄짜리인데 실측 `I`는 **230~267ms**【실측】다. 모델과 맞아떨어진다.
- 함수 호출, 모듈 심볼 조회, 문자열 할당, 네이티브 호출(`Timer`, `getFontHeight`, `String.equals`)의 단가는 **보정되지 않았다**【미확정】. 현재 핫패스는 3~5단 접근자 체인(`SessionCore.phase()` → `SessionStore.phase()` → `buf[..]`, `SessionStore.stX()` → `_eo()` → `Bytes.u16()`)이 매우 많아서, 실제 비용은 바이트코드 수로 잡은 추정보다 클 가능성이 높다.

---

## 2. 정량 병목 표 (브리프 출력 ①)

### 2-1. 입력 → 프레임 끝 (`I`) 【실측】

| 액션 | n | min | p50 | p90 | max | ≥500ms | 평시 값(연쇄 제외) |
|---|---:|---:|---:|---:|---:|---:|---|
| `U_HOME_MOVE` (홈 목록) | 24 | 135 | 221.5 | 258.8 | 276 | 0 | 캐시 적중 **135~138** (n=8) / 미스 **201~276** (n=16, p50 242.5) |
| `A_START_SESSION` | 3 | 230 | 264 | 266 | 267 | 0 | 1,232B `Bytes.fill`이 지배 (§1-3) |
| `U_STEP` (BACK 단위 순환) | 16 | 253 | 270 | 673.5 | **1,517** | 4 | **253~271**, p50 268.5 (n=12) |
| `A_ADJ_WEIGHT` (UP/DOWN 무게) | 60 | 298 | 321 | 783.9 | **2,062** | 8 | **298~372**, p50 320 (n=52) |

### 2-2. 디바운스 저장 (`S`, 세션 1,232B, n=21) 【실측】

| 항목 | min | p50 | max | 비중 |
|---|---:|---:|---:|---:|
| 체크섬 `crc16(1232B)` (`crc_ms`) | 247 | **248** | 261 | **저장 블로킹의 81.5%** |
| `Storage.setValue` (`io_ms`) | 32 | 49 | 214 | 18.5% |
| 블로킹 합계 (체크섬 + 쓰기) | — | **297** | **461** | 100% |
| (profile 전용) 저장 직후 `Perf.drain()` println | 84 | 106~146 | 195 | 쓰기 종료 → 다음 입력 시작 간격(n=7). 출시 빌드에는 없음 |

### 2-3. 원자 비용 (단가) 표

| 항목 | 값 | 근거 | 신뢰도 |
|---|---|---|---|
| Monkey C 산술 바이트코드 | ≈10µs/개 (≈10만/초) | §1-3 | 추론-높음 |
| `Graphics.fitTextToArea` 1회 (한글, 캐시 미스) | **+64~71ms** (1회), 2회 또는 긴 문자열이면 +98~139ms | 홈 미스 201/202/207/208 − 적중 137 | 실측 차분 |
| `TextCache.fit` 적중 1회 | 약 5~11ms | `isqrt` Newton 약 12회 × 2(`TextCache.mc:14-18`) + 최대 24칸 선형 탐색과 `String.equals`(`25-34`) | 추론-중간 |
| `crc16` 1,232B | 247~261ms | `S` 레코드 | 실측 |
| `Storage.setValue` 1,232B | 32~214ms (p50 49) | `S` | 실측 |
| `Storage.setValue` 4,096B (프로브) | 58~345ms (p50 67, n=11) | FITPROBE | 실측 |
| `Storage.getValue` 소용량 (31~74B) | 26~30ms (튐 192) | `L` 키 100~120 (n=37) | 실측 |
| 프레임 직후 블록 (화면 전송으로 추정) | **≥115ms** (115/121/123/141/141…) | 연쇄 입력에서 "앞 프레임 끝 → 다음 입력 시작" 간격 11건 중 최소 115, 115ms 미만은 0건. FITPROBE의 press→behavior +138~148 군집과도 맞는다 | 추론-중간 |
| `System.println` 1줄 (실기기 파일) | 약 10~20ms | FITPROBE START press→select +15~25ms(println 포함) · 저장 후 drain 간격 | 추론-중간 |
| 메모리 | 부팅 85.4KB → 프리로드 92.4KB → 운동 중 **96.1KB / 126,992B (75.7%)** | `M` | 실측 |

### 2-4. 시나리오별 병목 비중

**(A) 평시 단일 UP/DOWN 무게 조정 — 체감 약 0.52~0.60초**

| 구성 | ms | 비중(중앙값 기준) | 신뢰도 |
|---|---:|---:|---|
| 탭 대기 (OS가 release에 `onPreviousPage` 전달) | 80~140 | ~20% | 추론-중간 |
| 핸들러 + `ViewModel.refresh` (Monkey C) | 160~250 | ~37% | 추론-중간 (§3-3 H1) |
| `onUpdate` 그리기 | 70~160 | ~21% | 추론-중간 |
| ↳ 위 두 항목의 합 = `I` | **320** | 58% | **실측** |
| 프레임 후 화면 전송 | 115~140 | ~22% | 추론-중간 |

**(B) 연타 기아 — 최악 2,062ms (§7-2)**

| 구성 | ms | 비중 |
|---|---:|---:|
| `I`에 안 잡힌 큐 대기 (저장+drain 중 누름) | 0~460 | 측정 밖 |
| 연쇄 입력 핸들러 (그리지 않고 입력만 처리) | ≈1,740 (2,062 − 평시 320) | **≈84%** |
| 마지막 1회분 (핸들러 + 그리기) | ≈320 | ≈16% |

**(C) 저장 충돌 — 297ms(p50) / 461ms(max) + profile drain 84~195ms**: 체크섬 81.5%, 쓰기 18.5%.

**(D) 홈 이동**: 적중 137ms, `fitTextToArea` 미스마다 +65ms 안팎.

---

## 3. 과제 1 — `U_STEP`(270ms)이 `HOME`(137ms)의 "정확히 2배"인 이유

### 3-1. 결론

**프레임 양자화가 아니다.** 입력마다 도는 Monkey C 작업과 그리기 비용을 더한 값이 우연히 약 2배가 됐을 뿐이다. 근거는 네 가지다.

1. 양자화라면 값이 약 134ms의 정수배에 몰려야 한다. 그런데 `A_ADJ_WEIGHT` 평시 값은 **298~372**(p50 320, 134×2.39)이고, `U_STEP`에도 253·265가 있으며, 홈 미스는 201~276에 연속으로 퍼져 있다. 【실측】
2. 외부 화면 주기에 맞춰 기다린다면 누른 위상에 따라 최대 한 주기(약 0~134ms)의 흔들림이 생긴다. 실제로는 적중 시 **±1~2ms**(135~138, 268~271)로, 순차 CPU 작업의 결정적 패턴이다. 【실측】
3. 화면 전송은 `onUpdate`가 끝난 **뒤**에 일어나는 것으로 보인다(§2-3, 최소 간격 115ms). 즉 `I` 구간 밖이라 `I`를 두 배로 만들 수 없다. 【추론-중간】
4. 화면이 단순한 `A_START_SESSION`도 230~267ms인데, 이는 1,232B `Bytes.fill` 모델(약 178ms)로 설명된다. 134의 배수와는 상관없다. 【추론-높음】

### 3-2. 코드 경로 줄 단위 분해 【코드】

| 단계 | HOME `U_HOME_MOVE` (137) | `U_STEP` (268.5) | `A_ADJ_WEIGHT` (320) |
|---|---|---|---|
| 입력 전달 | `onPreviousPage/onNextPage` (release 시) `InputAdapter.mc:104-105` | press: `onKeyPressed` → `Keymap.current(HOLD_BACK)` **전체 평가** + `RawHold.begin` → `Scheduler.set(S_HOLD,550)` → `_arm()` = **Timer.stop+start** (`InputAdapter.mc:114-123`, `Scheduler.mc:43-51,105-143`) / release: `RawHold.release` → `cancel()` → `Scheduler.clear` → **Timer 재무장** → `Dispatcher.key` (`InputAdapter.mc:125-131`) | HOME과 같음 |
| `Dispatcher.key` 공통 (78줄 이전, `I` 밖) | `Clocks.sync`, `phase()` 3회(각 3~4단 호출), `busy()`, `normalize()`, `Keymap.current()` (`Dispatcher.mc:61-72`) | 같음 | 같음 |
| 액션 | `home=(home+arg)%n` → `CM_UI` (`UiState.mc:183-187`) | `canStep()`(phase·isRest·`targetIsTimed`→`target`→`curSet`→…·`usesWeight(targetEx)`) + `_setFlags` → **`CM_UI\|CM_USER\|CM_PERSIST`** (`UiState.mc:216-221,235-241`) | `SessionCore.dispatch` → `normalize()` 재실행 → `_adjWeight`: `DualAnchor.derive(t)` + `WeightModel.step` → `offset` → `idxCeil/idxFloor` (무게표 종목은 **표 선형 탐색**, 반복마다 `Catalog.tblKg`→`Bytes.u16`) (`SessionCore.mc:215-235,344-365`, `WeightModel.mc:34-96`) |
| `_effects` | `_tick()`만 | `p32(H_LASTMUT)` + `markDirty` → `Scheduler.set(S_FLUSH)` → **Timer.stop+start (매 입력)** + `_tick()` (`Dispatcher.mc:91-115`, `Persistence.mc:50-66`) | 같음 |
| `ViewModel.refresh` (**입력마다, 프레임과 무관**) | 필드 약 20개 초기화 → `_list`: `_row`×3 + **`TextCache.fit`×3** + `routinePreview` + **fit×1** = **fit 4회** (`ViewModel.mc:78-122,134-140,114`) | `draft()`→`derive` + `_dots`(반복마다 `slN()` 재호출, 세트당 `isMain`·`stStatus` 체인) + title **fit** + `_big(num())` + `_stepLabel` + `_lines`: `ref(t)` 재계산 + 문자열 3~5개 연결 + **fit×2** = **fit 3회, 문자열 할당 12~15개** (`ViewModel.mc:266-405`) | U_STEP과 같음 + `derive`가 수동 중량 분기에서 `ref()`+`epley()`(`effLoad`×2) 추가 실행, line2(`N회 추천`)가 바뀌면 **`fitTextToArea` 미스** (`DualAnchor.mc:105-108`) |
| `onUpdate` 그리기 | `clear` + `drawText` 6 + `fillRectangle` 1 + `setColor` 4 (`Wireframe.mc:104-126`) | `clear` + `fillRoundedRectangle` 1 + `drawText` 8(그중 `aux=""` **빈 문자열 1개**, `Wireframe.mc:71`) + `FONT_NUMBER_MEDIUM` 1 + 세트 도트 원 3~8개 + stepDot 원 3개 + `setColor` 약 15 (`Wireframe.mc:30-102`) | U_STEP과 같음 |

**차이 131.5ms(268.5 − 137)의 출처**: ① 작업 화면 VM 추가분(`derive`·`_dots`·문자열 할당·`p32`·**매 입력 Timer 재무장**) ② 작업 화면 그리기 추가분(큰 숫자 폰트, 원 6~11개, 둥근 사각형, `drawText` +2개). 홈은 fit이 4회로 오히려 1회 많다. 그런데도 작업 화면이 느리므로 **fit 외의 VM 작업과 그리기가 차이를 만든다**. 둘의 비율은 현재 로그로 나눌 수 없다(H1/H2, §9 프로브로 판정).

**`A_ADJ_WEIGHT` − `U_STEP` = 51.5ms**: 그리는 화면이 같으므로 이 차이는 **순수 로직**이다. `SessionCore.dispatch`/`_adjWeight`/`WeightModel` 탐색, `derive`의 Epley 분기, 가끔 생기는 line2 fit 미스가 들어 있다. 【실측 차분 + 코드】

`U_STEP`은 UI 플래그(`H_UIF` stepIdx) 하나만 바꾸는데도 `CM_PERSIST`로 **1.5초 뒤 1,232B 저장(약 300ms 멈춤)을 예약**한다. 단위 순환만 반복해도 저장 멈춤이 계속 생긴다. 【코드】

### 3-3. 가설 순위 (diagnosing-bugs Phase 3: 반증 가능한 예측 포함)

| 순위 | 가설 | 맞다면 (예측) | 판정 프로브 |
|---|---|---|---|
| **H1** | 입력마다 실행되는 Monkey C(핸들러 + `refresh` 전체 재구성 + Timer 재무장)가 `I`의 과반(추정 50~78%)이다 | `t_logic + t_vm` 계측 시 `U_STEP` ≥ 140ms, HOME ≈ 40~70ms. `refresh`를 `onUpdate`로 옮기면 단일 입력 `I`는 거의 그대로지만 연타 `I_max`는 급감한다. 연쇄 사례 분해(§7-6)와도 맞는다 | `I2` 분해 필드(§9-2), M4·M6 |
| **H2** | 작업 화면 그리기(`onUpdate`) 자체가 무겁다 (큰 숫자 폰트·한글 XTINY·원·둥근 사각형) | 정적 문자열로 같은 레이아웃만 그리는 D2 프로브에서 `t_dc` ≥ 100ms. 원·둥근 사각형·빈 텍스트를 뺀 D3는 ≥30% 감소 | D2/D3/D4 |
| H3 | MIP 화면 주기에 프레임이 양자화된다 | 연속 프레임 프로브에서 프레임 간격이 정수배로만 나타나고 `I`에 위상 흔들림이 생긴다 → §3-1 근거 1·2로 **이미 기각 쪽** | D0 연속 프레임 |
| H4 | 힙 75.7% 사용 + 입력당 문자열 12~15개 할당 → 할당기 비용 증가 | 문자열을 재사용하면 `t_vm` 감소폭이 바이트코드 감소분보다 크다 | M7, `t_vm` 전후 비교 |
| H5 | `Timer.stop/start` 네이티브 호출이 비싸다 (U_STEP/A_ADJ만 입력당 1~3회, HOME은 0회) | M6에서 재무장 1회 ≥5ms면 차이의 상당 부분을 설명한다 | M6 |

H1과 H2는 배타적이지 않다. 대수술 설계(§8)는 **두 쪽 모두에서 이득을 보도록** 짰다(VM 작업은 O(1)로, 그리기는 호출 다이어트로).

### 3-4. `requestUpdate`/`onUpdate`가 연타 기아를 만드는 방식 (과제 1-②의 후반부)

`Dispatcher._render()`(`Dispatcher.mc:127-134`)는 입력마다 ① `ViewModel.refresh(m)`으로 전체를 다시 계산하고 ② `requestUpdate()`를 부른다. FR55 VM은 **대기 중인 입력 이벤트를 대기 중인 `onUpdate`보다 먼저 처리**한다. 근거는 둘이다. FITPROBE에서 START는 press와 select가 렌더 없이 +15~25ms 간격으로 연속 처리됐고, FITSOLO2에서는 2초 동안 `frameEnd`가 한 번도 없었다. 【추론-중간】

그래서 입력 1회 처리 비용 L이 사람의 연타 간격(약 140~250ms)과 비슷하거나 크면 큐가 비지 않고, 그리기 차례가 오지 않는다. `refresh`가 프레임당 1회가 아니라 **입력당 1회** 돌기 때문에 연타할수록 버려지는 계산이 쌓인다. 해법은 §8 P0-3에 있다.

### 3-5. `dc.setClip` 부분 갱신 vs 드로우 호출 극소화 (과제 1-③)

| | 드로우 호출 극소화 | `setClip` 부분 갱신 |
|---|---|---|
| FR55 지원 | — | `Dc.setClip` API 2.3.0+, fr55 API에 있음(`fr55.api.debug.xml:8027`) 【SDK】 |
| 이득 조건 | 호출 수·글리프 수에 비례하는 비용 → **확실한 이득** | (a) 펌웨어가 **변경된 행만** MIP로 전송해서 프레임 후 ~115~140ms가 줄어들 때, 또는 (b) 클립 밖 요소를 **아예 다시 그리지 않을** 때만. 클립 밖에 그리기 호출만 해도 문자열 배치·글리프 조회 비용은 남을 수 있다 【미확정】 |
| 안전성 | 안전 | watch-app에서 `onUpdate` 사이에 dc 내용이 보존된다는 보장이 문서에 없다. 시스템 오버레이(알림, 배터리 경고, HOLD DOWN 음악 제어), `onShow`, 화면 그룹 전환 뒤에는 **전체 다시 그리기가 필수**다. 놓치면 잔상이나 깨진 화면이 생긴다 |
| 결론 | **P0/P1에서 즉시 적용** | **P2 실험**. D5 프로브에서 `t_dc + t_post`가 30% 이상 줄 때만 도입. 전체 다시 그리기 트리거: 첫 프레임, `onShow`, phase/화면 그룹/오버레이 변경, 마지막 전체 그리기 후 N초 |

드로우 다이어트 후보(효과는 D3에서 확인): 빈 문자열 `drawText` 생략(`aux`, `line1`, `badge`가 비어 있을 때), 같은 색이 이어지는 `setColor` 통합, 둥근 사각형 → `fillRectangle` 대체 검토, 세트 도트·stepDot 원 11개의 비용 확인.

### 3-6. 마이크로 프로브 (과제 1-④) → §9-2 · §9-3

---

## 4. 과제 2 — `crc16` 250ms CPU 프리징을 < 5ms로

### 4-1. 현황 【실측·코드】

- `S` 21건: `crc_ms` **247~261 (p50 248)**, 저장 블로킹의 **81.5%**.
- 경로: `Scheduler.onFire` → `Dispatcher.onSlot(S_FLUSH)` → `Persistence.step` → `_saveSession` → `SessionStore.seal()` → `crcOf` → `Bytes.crc16(buf, 0, 1232, H_CRC, 2)` (`Persistence.mc:124-129`, `SessionStore.mc:587-593`).
- W1E에서 이미 256칸 표 + 4바이트 언롤 + 분기 제거를 마친 버전이다(`Bytes.mc:39-80`). 바이트당 약 19.5 바이트코드로, **Monkey C 순수 구현의 하한(약 16/바이트)에 거의 닿아 있다.** 순수 Monkey C로는 더 줄일 여지가 거의 없다.
- 이 체크섬은 W1E에서 Watchdog 크래시를 낸 지점이기도 하다. 한 콜백에 약 24,000 바이트코드가 들어가는 구조라 워치독 여유도 작다.

### 4-2. FR55에서 `Toybox.Cryptography.Hash`를 쓸 수 있나? → **쓸 수 있다** 【SDK】

| 확인 항목 | 결과 | 근거 |
|---|---|---|
| fr55 API 3.4.2에 모듈 존재 | ✅ `Cryptography` 모듈 | `Devices/fr55/fr55.api.debug.xml:1886`, 데이터 엔트리 `:3998` |
| `Hash` 클래스 | ✅ | 같은 파일 `:4074`, apiScope `:10022` |
| 알고리즘 상수 | ✅ `HASH_MD5`, `HASH_SHA1`, `HASH_SHA256` | `:3341`, `:2992`, `:1801` |
| 네이티브 구현 여부 | ✅ `Hash.initialize/update/digest`에 `startPc/endPc`가 **없다**(바이트코드 래퍼가 아님). 대조군 `InvalidBlockSizeException.initialize`에는 `startPc="805314848"`가 있다 | `:7058-7072` vs `:7052` |
| 지원 시작 버전 | `@since 3.0.0` ≤ 컴파일 대상 3.4.2 ≤ 실기기 런타임 6.0.4 | 같은 파일 문서 블록 |
| 매니페스트 권한 | **불필요**. SDK 권한 목록에 Cryptography가 없다 | `Sdks/.../bin/projectInfo.xml` `<permission>` 22종 |

**예상 속도 【미확정】**: MD5는 MCU 네이티브로 바이트당 수~수십 사이클이므로 1,232B 계산 자체는 1ms 미만일 것이다. 여기에 VM 경계 호출 3회(`update`, `digest`, 그리고 재사용 시 `initialize` 생략)와 16B `ByteArray` 할당이 더해진다. **목표는 < 5ms**이고, 반드시 M1 프로브로 실측한 뒤 채택한다.

### 4-3. 대안 정량 비교

| 안 | 예상 체크섬 시간 | 무결성 | 위험 / 비고 |
|---|---|---|---|
| **N1. `Cryptography.Hash` MD5 (네이티브)** | **< 5ms (목표, 미실측)** | 128비트 다이제스트 중 16비트를 헤더에 저장 → 무작위 손상 미검출 확률 2⁻¹⁶ (CRC16과 같은 수준). 버스트 오류 보장은 CRC보다 약하지만, magic·len·gen·parity·`_bounds()` 검증이 함께 있다 | 실기기 속도 미실측. 다이제스트 16B 할당 |
| N2. 사용 영역만 CRC (예: 6슬롯·24세트 → 64+16+72+288+48+48 = 536B) | 약 108ms | 같음 | 여전히 100ms+. 검증기가 `nSlots/nSets`를 먼저 믿어야 함 |
| N3. Fletcher-16/Adler-32 (Monkey C) | 바이트당 10~12 바이트코드 → 약 125~150ms | CRC보다 약함 | 이득이 작음 |
| N4. `decodeNumber` 32비트 워드 합산 | 308회 × (네이티브 호출 + 약 10 바이트코드) ≈ 40~80ms (호출 단가 미상) | 약함 | 옵션 Dictionary 필요 → lint L10이 core/ui에서 금지 |
| N5. 증분 체크섬 (모든 setter에서 갱신) | 저장 시 약 0ms | 위치 가중 합 정도 | `Bytes.move/copy/fill`, `insertSet/removeSet`, `adopt` 등 **우회 경로가 많아 누락 버그 위험이 크다** |
| N6. `DEBOUNCE_MS` 1.5 → 2.5~3.0초 | 1회 블로킹은 그대로 | — | 빈도만 줄인다. `MAX_DIRTY_MS = 8000` 강제 저장(§7-4)을 그대로 두면 연타 중 충돌은 막지 못한다 |

**권고: N1 + §8 P0-2(저장 스케줄 개편)**. N2·N3·N5는 채택하지 않는다. N6은 N1 적용 후 실측을 보고 2.0~2.5초 범위에서 결정한다.

### 4-4. N1 설계 (코어 순수성·A/B 무결성 유지)

- **어댑터는 app 계층에 둔다**: `Persistence`(쓰기)와 `Preloader`(검증)가 `Cryptography.Hash`를 소유한다. `Hash` 객체는 부팅 Cold 단계에서 **한 번만** `new Cryptography.Hash({:algorithm => Cryptography.HASH_MD5})`로 만든다. 사전 리터럴이므로 비핫 파일 + `cold-ok` 주석이 필요하다(lint L5, `tools/lint.py:58,73`). `digest()`가 상태를 리셋하므로 객체를 재사용할 수 있다.
- **봉인**: `buf[H_CRC] = buf[H_CRC+1] = 0` → `hash.update(buf)` → `d = hash.digest()` → `put16(H_CRC, d[0] | d[1] << 8)`. 슬라이스를 만들지 않으므로 1.2KB 할당이 없다.
- **검증**: 필드 2바이트 보관 → 0으로 → 해시 → 복원 → 비교. 부팅 이미지 A/B는 지금처럼 **서로 다른 boot stage**에서 검증한다(W1E 원칙 유지).
- **core 순수성**: `source/core/`에는 `Toybox.Cryptography`를 들이지 않는다(lint L9 취지). `SessionStore/ProfileStore`는 "체크섬 필드 위치·0으로 만들기·쓰기"만 노출한다. `Bytes.crc16`은 **구 schema 2 이미지 검증과 단위 테스트 기준 구현**으로만 남긴다.
- **스키마 호환**: 헤더 `schema` 바이트로 구분한다. `SCHEMA 2 = CRC16`, `SCHEMA 3 = MD5-16`. 부팅 때 구 이미지는 CRC16으로 1회 검증하고(Cold), 첫 저장부터 schema 3을 쓴다. gen/parity/A·B 교대 규칙은 그대로다. 구 빌드는 schema 3을 기존 동작대로 `ERR_FUTURE`("새 버전 데이터")로 거부한다(개발 단계에서 수용 가능).
- **폴백**: `Toybox has :Cryptography`가 거짓인 기기에서만 CRC16을 쓴다. FR55는 해당 없음.
- **프로필(216B, CRC 약 43ms 추정)**에도 같은 방식을 적용한다.
- **회귀 테스트 seam**: 무결성 의미(바이트 1개 변조 → 거부, A/B 중 최신 gen 채택)는 기존 `PersistenceCodecTest` seam에서 검증할 수 있다. **속도는 시뮬레이터에 올바른 seam이 없다.** 이것 자체가 발견 사항이므로, 속도 회귀는 §9의 실기기 게이트로만 잠근다.
- **예상 효과**: 저장 블로킹 p50 297 → **약 50~55ms**, max 461 → **약 220ms**(쓰기 튐 214는 남음). 저장 콜백의 워치독 위험도 사실상 사라진다. 【추론, M1로 확정】

---

## 5. 과제 3 — 핫패스에서 `fitTextToArea()`(+50~65ms) 완전 퇴출

### 5-1. 현재 호출 지점 【코드】

| 위치 | 대상 | 빈도 |
|---|---|---|
| `ViewModel.mc:280` | 운동 title (종목명, 휴식 중 "다음 ▶ " 접두) | **작업 화면 입력마다** |
| `ViewModel.mc:403` | line1 `직전 40kg × 10회` | **입력마다** |
| `ViewModel.mc:404` | line2 `11회 추천` / `직전 6회 · 감량 권장` | **입력마다**, 무게가 바뀌면 문자열도 바뀌어 미스 |
| `ViewModel.mc:114,136-138` | 홈 미리보기 + 목록 3줄 | **홈 이동마다 4회** |
| `ViewModel.mc:185,202,228` | PIN/REORDER/요약 | Warm |

`TextCache.fit`은 **적중해도 공짜가 아니다**. `width(y)`를 2번 부르며 각각 `isqrt` Newton 약 12회를 돌고, 최대 24칸을 선형 탐색하며 `String.equals`를 부른다. 적중 1회에 약 5~11ms, 작업 화면 3회면 15~33ms다. 그런데 line1·line2·title은 **바뀌지도 않았는데 입력마다 새로 만들어진다**(`refresh`가 무상태 전체 재구성이기 때문, `ViewModel.mc:84-96, 281-295`). 짧은 문자열을 매번 fit하는 이유는 "변경 시점에만 계산"(문서 주석 `ViewModel.mc:1`)이 실제로는 "입력 시점마다 계산"으로 구현됐기 때문이다.

### 5-2. 설계: 핫패스 `fitTextToArea` = 0회, `TextCache.fit` = 0회

| 분류 | 대상 | 처리 시점 | 방법 |
|---|---|---|---|
| ① 길이가 제한된 템플릿 | line1, line2, badge, header, unit, aux | **fit 안 함** | 원 안 가용 폭은 상수다. 예를 들어 line1 y=128(XTINY): `min(width(128), width(148)) ≈ 172px`, line2 y=147: `≈ 148px`. 이 값을 상수로 둔다. 최악 문자열 폭은 **부팅 Cold 단계에서 1회** 측정한다. 넘치는 템플릿(예: `직전 N회 · 보조 증가 권장`은 한글 9자라 148px를 넘을 수 있음)은 부팅 때 축약형으로 정한다 |
| ② 종목명 title | 슬롯별 2종(일반, "다음 ▶ ") | 세션 시작 PLAN 단계(Cold) 또는 슬롯 전환(Warm) **1회** | `titleBySlot[s]`, `titleNextBySlot[s]` 배열. 비교·탐색 없이 인덱스로 바로 꺼낸다 |
| ③ 홈 루틴명·미리보기 | 루틴 수만큼 × 3가지 폰트/위치 | **부팅 Cold 1회** | 루틴별로 미리 맞춘 문자열 배열 |
| ④ 문자열 재사용 | line1/line2/value | (target, draft) 또는 phase가 바뀔 때만 | `U_STEP`은 badge와 stepDot만 바꾼다 |

예상 효과: 작업 화면 프레임당 **−15~33ms**(적중 비용), 미스가 나던 입력은 **−65ms 안팎**, 홈 이동 −20~44ms(적중)와 미스 0건. lint L3(`fitTextToArea`는 `TextCache`에서만)는 유지한다. `TextCache`는 Cold/Warm 전용 API로 축소한다.

---

## 6. 과제 4 — 버튼 입력 지연(+145ms)의 실체와 즉시 반응 설계

### 6-1. FITPROBE 키 타이밍 【실측】 (시각은 핸들러 실행 시각, 이벤트 발생 시각이 아님)

| 키 | press → behavior | behavior → release | 비고 |
|---|---|---|---|
| START (`KEY_ENTER`, 4) | **+15, +16, +18, +19, +25** (`onSelect`) | +145 ~ +2,372 | **누른 상태에서** select가 도착 → press 시점에 생성됨 |
| UP (`KEY_UP`, 13), 짧게 | +142, +144, +148 (`onPreviousPage`) | +19 ~ +31 | |
| UP, 길게 | `onMenu` **+622**, previous 없음 | — | 홀드 판정이 있으므로 previous는 release 판정 후 생성됨 |
| BACK (`KEY_ESC`, 5), 짧게 | +138 ~ +143 (6건), **+79** (1건) | +19 (빠른 탭) / **+212, +309** (누르고 있는 중에 back 도착) | |
| BACK, 1초+ 홀드 | press만, back·release **영구 미전달** (5건) | — | `InputAdapter.mc:5-6` 주석과 일치 |
| DOWN (`KEY_DOWN`, 8) | **측정 없음** | — | 공백 → P-KEY 프로브 필요 |

### 6-2. 해석: "+145ms"는 OS의 고정 지연이 아니다 【추론-중간】

1. **프로브 자신의 렌더가 섞여 있다.** FITPROBE는 키 이벤트마다 `requestUpdate()`를 부른다(`ProbeApp.mc:93`). press 핸들러(약 15ms) 뒤에 프로브 화면 그리기와 전송(약 120~130ms)이 다음 이벤트 처리를 막는다. 그래서 +138~148ms 군집은 **"프로브 1프레임"의 길이**이고, FITSOLO2의 프레임 후 최소 블록 115ms(§2-3)와 맞아떨어진다.
2. START는 press와 select가 **동시에 생성**되어 렌더 전에 연달아 처리됐다(+15~25ms). 입력이 대기 중인 렌더보다 먼저 처리된다는 근거다.
3. UP은 HOLD UP(`onMenu`, +622ms)이 있으므로 OS가 **release 뒤에야** `onPreviousPage`를 만든다. 지연은 고정 145ms가 아니라 **사용자의 탭 길이**(빠른 탭 약 80~140ms)다.
4. BACK은 release보다 먼저 back이 오는 사례(+139 → release +351, +142 → +451)와 +79 사례가 있다. OS가 release 전에 onBack을 만들기도 한다. 다만 1초 이상 홀드에서는 onBack이 오지 않으므로, 정확한 생성 규칙은 현재 로그로 확정할 수 없다. 【미확정】
5. **FITSOLO2는 BACK/START를 앱 스스로 release까지 미룬다**: `onKeyPressed` → `RawHold.begin`(press 소비) → `onKeyReleased` → `RawHold.release` → `Dispatcher.key` (`InputAdapter.mc:114-131`). 그래서 `U_STEP`에는 탭 길이가 통째로 더해진다. 이것은 OS가 아니라 앱 설계의 비용이다.

### 6-3. 키별 현실적 최적안

공통 원칙: **press(`onKeyPressed`) 시점에 처리하고 `false`를 반환한다.** `true` 반환이 behavior를 억제하는지는 확인되지 않았으므로 의존하지 않는다. 뒤따르는 `onPreviousPage/onNextPage/onBack`은 키별 "이미 처리됨" 플래그로 무시한다. 낙관적(즉시) 실행은 **되돌리기가 순수한 UI·draft 조작**에만 쓴다.

| 키 | 권고 | 롤백 | 트레이드오프 | 절감 |
|---|---|---|---|---|
| `KEY_DOWN` | **press 즉시** 무게/횟수 −1 (목록이면 +1 이동) | 없음. HOLD DOWN은 OS 음악 제어라 앱이 관여할 수 없다. 오조작 −1은 사용자가 UP으로 복구 | HOLD DOWN 진입 시 −1이 남을 수 있음(무해) | 탭 길이 80~140ms |
| `KEY_UP` | **press 즉시** +1 | 약 622ms 뒤 `onMenu`가 오면 **직전 낙관적 +1을 되돌리고** 메뉴를 연다(이전 draft 값 1개 보관) | HOLD UP으로 메뉴를 열 때 +1이 약 0.6초 보였다가 사라짐 → UX 확인 필요 | 80~140ms |
| `KEY_ESC` (BACK) | **press 즉시** `U_STEP`(stepIdx+1) / 작업 화면은 `U_FIELD` 토글 | `RawHold` 550ms 임계에서 HOLD_BACK이 성립하면 stepIdx−1(또는 토글 복원) 후 `U_REORDER` | 순수 UI 플래그라 롤백이 완전하다. 1초 이상 홀드 시 release가 오지 않는 문제는 기존 RawHold 규칙을 그대로 쓴다 | 80~140ms |
| `KEY_ENTER` (START) | **당분간 release 유지** (`A_ENTER_SET`/`A_COMPLETE_SET`은 phase 전환·이벤트·저장을 동반해 롤백이 위험) | — | 대안: 「운동 종료」는 이미 HOLD UP 메뉴에 항상 있다(`UiState.mc:137`). HOLD START 바인딩을 없애면 `onSelect`가 press 시점(+15ms)에 오므로 즉시 반응이 가능하다. **UX 결정 사항**(AGENTS.md: UI/UX는 별도 논의) | 결정 시 80~140ms |

### 6-4. 확인 프로브 P-KEY (§9-3)

키 이벤트마다 그리지 않는 로그 전용 키 프로브(화면 고정)로 다음을 확인한다: 4개 키 × (짧게/0.4초/0.7초/1.2초) 각각의 press/behavior/release 순서와 간격, `onKeyPressed`가 `true`를 반환하면 behavior가 억제되는지, `KEY_DOWN`의 실제 순서.

---

## 7. 과제 5 — 1,000~2,062ms 연타 기아와 `Perf.drain()` I/O 간섭

### 7-1. 메커니즘

1. `inputBegin`은 아직 그려지지 않은 입력이 있으면 시작 시각을 덮어쓰지 않는다 → `I` = 첫 입력 → 첫 프레임 (`Perf.mc:50-55`).
2. VM은 대기 중인 입력을 대기 중인 `onUpdate`보다 먼저 처리한다(§3-4).
3. 입력 1회마다 핸들러 + **`refresh` 전체 재구성** + **Timer 재무장 1~3회** 비용 L이 든다(`Dispatcher.mc:111,128`, `Scheduler.mc:141-142`). L이 연타 간격과 비슷하면 큐가 비지 않는다.
4. 저장 타이머가 그 사이에 끼면 +300ms(체크섬+쓰기)에 profile 빌드는 drain println이 더해진다.

### 7-2. 사례 ① `I = 2,062ms` (run2.BAK 186행) 타임라인 【실측 + 역산】

| 시각 (getTimer ms) | 사건 | 근거 |
|---|---|---|
| 62,919,245 | 직전 프레임 끝 (`I = 792`, 이미 연쇄 중) | BAK 183 |
| ≈62,919,026 | 그 연쇄의 마지막 입력이 `markDirty` → 1,500ms 뒤로 저장 예약 | 역산: 62,920,526 − 1,500 |
| 62,920,526 | 저장 시작: `seal()` = CRC **251ms** | `S,62920824,2,1232,47,251` |
| 62,920,777 → 62,920,824 | `Storage.setValue` **47ms** | 같음 |
| 62,920,835 | `Perf.mem(3)` → 같은 콜백에서 `Perf.drain()` println 약 5줄 | BAK 185, `Dispatcher.mc:155-156` |
| **62,920,989** | 첫 UP/DOWN 입력이 처리되기 시작 (`inputBegin`) | 186행 역산 (쓰기 끝 후 +165ms) |
| 62,920,989 → 62,923,051 | **프레임 0회**. 연쇄 입력마다 `refresh` + Timer 재무장. 사용자 연타가 계속 큐를 채움 | `frameEnd` 부재 |
| 62,923,051 | 마침내 프레임 (`I = 2,062`) | 186행 |
| 62,924,327 | 다음 저장 (마지막 입력 + 1.5초) | `S,62924621,1,1232,47,247` |

**사용자 체감**: 이 입력을 실제로 누른 때는 저장·drain 도중(≈62,920,5xx~62,920,9xx)으로 보인다. 따라서 첫 누름부터 첫 화면까지 **약 2.1~2.5초** 동안 화면이 정지했다. `I`에 안 잡힌 큐 대기가 최대 약 0.46초 더 있다.

### 7-3. 사례 ② `U_STEP I = 1,517ms` (run2.TXT 57행)

| 입력 시작 | 프레임 끝 | I | 앞 프레임 끝과의 간격 |
|---:|---:|---:|---:|
| 63,072,462 | 63,072,730 | 268 | — |
| 63,072,871 | 63,073,561 | 690 | 141 |
| 63,073,702 | 63,074,215 | 513 | 141 |
| **63,074,456** | **63,075,973** | **1,517** | 241 |
| 63,076,096 | 63,076,753 | 657 | 123 |
| 63,077,302 | 63,077,570 | 268 | — |

앞뒤 저장(63,051,472 / 63,079,805) 사이라 **저장이 끼지 않은 순수 BACK 연타 기아**다. BACK 1탭마다 ① press: `Keymap.current(HOLD_BACK)` 전체 평가 + `Scheduler.set(S_HOLD)`(Timer 재무장) ② release: `Scheduler.clear(S_HOLD)`(Timer 재무장) + `U_STEP` + `markDirty`(Timer 재무장) + `refresh` 전체가 돈다. **탭 1회에 Timer 재무장 3회**다. 다음 입력 시작이 항상 앞 프레임 끝 +123~241ms인 것은 프레임 후 전송 블록(§2-3)과 맞는다. 마지막 입력 후 1.5초에 저장(63,079,508 시작)이 정확히 이어진다.

### 7-4. 사례 ③ `I = 1,292ms` — 연타 중 **강제 저장** (run2.TXT 21행)

- 직전 저장(62,975,484) 뒤 첫 입력이 62,976,777에 시작 → `_firstDirty ≈ 62,976,79x`.
- 이후 사용자가 약 8초 동안 쉬지 않고 조작 → `markDirty`의 지연 계산 `clamp(MAX_DIRTY_MS − (now − _firstDirty), 0, 1500)`(`Persistence.mc:60`)이 **62,984,7xx 부근에서 0~70ms로 줄어든다.**
- `onSlot` 가드(`Dispatcher.mc:144-148`)는 "프레임 요청 후 100ms 이내"일 때만 미룬다. 연쇄 첫 요청 뒤 약 280ms가 지나 있었으므로 **가드를 통과**했다.
- 결과: 62,984,698에 시작한 입력 창 **한가운데** 62,985,183~62,985,478에 저장(CRC 247 + 쓰기 48)이 실행 → `I = 1,292`. 【실측 + 코드 역산 일치】

### 7-5. `Perf.drain()` I/O 간섭 (profile 빌드 한정)

- `S_FLUSH`·`S_TASK` 콜백 끝에서 링버퍼 전체를 `System.println`으로 쏟는다(`Dispatcher.mc:155-161`). 실기기에서는 플래시 파일 쓰기다.
- 쓰기 종료 → 다음 입력 시작 간격 **84~195ms** (n=7). drain이 저장 블로킹을 30~60% 더 늘리고, 저장 직후 입력의 큐 대기를 키운다.
- 출시 빌드는 빈 스텁(`source-perf/release/Perf.mc`)이라 영향이 없다. 하지만 **profile 측정값이 출시 체감보다 나쁘게 오염된다.** drain은 `onHide/onStop` 전용으로 바꾸고, 세션 중에는 링이 거의 찼을 때 장시간 유휴(≥3초)에 1~2줄씩만 내보낸다.

### 7-6. 연쇄 비용 분해 (참고)

연쇄 사례 `I`를 `평시 I + k × L_extra`(k = 추가 입력 수)로 맞춰 보면, 추가 입력 1회당 약 **160~250ms**가 든다(A_ADJ 최적 L=162, RMS 35ms / L=245, RMS 42ms; U_STEP 최적 L=208, RMS 23ms). 적합도가 낮아 "연타 간격이 우연히 그 정도였다"는 해석도 배제할 수 없다. 그래서 **`n_keys` 필드가 필수**다(§9-2). 이 범위가 맞다면 입력 1회의 **그리지 않는** 비용이 `I`의 50~78%라는 뜻이고, H1을 지지한다.

### 7-7. 재발 방지책 → §8 P0-2, P0-3, P0-5

---

## 8. 단계별 대수술 설계 (브리프 출력 ②)

**설계 원칙**: *입력 = O(1) 상태 변경 + dirty 비트*, *계산은 프레임당 1회*, *비싼 것은 Cold 단계로*, *저장은 유휴일 때만*, *측정 없는 채택 금지.*

### P0 — 즉시 (변경 범위·위험 낮음~중간, 확신 높음)

| ID | 처방 | 대상 코드 | 기대 효과 |
|---|---|---|---|
| **P0-1** | 체크섬을 네이티브 `Cryptography.Hash` MD5-16으로 교체 + schema 3 (§4-4) | `Persistence.mc:116-128,147-149`, `Preloader` 검증 stage, `SessionStore/ProfileStore`의 체크섬 필드 API | 저장 블로킹 297 → **약 50~55ms**(p50), 461 → 약 220ms(max). 워치독 위험 제거 |
| **P0-2** | **저장 유휴 게이팅**: ① `MAX_DIRTY_MS` 강제 저장 폐지 → "마지막 입력 후 ≥ DEBOUNCE 유휴"에서만 저장. 상한은 30초로 두되 그때도 ≥600ms 유휴를 기다림 ② `onSlot` 가드를 "프레임 요청 후 100ms"에서 **"마지막 입력 후 600ms 이내면 연기"**로 변경 ③ 입력마다 `Scheduler.set` 재무장 금지: `lastInputAt`만 기록하고, 저장 타이머가 깨어났을 때 남은 유휴 시간만큼 **스스로 재무장** ④ `U_STEP`/`U_FIELD` 같은 **UI 플래그만 바뀐 경우 저장을 예약하지 않는다**(다음 실제 저장이나 숨김 때 함께 기록) ⑤ 세트 완료(`A_COMPLETE_SET`) 직후 휴식 시작 같은 **자연스러운 멈춤**에서 우선 저장 | `Persistence.mc:5-6,50-66`, `Dispatcher.mc:111,144-148`, `UiState.mc:240` | 연타 중 저장 0건(1,292 유형 제거). 입력당 Timer 재무장 1~2회 제거. U_STEP 반복의 300ms 저장 멈춤 제거 |
| **P0-3** | **Lazy ViewModel**: `Dispatcher._render`는 `ViewModel.invalidate(m)` + `requestUpdate()`만 한다. `MainView.onUpdate` 시작에서 누적 마스크로 `refresh` **1회** | `Dispatcher.mc:127-134`, `MainView.mc:10-16`, `ViewModel.mc:78` | 연쇄 입력 1회 비용이 수 ms로 → **연타 기아 제거**. 2,062 → **≤ 400ms**(평시 `I` + 프레임 중 입력 수 × 수 ms). 단일 입력 `I`는 거의 그대로 |
| **P0-4** | 핫패스 텍스트 측정 0회 (§5-2) | `ViewModel.mc:114,136-138,280,403-404`, `TextCache.mc` | 작업 화면 −15~33ms/프레임, 미스 −65ms, 홈 −20~44ms |
| **P0-5** | `Perf.drain()`을 타이머 경로에서 빼기(`onHide/onStop` + 장시간 유휴 1~2줄) | `Dispatcher.mc:155-161`, `source-perf/profile/Perf.mc` | profile 측정 오염 제거(저장 직후 84~195ms) |

### P1 — 구조 개편 (프로브 결과로 범위 확정)

| ID | 처방 | 기대 효과 |
|---|---|---|
| **P1-1** | press 시점 반응: UP/DOWN/BACK을 `onKeyPressed`에서 처리하고 behavior는 무시, HOLD 성립 시 롤백(§6-3) | 탭 대기 **−80~140ms** |
| **P1-2** | **target별 캐시(Warm, 타깃 변경 시 1회)**: 현재 종목의 합법 중량 사다리 배열 `ladder[]`, 앵커(ref), Epley 횟수표(`ladder` 인덱스 → 추천 횟수), value/line 문자열을 미리 만든다 → `A_ADJ_WEIGHT` = `idx ± 1` + 배열 조회. `WeightModel`/`DualAnchor` 호출 0회 | `A_ADJ` 로직 51.5ms → 수 ms. 핸들러+VM = **약 5~20ms** |
| **P1-3** | 드로우 다이어트: 빈 문자열 `drawText` 생략, `setColor` 통합, 둥근 사각형·원 비용 확인 후 대체(D3 결과 기준) | `t_dc` 약 −10~40% (미확정) |
| **P1-4** | 핫패스 접근자 체인 평탄화: `phase()`, `target()`, `targetEx()`, `usesWeight()` 결과를 프레임·입력 단위로 로컬에 캐시(phase/target 변경 시에만 무효화) | 호출 수백 회 → 수십 회 (H1 비중만큼) |

### P2 — 실험 (효과가 확인될 때만)

| ID | 처방 | 채택 조건 |
|---|---|---|
| P2-1 | `setClip` 부분 갱신 + 전체 다시 그리기 트리거 규칙(§3-5) | D5에서 `t_dc + t_post` −30% 이상, 오버레이 복귀 잔상 0 |
| P2-2 | 값 밴드(208×48 ≈ 5KB, 4bpp) `BufferedBitmap` 캐시 | 메모리 여유(현재 약 31KB) 안에서 D-프로브 이득 확인 |
| P2-3 | START press 반응 (HOLD START 바인딩 정리 시) | UX 결정 |

### 단계별 예상 지연 (모든 P0/P1 값은 【추론】, §9 게이트로 확정)

| 시나리오 | 현재 `I` 【실측】 | 현재 체감 【추론】 | P0 후 `I` | P1 후 `I` | P1 후 체감 |
|---|---:|---:|---:|---:|---:|
| 단일 UP/DOWN 무게 조정 | 320 (p50) | 0.52~0.60s | 270~300 | 80~170 | **0.20~0.31s** |
| 단일 BACK 단위 순환 | 268.5 | 0.48~0.55s | 230~255 | 75~160 | **0.19~0.30s** |
| 홈 이동 | 137 (적중) / 201~276 (미스) | 0.33~0.42s | 95~117 / 미스 0건 | 70~110 | 0.19~0.25s |
| 10연타 버스트 최악 | **2,062** | 2.1~2.5s | **≤ 400** | ≤ 250 | ≤ 0.4s |
| 저장 블로킹 | 297 / 461 | 버스트 중 발생 가능 | **≈50~55 / ≈220**, 버스트 중 0건 | 같음 | — |

체감 = 탭 대기(80~140, P1에서 0) + `I` + 프레임 후 전송(115~140). **전송 약 0.12초는 하드웨어 하한으로 추정**되며, P2-1이 성공해야만 줄어든다.

> 기존 `docs/08 §8`의 Hot 게이트(`I` p95 ≤ 60ms, max ≤ 120ms)는 FR55 그리기 하한을 모른 채 정한 값이다. D2 프로브에서 `t_dc` 하한이 70ms를 넘으면 지킬 수 없다. **프로브 후 재설정**을 제안한다: 소프트웨어가 통제하는 `t_logic + t_vm ≤ 20ms`(p95)와 `I ≤ t_dc 하한 + 30ms`로 나눈다.

---

## 9. 실기기 검증 지표 (브리프 출력 ③)

### 9-1. 피드백 루프 (diagnosing-bugs Phase 1)

- **에이전트 단독 루프는 만들 수 없다.** 병목은 실기기 FR55에서만 재현되고(시뮬레이터 SSD·호스트 CPU), `/Volumes/GARMIN` 접근과 버튼 조작은 사람이 해야 한다.
- 지금 쓸 수 있는 결정적 루프는 **수집된 로그 재생**뿐이다(부록 A의 계산식, 같은 입력이면 같은 표가 나온다).
- **HITL 루프 (1회 약 10분)**: ① `./tools/build.sh profile` ② 사용자가 백업과 확인을 거쳐 설치(`FITSOLO.PRG` v0.1 비접촉, 기존 데이터 덮어쓰기 금지) ③ 로그 파일 생성 ④ §9-4 탭 스크립트 수행 ⑤ 로그 회수 → 파서 → §9-5 게이트 판정.

### 9-2. FITSOLO2P 계측 확장 — `I2` 레코드

| 필드 | 시작 → 끝 | 측정 위치 |
|---|---|---|
| `t_pre` | 키 핸들러 진입 → `inputBegin` | `InputAdapter` 각 핸들러 첫 줄 → `Dispatcher.mc:78` |
| `t_logic` | `inputBegin` → `_render` 진입 | `Dispatcher.mc:78` → `:127` |
| `t_vm` | `ViewModel.refresh` 실행 시간(입력 중 합계) | `Dispatcher.mc:128` 전후 (P0-3 후에는 `onUpdate` 안) |
| `t_wait_draw` | 첫 `requestUpdate` → `onUpdate` 진입 | `Dispatcher.mc:132` → `MainView.mc:10` |
| `t_dc` | `onUpdate` 진입 → 끝 | `MainView.mc:10` → `:15` |
| `t_post` | `frameEnd` → 다음 핸들러 진입 (연쇄일 때만 의미 있음) | `MainView.mc:15` → 다음 `InputAdapter` |
| `n_keys` | 대기 중 `Dispatcher.key` 호출 수 | `Dispatcher.key` |
| `n_refresh` | 대기 중 `refresh` 호출 수 | `ViewModel.refresh` |
| `t_slot` | 대기 중 실행된 타이머 콜백 합계 | `Scheduler.onFire` |
| `fit_miss` | 대기 중 `fitTextToArea` 호출 수 | `TextCache.fit` 미스 분기 |

- 형식 예: `I2,t_end,action,total,pre,logic,vm,wait,dc,nkeys,nref,slot,fitmiss` (u16 × 11 + 헤더, 레코드 약 30B, 링 48~64개 = 약 1.5~2KB, 여유 31KB 안).
- 저장은 `S` 레코드 그대로 두되 체크섬 종류(crc16/md5)를 남긴다.

### 9-3. 10초 DrawProbe·마이크로 프로브 스위트 (별도 App ID의 `harness/probe` 확장)

**D-모드** (각 2초, `onUpdate` 끝에서 다시 `requestUpdate` → 연속 프레임. 프레임별 `t_dc`와 시작 간 주기를 기록, `t_post = 주기 − t_dc`):

| 모드 | 내용 | 판정하는 것 |
|---|---|---|
| D0 | 검은 화면 `clear`만 | 전송 하한, H3(양자화) |
| D1 | 흰 화면 `clear`만 | 반전 배경 비용 |
| D2 | 작업 PREP 레이아웃, 정적 한글 문자열 | H2(그리기 비중) |
| D3 | D2 − 원·둥근 사각형·빈 `drawText` | 드로우 다이어트 이득 |
| D4 | D2를 같은 글자 수의 ASCII로 | 한글 글리프 비용 |
| D5 | 첫 프레임 전체 + 이후 `setClip(0,62,208,48)` 값 밴드만 | P2-1 이득 |
| D6 | 홈 레이아웃, 정적 문자열 | HOME 그리기 비중 |

**M-모드** (반복 루프를 `getTimer`로 측정):

| 모드 | 내용 | 판정하는 것 |
|---|---|---|
| M1 | `Hash` MD5 `update+digest` 1,232B × 20 | P0-1 채택(< 5ms) |
| M2 | `Bytes.crc16` 1,232B × 1 | 기준선(≈248) 재확인 |
| M3 | `fitTextToArea` 짧은/긴 한글 × 5 | 미스 단가 |
| M4 | 빈 모듈 함수 × 1,000, 4단 접근자 체인 × 1,000 | **호출 단가** (H1 크기) |
| M5 | `println` × 10 | 줄당 I/O |
| M6 | `Timer.stop+start` × 20 | H5 |
| M7 | `"직전 " + num + "kg × " + r + "회"` × 100 | 문자열 할당 단가(H4) |
| M8 | XOR·증가 단순 루프 1,000회 | 바이트코드 환율 교차 검증(≈10µs) |

**P-KEY**: 그리지 않는 로그 전용 키 프로브(§6-4). `KEY_DOWN` 포함.

### 9-4. 실기기 입력 시나리오 (사용자 수행, 약 3분)

| ID | 동작 | 보는 지표 |
|---|---|---|
| T1 | PREP에서 UP 20회 (1초에 1회) | 평시 `I`, 분해 필드 |
| T2 | UP 10연타 최대 속도 × 3세트 (세트 사이 3초) | `I_max`, `n_keys`, 버스트당 프레임 수 |
| T3 | BACK 1초 간격 10회 + 10연타 1세트 | `U_STEP` 평시·버스트, Timer 재무장 |
| T4 | UP 1회 → 1.6초 대기 → UP 1회 (×10) | 저장 직후 입력, 저장 블로킹 |
| T5 | 홈 UP/DOWN 20회 (처음 한 바퀴 포함) | 적중/미스, `fit_miss` |
| T6 | 8초 이상 연속 조작 1회 | 강제 저장 재발 여부 |

### 9-5. 합격 게이트

**P0 게이트** (입력 ≥ 200회, T1~T6 전부, 실행 ≥ 2회 — 두 번 다 통과해야 함):

- [ ] 버스트 `I_max` ≤ **450ms**, 10연타당 프레임 ≥ 3 (`n_keys` ≤ 4/프레임)
- [ ] `S.crc_ms` ≤ **5ms** (p95), 저장 블로킹(io+체크섬) p50 ≤ **60ms**
- [ ] `I` 창과 저장 창이 겹친 사례 **0건** (부록 A-3 식)
- [ ] 핫패스 `fit_miss` = 0, `E` 레코드·`lost` = 0
- [ ] 메모리 피크 ≤ 현재(96.1KB), test 빌드 < 130KB 유지
- [ ] 무결성: 바이트 변조 이미지 거부, 구 schema 2 이미지 정상 복원 (단위 테스트 + 실기기 1회)

**P1 게이트**:

- [ ] Hot 액션 `t_logic + t_vm` ≤ **20ms** (p95)
- [ ] `I` p50 ≤ D2의 `t_dc` 하한 + 20ms, p95 ≤ 하한 + 40ms
- [ ] UP/DOWN/BACK의 작업이 `onKeyPressed` 핸들러에서 시작(`t_pre` ≈ 0)하고, 롤백 시나리오(HOLD UP, HOLD BACK) 정상
- [ ] 체감 대리 지표: press 핸들러 진입 → `frameEnd` p95 ≤ **250ms** (+ D0 전송 하한)

### 9-6. 기존 로그에 대한 benchmark-checklist 7문항 점검

| # | 질문 | 판정 |
|---|---|---|
| 1 | 무엇이 한계인가 | 저장 = Monkey C CRC(81.5%) 【실측】. 연타 = 입력 우선 처리 + 입력당 고비용 【추론-중간】. **단일 프레임의 핸들러 대 그리기 비율은 미확정** → `I2` 필요 |
| 2 | 튜닝된 설정인가 | profile = `-r -O 3z`(출시와 같은 최적화) + Perf 링. 단 **drain println이 저장 콜백에 포함**되어 저장 직후 구간은 출시보다 나쁘게 오염됨 |
| 3 | 한계를 넘었나 | CRC 1,230B/248ms ≈ 5KB/s, 약 10만 바이트코드/초. 같은 환율의 `Bytes.fill` 예측(178ms)이 `A_START`(230~267)와 맞음 → 실제 일을 쟀다. 쓰기 1,232B/49ms ≈ 25KB/s, 4KB/67ms ≈ 61KB/s → 저전력 플래시+FS 범위 안 |
| 4 | 오류가 있었나 | `E` 레코드 0, `lost` 0. 단 `I`는 화면 변화가 있을 때만 기록(`Perf.inputCancel`, `Dispatcher.mc:83`) → 무변화 입력(최대 중량에서 UP 등)은 표에서 빠짐 |
| 5 | 재현되나 | 평시 값은 재현성 높음(HOME 적중 135~138 n=8, U_STEP 268~271 n=9, CRC 247~261 n=21). 기아는 연타 패턴에 의존 → 스크립트 T2/T3/T6로 고정 |
| 6 | 중요한가 | `I`는 체감 경로의 일부(탭·큐·전송 제외). CRC는 저장의 81.5%지만, 저장이 입력 경로를 막는 것은 충돌할 때뿐 → 영향은 충돌 빈도 × 300ms. P0-2가 충돌 자체를 없앤다 |
| 7 | 일이 실제로 일어났나 | `S` bytes=1,232, 키 1↔2 교대(A/B) → 실제 쓰기 발생. `I`는 `frameEnd`에서만 기록 → 실제 그리기 발생. 단 `n_keys` 미기록으로 연쇄 입력 수는 알 수 없음 → **판정: 저장 병목은 확정, 단일 프레임 분해는 미확정(inconclusive)** |

---

## 10. 하지 말 것 · 리스크 · 미확정 목록

**하지 말 것**

- 시뮬레이터 수치로 속도 합격을 선언하지 않는다.
- 입력 핸들러에서 `Storage.*`, `fitTextToArea`, `new Timer`, 사전 리터럴, 1KB 이상 루프를 쓰지 않는다. **FR55에서 1,232바이트 루프 1회 ≈ 0.18~0.25초**다.
- 입력마다 `Scheduler.set/clear`(Timer 재무장)를 하지 않는다.
- 전체 다시 그리기 트리거 없이 `setClip` 부분 갱신을 도입하지 않는다.
- START 낙관적 실행은 UX 결정 전에 하지 않는다.
- v0.1 안티패턴(21컬럼 엔진, 동기 저장, 50ms 상시 타이머)을 되살리지 않는다.

**리스크**

- `Cryptography.Hash`의 실기기 속도·메모리 미실측(M1로 확인). MD5 16비트 절단은 CRC16 대비 버스트 오류 보장이 없음(다른 검증과 A/B로 보완).
- 낙관적 UP +1 → HOLD UP 롤백 시 0.6초 깜빡임(UX 확인).
- P0-3으로 `refresh`가 `onUpdate` 안으로 들어가면 그리기 콜백의 워치독 예산을 함께 쓴다 → P1-2(캐시)로 `t_vm`을 줄여야 여유가 생긴다.
- 저장 유휴 게이팅으로 저장 간격이 늘어남 → `onHide/onStop` flush(`Persistence.mc:285-300`)가 마지막 안전망이다. 배터리 방전 같은 강제 종료 시 최대 손실 구간은 P0-2의 상한(30초)으로 제한된다.

**미확정 (프로브로 확정할 것)**

1. 단일 프레임의 핸들러/VM 대 그리기 비율 (H1 vs H2) → `I2`, D2/D3
2. 프레임 후 전송 블록의 실체와 크기, 부분 갱신으로 줄어드는지 → D0/D5
3. 함수 호출·Timer 재무장·문자열 할당 단가 → M4/M6/M7
4. `KEY_DOWN` 순서, `onKeyPressed`가 `true`를 반환할 때 behavior 억제 여부, BACK의 onBack 생성 규칙 → P-KEY
5. MD5 1,232B 실기기 시간 → M1

---

## 11. 작성 중 관찰된 동시 변경 (11:34~11:37)과 이 설계의 대응

정밀 리뷰가 아니라 이 문서의 P0와 대조한 기록이다. 모든 항목은 §9 실기기 게이트를 통과하기 전까지 "합격"이 아니다.

| 관찰된 변경 (현재 소스) | 대응 항목 | 남은 차이 / 확인할 점 |
|---|---|---|
| `Persistence.initHash()`: `Cryptography.Hash` **SHA-256** 1회 생성 + "abc" 벡터 자가검증, 실패 시 schema 2 CRC-16 폴백, `SessionStore.hasher` 주입 | P0-1 | 이 문서는 MD5를 권했다(16비트만 쓰므로 가장 싼 네이티브 해시면 충분). SHA-256도 네이티브지만 연산량이 MD5의 수 배다 → **M1 프로브를 SHA-256으로 측정**해서 < 5ms를 확인한다 |
| `DEBOUNCE_MS = 2500` | P0-2 / N6 | — |
| `Dispatcher.prepareFrame()`: `onUpdate` 진입 시 누적 마스크로 `refresh` 1회, `_render`는 비트 누적 + `requestUpdate` 1회 | P0-3 | 단일 입력 `I`가 아니라 **버스트 `I_max`와 `n_keys`**로 효과를 판정한다(T2·T3) |
| `_saveYield()`: 마지막 입력 후 `QUIET_MS = 1000` 양보 | P0-2 ① ② | **`MAX_DIRTY_MS = 8000` 상한에 걸리면 즉시 저장**("8초 상한은 즉시")한다 → 8초 넘게 연속 조작하면 §7-4(1,292ms) 유형의 연타 중 저장이 여전히 가능하다(T6로 확인) |
| `Persistence.markDirty()`는 여전히 입력마다 `Scheduler.set` | P0-2 ③ 미적용 | 입력당 Timer 재무장(H5)이 남아 있다 → M6 결과로 필요성을 판정한다 |
| `S_FLUSH`·`S_TASK` 경로에서 `Perf.drain()` 제거 | P0-5 | — |
| `TextCache.calls` 카운터 추가 | P0-4 검증 수단 | 핫패스 0회 계약을 실기기 `fit_miss`/호출 수 필드로도 기록할 것 |

---

## 부록 A. 로그 → 표 재현 계산식

1. **병합**: `run2.BAK`의 앞 143줄 == `run1.TXT` 확인 → `BAK + TXT` 순서로 이어 붙임(겹침 없음).
2. **입력 창**: `begin = t_end − ms`. 연쇄 판정은 앞 `I`의 `t_end`와 다음 `begin`의 간격으로 한다.
3. **저장 창**: `[t_S − io_ms − crc_ms, t_S]`. `I` 창과 겹치면 "버스트 중 저장"(현재 1건: 62,985,183~62,985,478 ⊂ 1,292ms 창).
4. **프레임 후 블록**: 저장이 끼지 않은 연쇄에서 `begin_next − t_end_prev` → 11건, 최소 115.
5. **fit 미스 단가**: 홈 `I` − 홈 적중 최빈값(137).
6. **강제 저장 역산**: 직전 저장 이후 첫 `begin` + 8,000ms와 다음 저장 시작 시각을 비교.
7. **연쇄 적합**: `I − I_평시 = k × L` (k ≥ 1 정수), L을 150~320ms에서 훑어 RMS 최소값을 찾는다.

이 문서 작성에 쓴 일회성 파서는 세션 스크래치 경로(`/private/tmp/claude-501/s/665194362358/scratchpad/latency/`)에 있으며 저장소에는 넣지 않았다. 정식 도구가 필요하면 `tools/perflog.py`에 `I2`, 저장 창 겹침, 연쇄 분해를 추가하는 별도 작업으로 진행한다.
