# 10. FITLOG Solo v2 — Phase 1 통합 구현 계약서 (v2.4 PM 최종 통합본)

> **문서 지위**: **Phase 1 구현 계약 및 M3 실기기 기준선**
> **통합 원본**: `docs/06-V2-PRODUCT-DIRECTION.md` (v2.4) + `docs/07-V2-UX-INTERACTION-SPEC.md` (v2.4) + `docs/08-V2-ARCHITECTURE.md` (v1.1) + `docs/09-V2-ARCH-REVIEW.md` (Codex P0 감사 6건)  
> **PM 감사 반영 규칙**: UX(v2.4)의 모든 사용자 경험 결정과 Codex P0(09)의 모든 FR55/안전성 보장을 하나의 충돌 없는 계약으로 통합했다. `06`~`09` 사이에 충돌이 보이면 **무조건 이 문서(`docs/10`)가 우선**한다.

---

## 1. v2.4 핵심 UX 모델 & 상태 머신 동결

### 1-1. 3세션 구조 (0.2초 시각 구분 · Zero-Conflict)
1. **① 운동 전 무게 준비 (`PH_PREP` / `SCR_PREP`, 다크 `#000000`, 0Hz)**:
   - `HOME → START → PH_PREPARING (로딩, 입력 소비) → SYS_READY → PH_PREP` (시간 종목이면 `PH_TIMED_PREP`).
   - 기구 앞에서 1세트 무게·단위·웜업을 먼저 세팅. 상단 노랑 필 **`중량 선택`** (웜업 시 자홍 **`웜업`**), 중앙 초대형 청록 중량, 하단 2줄 **`직전 40kg × 10회` / `11회 추천`**.
   - `START` → ② 세트 기록(`PH_IN_SET`).
2. **② 세트 기록 (`PH_IN_SET` / `SCR_WORK`, 화이트 반전 `#FFFFFF`, 0Hz)**:
   - 다크 준비/휴식 화면과 0.2초 만에 구분되는 **순백 배경 + 검정 텍스트 + 상단 `기록` + 세트 도트 `● ● ○`** (웜업 시 `웜업 기록`).
   - 기본: `UP/DOWN` = 방금 수행한 **횟수 ±1** (`0..99`), `START` = 세트 완료(남은 세트 있으면 `PH_REST_RUNNING`, **마지막 세트 수동 완료 시 `PH_ALL_DONE` 무진동**).
   - 짧은 `BACK` = 1클릭 **`[케틀벨]`(무게 수정) ↔ `[↕회]`(횟수 복귀)** 전환. 기록 화면 무게 수정은 **`ARG_MIN_STEP` 강제(항상 기구 최소 단위 고정)**! 무게 수정 상태에서 `BACK` 복귀 없이 바로 `START` 완료 가능.
3. **③ 휴식 · 무게 준비 (`PH_REST_RUNNING` / `PH_REST_OVERTIME` / `PH_REST_OVERTIME_SLEEP`, 다크 `#000000`)**:
   - ①번과 쌍둥이 UI + 상단 대형 타이머. **0초 전후로 모든 버튼 의미가 100% 불변** (`+15초` 수동 연장 폐기!).
   - `PH_REST_RUNNING` (1Hz): 상단 노랑 카운트다운(`02:18`) + 외곽 아크.
   - `00:00` 도달 → **`PH_REST_OVERTIME` (1Hz)**: 여유 타이머 5회 진동(`600ms ON / 500ms OFF`, `VibeProfile(100, 600)` × 5회, `PERIOD_MS = 1100`) + 상단 **`+00:01`…** 카운트업.
   - `+15분(900초)` 미조작 → **`PH_REST_OVERTIME_SLEEP` (0Hz 절전)**: 상단 **`+15:00+`** 고정, 타이머 완전 정지.
   - 전 휴식 상태 공통: `UP/DOWN`=다음 세트 중량(시간: 초), 짧은 `BACK`=기구별 **3단 단위 순환(`●○○`)**, `START`=즉시 다음 세트 기록(`PH_IN_SET`, 다음이 시간 종목이면 `PH_TIMED_PREP`).
4. **시간 운동 4상태 (`PH_TIMED_PREP → PH_TIMED_RUNNING ↔ PH_TIMED_PAUSED → PH_TIMED_DONE`)**:
   - `PH_TIMED_PREP` (0Hz): `UP/DOWN` 목표 초 조절, 짧은 `BACK` = **`5초 → 10초 → 1초`**(`●○○`) 단위 순환, `START` = 시작(`PH_TIMED_RUNNING`, 1Hz).
   - `PH_TIMED_RUNNING` (1Hz): `START` = 일시정지(`PH_TIMED_PAUSED`, 0Hz), 짧은 `BACK` = 무시(오종료 방지), `HOLD UP` = 일시정지 후 설정 메뉴.
   - `PH_TIMED_PAUSED` (0Hz): `UP/DOWN` = 보정(`timedCorrectionSec`, 경과/남은 시간과 분리 보관), `START` = 재개, 짧은 `BACK` = 버틴 시간으로 조기 완료 → 휴식(마지막이면 요약).
   - `0초` 완주 → **`PH_TIMED_DONE` (0Hz, 차분 2회 진동 `500ms / 900ms`)**: `UP/DOWN` = 기록 ±5초 보정, `START` = 완료 확정 → 휴식(마지막이면 요약), `BACK` = 무동작.
   - 재개 시 진행 중이던 시간 세트는 `PH_TIMED_PAUSED`로 복원(앱 꺼진 시간 미합산).

### 1-2. 2원화 메뉴 구조 (중복 항목 0%) & 하드웨어 제약
- **`LIGHT` / `HOLD DOWN`**: 물리적으로 없는 버튼 취급 (0바인딩, `InputKeymapTest` 강제).
- **`HOLD UP` (`onMenu`) = 「설정」** (항상 3~4개 초간결, 종목 전환 중복 0%):
  - `SCR_PREP`: ① `웜업 1세트 추가` (`빈봉 20kg × 12회` 등 1줄 공지, 본세트 1 미완료 & 유효 중량 & 비보조/비시간/비맨몸일 때) ② `세트 수 변경` *(Phase 2 또는 P1 지원 시)* ③ `이 종목 건너뛰기` ④ `운동 종료`
  - `W1` 웜업 중: ① `이 웜업 루틴에 고정` (`PIN_WARMUP`) ② `이 웜업 취소` ③ `운동 종료`
  - `SCR_REST`: *(완료 10초 내 ① `방금 완료 되돌리기` 부스팅)* → ① `휴식 시간 변경` ② `방금 완료 되돌리기` *(10초 이후)* ③ `운동 종료`
  - `SCR_WORK`: *(본세트 1 미완료 시 ① `웜업 1세트 추가`)* → ① `이 종목 건너뛰기` ② `운동 종료`
  - **`HOLD BACK` OFF 폴백**: 키 테스트에서는 홀드 감시를 끌 수 있으며, 이때 가능한 화면의 설정 하단에 **`다른 종목 선택`**을 표시한다.
- **`HOLD BACK` (FR55 FW 11.03, 550ms) = 「종목 전환」**:
  - Phase 1: 미완료 종목 리스트 (**직전 미완료 종목 ★ 1번 핀** — 별도 `교대하기` 토글 폐기!).
  - Phase 2 확장 슬롯: 하단에 `현재 운동 대체(Top 3~4)` · `다른 종목 추가(부위별 2단)`.
- **`START`**는 `onSelect()`에서 즉시 실행한다. `HOLD START` 바인딩은 제거했다. 운동 종료는 **`HOLD UP → 운동 종료`**에서 선택한다. 완료 세트가 있으면 종료 확인을 열고, 기록이 없으면 선택 시 폐기한다.
- **즉시 미리보기**: `onKeyPressed`에서 UP/DOWN 조정과 짧은 BACK의 포커스·단위 변경을 메모리에 적용하고 프레임을 요청한다. 짧은 동작이 확인되면 저장 관련 부수효과를 한 번 적용한다. 홀드, 미확정 입력이 겹치는 새 누름, 숨김, behavior 없이 들어온 release는 원자적으로 원복한다. Resume Gate 선택은 behavior 콜백에서만 바뀐다. 저장은 미확정 미리보기를 기다린다.
- **홈 화면 (`SCR_HOME`)**: 무의미한 통계(`6종목 17세트`) 제거 → **루틴명 + 대표 종목 1줄 미리보기(`인클라인 · 랫풀 외 4`)**.

---

## 2. 6대 기구 모델 · 3단 단위 순환 · Epley 1RM · 현실 웜업

### 2-1. 6대 기구 프리셋 & 3단 단위 순환표 (`stepIdx = 0, 1, 2`)
카탈로그 `equip` 3비트(`0..6`):

| ID | 기구 | 준비·휴식 3단 순환 (`●○○`→`○●○`→`○○●`) | 기본 시작 (`defaultStepIdx`) | `SCR_WORK` 최소단위 고정 (`ARG_MIN_STEP`) | 범위 |
|---|---|---|---|---|---|
| `0` | `barbell` | `±5` → `±10` → `±2.5` kg | `0`, 미설정·0kg에서 `1` | `±2.5 kg` | 20–300kg |
| `1` | `pin` | `±5` → `±10` → `±1` kg | `0` | `±1 kg` | 0–200kg |
| `2` | `dumbbell` | `±1` → `±2` → `±5` kg | `0` | `±1 kg` | 1–60kg |
| `3` | `assisted` | `±5` → `±10` → `±2.5` kg *(핀 무게 표시, 유효부하=`체중-보조`)* | `0` | `±2.5 kg` | 0–150kg |
| `4` | `bodyweight` | 조절 비활성 (`0kg`) | `0` | 비활성 | 0kg |
| `5` | `timed` | **`5초` → `10초` → `1초`** | `0` (`5초`) | `5초` (`TIMED_DONE`/`PAUSED`) | 5~3600초 |
| `6` | `plate_heavy` | **`±10` → `±5` → `±2.5`** kg | **`0` (`±10`)** | `±2.5 kg` | 0~500kg |

- `seedRev = 4`. 덤벨은 균등 1kg 격자를 사용한다. 바벨의 격자 바닥은 20kg 빈봉(`minKg = 200`, kg×10)이다. 레그프레스(exId 6)와 핵스쿼트(exId 14)는 `plate_heavy`다.
- **`matrix-wire-10lb` 무게표** (kg): `[4.5, 9, 14, 18, 23, 27, 32, 36, 41, 45, 50, 54, 59, 64, 68, 73, 77, 82, 86, 91]`. 와이어 핀로드 종목(루틴 기준 `랫풀다운`·`삼두 운동`·`시티드로우`, 카탈로그의 케이블·푸시다운 계열 포함)에 적용한다. 준비·휴식은 **`1칸 → 2칸 → 3칸`** 순환, 기록 화면은 1칸씩 움직인다. 그 밖의 `pin` 종목(한국형 표준 핀 머신)은 위 표의 `±5 → ±10 → ±1 kg`를 따른다.
- `KG_UNSET = 0xFFFF`는 준비·휴식·기록의 무게 포커스에서 **미설정**으로 표시한다. 첫 UP은 첫 유효 중량으로 이동하며, 이 상태에서 DOWN은 무게를 유지한다.

### 2-2. Dual-Anchor + Epley 1RM 동적 추천 (`1 ~ 18회` 순수 정수 연산)
- **Epley 정수 환산 (`core/DualAnchor.mc`, Float 0, 할당 0)**:
  - `effRef = WeightModel.effLoad(ex, refKg, bodyX10)`, `effNew = WeightModel.effLoad(ex, newKg, bodyX10)`
  - `effRef <= 0 || effNew <= 0 || refReps <= 0`이면 `0` 반환(환산 불가 → `planReps` 폴백).
  - `raw = ((effRef * (30 + refReps) + (effNew / 2)) / effNew) - 30`
  - **`MathUtil.iClamp(raw, 1, 18)`** (SDK 3.4.2 준수: `Math.min/max/abs` 절대 금지!).
- **기준 앵커 `(refKg, refReps)`**:
  - 신선 상태(아직 미달 없음): 직전 세션 동일 세트 기록(`SetPrevKg` / `SetPrevReps`, 없으면 `planKg`/`planReps`).
  - 오늘 앞 본세트에서 비이상치 미달(`!outlier && prevReps < planReps(p)`) 발생 시: **오늘 직전 완료 본세트 `(prevKg, prevReps)`** 사용!
- **오프그리드 중량 전파 (Codex P0-4 유지)**:
  - 후속 본세트의 `planKg == anchor.planKg`이면 **`anchor.valKg` 직접 상속** (`41.3 → 40.0kg` 전파 무손실!).
  - `planKg != anchor.planKg`(피라미드)일 때만 `WeightModel.offset` 단계 차 적용.
- **이상치 & 감량 힌트 (Codex P0-4 유지)**:
  - `outlier = prevReps < iMax(3, minR / 2)`: 횟수/중량 자동 하향 전파 억제(`planReps` 유지) + 비침습적 힌트(`감량 권장`)만 별도 표시 가능.
  - 동일 중량 미달 + `low = (prevReps < 5 || prevReps <= minR - 2)` → `HINT_LESS_WEIGHT` / `HINT_MORE_ASSIST` (`직전 6회 · 감량 권장`), 사용자가 감량하면 즉시 Epley 환산 추천(`11회 추천`)으로 전환!
- **Draft 패킹 (PM 수정 — 32비트 signed 안전 + 3600초 보존!)**:
  - `kgX10` (0..15, 16b) | `repsSec` (**16..27, 12b**, `0..4095초` 보존!) | `hint` (28..29, 2b) | **`isEpley` (bit 30, 1b)** → 최대 `0x7FFFFFFF`, **bit 31 = 0** (음수 부호 확장 없음!).

기록 화면의 중앙 횟수는 실제 입력값이다. 추천 줄은 수동 횟수를 제외한 동일 파생식을 사용하며, 현재 중량과 추천 전략에 따라 갱신한다.

### 2-3. 현실 웜업 처방 (`W1`) · 본세트 격리 · 영구 고정 (`PIN_WARMUP`)
- **처방 규칙 (`WeightModel.warmupSpec(ex, mainKgX10)`)**:
  - `barbell`: `mainKg <= 45kg` → **`20kg × 12회`**(빈봉); `> 45kg` → `50%` 5kg 반올림 × `10회`
  - `plate_heavy`: `50%` 10kg 반올림 × `12회` (최소 10kg)
  - `pin`: `50%` 5kg 반올림 × `12회` (최소 5kg)
  - `dumbbell`: 랙 55% 최근접 × `12회`
  - `assisted`: `mainKg + 10kg` × `10회` (최대 150kg)
  - `bodyweight`/`timed`/`KG_UNSET`: 자동 웜업 항목 숨김.
- **불변식**: 웜업(`KIND_WARMUP`) 휴식 60초 고정, **웜업 무게 수정은 본세트에 절대 전파 금지**, `lastDone`/본세트 번호/L1·L2에서 완전 제외.
- **`PIN_WARMUP` (`0x29`)**: 현재 `W1`의 `(exId, kgX10, reps)`를 프로필 A/B Overlay(`warmupPins`, 최대 16개 × 4B = 64B)에 저장 → 다음 세션 해당 종목 시작 시 `W1` 자동 삽입.

### 2-4. 휴식 시간 변경 즉시 차감 (`REST_PIN`)
- 휴식 소유자 = 완료 세트 Slot(`restOwnerSlot`), 피커 열 때 대상 `exId` 고정.
- 현재 휴식 중 `oldTotal → newTotal` 변경 시 실제 경과 `elapsedSec` 기준으로 즉시 재계산:
  - `newTotal > elapsedSec`: `PH_REST_RUNNING`, `remain = newTotal - elapsedSec`
  - `newTotal <= elapsedSec`: `over = elapsedSec - newTotal`, `over >= 900`이면 `PH_REST_OVERTIME_SLEEP`, 아니면 `PH_REST_OVERTIME`.
- 만료된 휴식이 카운트다운으로 돌아오면 이전 만료에서 남은 진동을 취소한다. RTC 무효 복원 시 저장된 기한을 0으로 표시한다. 고정값을 적용해도 해당 휴식은 SLEEP과 0Hz를 유지한다.
- 세션 A/B 헤더에 의도를 먼저 봉인한 뒤 프로필 A/B를 저장한다. 프로필 쓰기에 실패해도 세션 저장·폐기를 진행하며, 새 EMPTY 헤더에 종목 ID와 고정 초를 남겨 재부팅 뒤 재시도한다. 복구를 기다리는 동안 오류를 표시하고 새 루틴 시작을 막는다.
- 루틴의 각 L2를 준비 중 읽는다. 기록 부재는 기본값으로 시작할 수 있다. 저장소 읽기 오류나 미래 스키마가 나타나면 준비를 취소하고 오류를 표시한다. 다음 START에서 다시 확인한다.

---

## 3. Codex P0 안전 · 바이너리 · SDK 3.4.2 계약 (100% 계승)

1. **`SessionStore.buf` 고정 1,240B ByteArray** (`schema = 3`):
   - `0..63`: 64B 헤더 (`magic 'F','2'`, `schema`, `kind`, `crc16=0`, `len=1240`, `gen`, `seedRev`, `routineId`, `phase`, `startEpoch`, `phaseDueEpoch`, `curSlot`, `curSet`, `seq`(1..60 compact), `restOwnerSlot`, `nSlots`, `nSets`, `histMask`, `lastMutEpoch`, `lastCompletedEpoch`, `sessionUid`, `timedElapsedMs`, `timedRemainingMs`, `lastSwitchedFromSlot`, `uiInputFlags`[focus/stepIdx], `restTotal5`(u8, 현재 휴식 원래 목표÷5초), `dueSubSecMs`, `timedCorrectionSec`(s16), `sessionFlags`, `restPinIntentSlot`, `restPinIntentSec`).
   - `64..79`: `slotOrder[16]`
   - `80..271`: `Slot[16 × 12B]`
   - `272..991`: `Set[60 × 12B]`
   - `992..1111`: **`SetPrevKg[60 × 2B]`**, `1112..1231`: **`SetPrevReps[60 × 2B]`**. 루틴 준비 중 L2에서 같은 세트의 쌍을 채운다. 각 배열에서 `0xFFFF`는 부재를 뜻한다.
   - `1232..1239`: SHA-256 앞 8B 태그. `Toybox.Cryptography.Hash`의 `HASH_SHA256`으로 태그를 0으로 정규화한 1,240B 버퍼 전체를 제자리에서 해시한다. Run 4 봉인 중앙값은 12ms다.
2. **이전 형식 & 코덱**: 스키마 2의 1,232B 세션은 CRC-16/CCITT-FALSE로 읽는다. 다음 쓰기는 스키마 3이다. SHA-256 초기화에 실패하면 세션 쓰기를 잠근다. 프로필은 CRC-16을 유지한다. L1은 종목당 9B, L2는 회차 헤더 15B와 세트당 7B를 사용하며 최대 3회차를 보존한다.
3. **A/B 복구 & 종료 순서**:
   - 세션 A/B(키 `1`/`2`), 프로필 A/B(키 `3`/`5`, `warmupPins` 64B 포함) 모두 magic·schema·무결성 태그·gen-parity를 검증하고 정상 후보 중 최신 세대를 채택한다.
   - 종료 커밋 순서 불변: **`FINISHING` A/B 성공 → 종목별 L2 멱등 upsert → L1 재구성 → `EMPTY` A/B 성공**.
   - `DISCARD`: 상위 `gen`의 `EMPTY` A/B 성공 필수.
   - 30분 이어하기 게이트: `0 <= delta < 1800` → 0클릭 복귀, `>= 1800` 또는 시계 역행 → `SCR_RESUME_GATE`.
4. **단일 Timer `Scheduler` & SDK 3.4.2**:
   - `onFire()` 스냅샷 → 단일 출구 재무장 → `_active == 0` 정지. 틱과 저장 I/O 분리.
   - `Math.min/max/abs` 금지 → `core/MathUtil.mc` (`iMin`/`iMax`/`iAbs`/`iClamp`).
   - `source-perf/{debug,profile,release}/Perf.mc` 상호배타 빌드 격리 유지.
   - `ViewModel` 문자열 포맷은 변경 시점에만 수행(`dc.clear()` 1회, 핫 숫자 갱신에서 `fitTextToArea` 0회).
   - 원형 현 안전 폭 공식 `2 * sqrt(R^2 - (y - R)^2) - 16` 유지 (`y=34 → 138px`).
   - Phase 2 `.FIT` 예약: Undo는 다음 `ENTER_SET` / 명시적 저장 종료까지 개방 → `.FIT` LAP 지연 커밋 경계도 동일하게 `ENTER_SET` / 명시적 저장 종료(7B LAP, `reps=255` tombstone 폐기).

---

## 4. M3 실기기 기준선과 Phase 2 선행 게이트

한국어 FR55 FW 11.03의 Run 4에서 새 크래시·워치독은 각각 0건이었다. raw press 숫자 1탭의 중앙값은 중량 162ms, 횟수·시간 152ms다. 숫자 1탭 p95는 179ms, 관측한 2탭 프레임 p95는 300ms다. SHA-256 봉인 중앙값은 12ms였다. 관측된 최고 `usedMemory`는 **108,616B**, 같은 기기의 `totalMemory`는 **126,992B**였다. [Run 4 감사](14-RUN4-M3-SIGNOFF-AUDIT.md)

- 컴팩션 후 foreground 상한은 **release 76,500B**, **profile 79,635B**다. Phase 2 기능을 올리기 전 동일 FR55에서 **98,000B 이하**의 최고 메모리와 Run 4 대비 **4,600B 이상**의 동시 힙·스택 절감을 검증한다. 통합 릴리즈 메모리 목표는 **110,000B 미만**이다.
- 숫자 프레임의 `t_dc` p95 목표는 **110ms 이하**다. 같은 입력에서 `t_logic`, `t_vm`, `t_dc`가 Run 4 기준선보다 느려지지 않아야 한다. 96개 레코드의 profile 캡처는 숨김·종료에서 배출하고 초과분은 `lost`에 센다. 실제 수치는 동일 기기에서 새로 수집한다.
- 정적 게이트는 `python3 tools/seedgen.py --check`와 `python3 tools/lint.py`다. `release`, `profile`, 테스트 6종, `canary`를 FR55용으로 빌드할 때 경고·오류 0건을 요구한다. 각 테스트 foreground 상한은 **115,000B**다.
- **분할 테스트 계약**: FR55 128KB 한도 때문에 회귀 테스트를 6개 PRG로 나눈다. `test.jungle`(`:suiteA`) · `test-b.jungle`(`:suiteB`) · `test-c.jungle`(`:suiteC`) · `test-d.jungle`(`:suiteD`) · `test-e.jungle`(`:suiteE`) · `test-f.jungle`(`:suiteF`). 각 jungle은 나머지 suite 주석과 `canary`·`device`를 제외한다. `canary.jungle`은 의도된 실패 1건을 포함하는 러너 자가 점검용이다.
- `python3 tools/run_tests.py`가 6개 PRG를 순서대로 빌드·실행하고 `--canary`가 canary PRG를 검사한다. 테스트 이름은 `tools/run_tests.py`의 고정 명부 `SUITES`와 소스의 `(:test, :suiteX)` 주석이 정확히 일치해야 한다. 새 `(:test)` 함수는 반드시 `SUITES`에 등록한다.
