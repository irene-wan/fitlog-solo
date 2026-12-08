# 10. FITLOG Solo v2 — Phase 1 통합 구현 계약서 (v2.4 PM 최종 통합본)

> **문서 지위**: **Wave 1 / Phase 1 구현의 단일 최종 기준선 (Single Source of Truth)**  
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
  - **`HOLD BACK` 미지원(OFF) 폴백**: `HOLD BACK` 보너스가 비활성인 동안에만 `설정` 하단에 **`다른 종목 선택`** 1줄 자동 추가.
- **`HOLD BACK` (검증 통과 시) = 「종목 전환」**:
  - Phase 1: 미완료 종목 리스트 (**직전 미완료 종목 ★ 1번 핀** — 별도 `교대하기` 토글 폐기!).
  - Phase 2 확장 슬롯: 하단에 `현재 운동 대체(Top 3~4)` · `다른 종목 추가(부위별 2단)`.
- **`HOLD START` (검증 통과 시)**: `SCR_CONFIRM_END` 종료 확인 호출(비파괴).
- **홈 화면 (`SCR_HOME`)**: 무의미한 통계(`6종목 17세트`) 제거 → **루틴명 + 대표 종목 1줄 미리보기(`인클라인 · 랫풀 외 4`)**.

---

## 2. 6대 기구 모델 · 3단 단위 순환 · Epley 1RM · 현실 웜업

### 2-1. 6대 기구 프리셋 & 3단 단위 순환표 (`stepIdx = 0, 1, 2`)
카탈로그 `equip` 3비트(`0..6`):

| ID | 기구 | 준비·휴식 3단 순환 (`●○○`→`○●○`→`○○●`) | 기본 시작 (`defaultStepIdx`) | `SCR_WORK` 최소단위 고정 (`ARG_MIN_STEP`) | 범위 |
|---|---|---|---|---|---|
| `0` | `barbell` | `±2.5` → `±5` → `±10` kg | `0` (`±2.5`, 미설정 `KG_UNSET` 시 `2` `±10`) | `±2.5 kg` | 0~300kg |
| `1` | `pin` | `±1` → `±5` → `±10` kg | `0` (`±1`, 미설정 `KG_UNSET` 시 `1` `±5`) | `±1 kg` | 0~200kg |
| `2` | `dumbbell` | `1칸` → `2칸` → `3칸` *(표 없으면 ±2/4/6kg)* | `0` (`1칸`) | `1칸` *(±2kg)* | 0~60kg |
| `3` | `assisted` | `±2.5` → `±5` → `±10` kg *(핀 무게 표시, 유효부하=`체중-보조`)* | `0` (`±2.5`) | `±2.5 kg` | 0~150kg |
| `4` | `bodyweight` | 조절 비활성 (`0kg`) | `0` | 비활성 | 0kg |
| `5` | `timed` | **`5초` → `10초` → `1초`** | `0` (`5초`) | `5초` (`TIMED_DONE`/`PAUSED`) | 5~3600초 |
| `6` | `plate_heavy` | **`±10` → `±5` → `±2.5`** kg | **`0` (`±10`)** | `±2.5 kg` | 0~500kg |

- `data/seed-v2.json`: `레그프레스`(exId 6), `핵스쿼트`(exId 14)를 **`plate_heavy`**로 지정. `exId 1`(매달리기 회) 삭제 상태 유지, `kr-dumbbell` 무게표 유지.
- `KG_UNSET = 0xFFFF` 센티널 유지(0kg 맨몸과 구분). 첫 `UP`은 첫 유효 중량 이동, `DOWN`은 중량 증가 금지.

### 2-2. Dual-Anchor + Epley 1RM 동적 추천 (`1 ~ 18회` 순수 정수 연산)
- **Epley 정수 환산 (`core/DualAnchor.mc`, Float 0, 할당 0)**:
  - `effRef = WeightModel.effLoad(ex, refKg, bodyX10)`, `effNew = WeightModel.effLoad(ex, newKg, bodyX10)`
  - `effRef <= 0 || effNew <= 0 || refReps <= 0`이면 `0` 반환(환산 불가 → `planReps` 폴백).
  - `raw = ((effRef * (30 + refReps) + (effNew / 2)) / effNew) - 30`
  - **`MathUtil.iClamp(raw, 1, 18)`** (SDK 3.4.2 준수: `Math.min/max/abs` 절대 금지!).
- **기준 앵커 `(refKg, refReps)`**:
  - 신선 상태(아직 미달 없음): 직전 세션 동일 세트 기록(`Slot.prevKg` / `Set.prevReps`, 없으면 `planKg`/`planReps`).
  - 오늘 앞 본세트에서 비이상치 미달(`!outlier && prevReps < planReps(p)`) 발생 시: **오늘 직전 완료 본세트 `(prevKg, prevReps)`** 사용!
- **오프그리드 중량 전파 (Codex P0-4 유지)**:
  - 후속 본세트의 `planKg == anchor.planKg`이면 **`anchor.valKg` 직접 상속** (`41.3 → 40.0kg` 전파 무손실!).
  - `planKg != anchor.planKg`(피라미드)일 때만 `WeightModel.offset` 단계 차 적용.
- **이상치 & 감량 힌트 (Codex P0-4 유지)**:
  - `outlier = prevReps < iMax(3, minR / 2)`: 횟수/중량 자동 하향 전파 억제(`planReps` 유지) + 비침습적 힌트(`감량 권장`)만 별도 표시 가능.
  - 동일 중량 미달 + `low = (prevReps < 5 || prevReps <= minR - 2)` → `HINT_LESS_WEIGHT` / `HINT_MORE_ASSIST` (`직전 6회 · 감량 권장`), 사용자가 감량하면 즉시 Epley 환산 추천(`11회 추천`)으로 전환!
- **Draft 패킹 (PM 수정 — 32비트 signed 안전 + 3600초 보존!)**:
  - `kgX10` (0..15, 16b) | `repsSec` (**16..27, 12b**, `0..4095초` 보존!) | `hint` (28..29, 2b) | **`isEpley` (bit 30, 1b)** → 최대 `0x7FFFFFFF`, **bit 31 = 0** (음수 부호 확장 없음!).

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
- 세션 헤더 `restPinIntent`에 먼저 기록 후 프로필 A/B 저장(장애 복구 재생 유지).

---

## 3. Codex P0 안전 · 바이너리 · SDK 3.4.2 계약 (100% 계승)

1. **`SessionStore.buf` 고정 1,144B ByteArray** (`schema = 2`로 상향):
   - `0..63`: 64B 헤더 (`magic 'F','2'`, `schema`, `kind`, **`crc16`(CRC-16/CCITT-FALSE)**, `len=1144`, `gen`, `seedRev`, `routineId`, `phase`, `startEpoch`, `phaseDueEpoch`, `curSlot`, `curSet`, `seq`(1..60 compact), `restOwnerSlot`, `nSlots`, `nSets`, `histMask`, `lastMutEpoch`, `lastCompletedEpoch`, `sessionUid`, `timedElapsedMs`, `timedRemainingMs`, `lastSwitchedFromSlot`, `uiInputFlags`[focus/stepIdx], `restTotal5`(u8, 현재 휴식 원래 목표÷5초), `dueSubSecMs`, `timedCorrectionSec`(s16), `sessionFlags`, `restPinIntentSlot`, `restPinIntentSec`).
   - `64..79`: `slotOrder[16]`
   - `80..271`: `Slot[16 × 12B]`
   - `272..991`: `Set[60 × 12B]`
   - `992..1023`: **`SlotPrevKg[16 × 2B]`** (세션 시작 시 L2/L1에서 1회 채움 — `직전 40kg` + Epley 기준 앵커, 운동 중 I/O 0회!)
   - `1024..1143`: **`SetPrevReps[60 × 2B]`** (`0xFFFF` = 없음, 직전 동일 세트 반복 수/초 — `직전 40kg × 10회` + Epley 기준 앵커!)
2. **체크섬 & 코덱**: `CRC-16/CCITT-FALSE` (`0xFFFF`, `0x1021`, `"123456789" → 0x29B1`), `u8`/`u16`/`s16`/`u32` 정규화, `exId → denseIndex` 255B 역인덱스, L1 9B/종목, L2 15B 헤더 + 7B/세트(`u16` reps 최대 3600초).
3. **A/B 복구 & 종료 순서**:
   - 세션 A/B(키 `1`/`2`), 프로필 A/B(키 `3`/`5`, `warmupPins` 64B 포함) 모두 magic·schema·CRC·gen-parity 검증.
   - 종료 커밋 순서 불변: **`FINISHING` A/B 성공 → 종목별 L2 멱등 upsert → L1 재구성 → `EMPTY` A/B 성공**.
   - `DISCARD`: 상위 `gen`의 `EMPTY` A/B 성공 필수.
   - 30분 이어하기 게이트: `0 <= delta < 1800` → 0클릭 복귀, `>= 1800` 또는 시계 역행 → `SCR_RESUME_GATE`.
4. **단일 Timer `Scheduler` & SDK 3.4.2**:
   - `onFire()` 스냅샷 → 단일 출구 재무장 → `_active == 0` 정지. 틱과 저장 I/O 분리.
   - `Math.min/max/abs` 금지 → `core/MathUtil.mc` (`iMin`/`iMax`/`iAbs`/`iClamp`).
   - `source-perf/{debug,profile,release}/Perf.mc` 상호배타 빌드 격리 유지.
   - `ViewModel` 문자열 포맷은 변경 시점에만 수행(`MainView.onUpdate` 0할당, `dc.clear()` 1회).
   - 원형 현 안전 폭 공식 `2 * sqrt(R^2 - (y - R)^2) - 16` 유지 (`y=34 → 138px`).
   - Phase 2 `.FIT` 예약: Undo는 다음 `ENTER_SET` / 명시적 저장 종료까지 개방 → `.FIT` LAP 지연 커밋 경계도 동일하게 `ENTER_SET` / 명시적 저장 종료(7B LAP, `reps=255` tombstone 폐기).

---

## 4. Wave 1 완료 기준 (Track 1A 통과 게이트)

1. `python3 tools/seedgen.py --check` PASS (`plate_heavy` 포함)
2. `python3 tools/lint.py` **0 위반**
3. `./tools/build.sh` 6종 (`debug`, `profile`, `release`, `test`, `canary`, `probe`) **0 경고 / 0 오류** (`--build-stats 0` 기록; 코드 크기 절감 노력 포함)
4. `python3 tools/run_tests.py` 전체 회귀 테스트 **100% PASS** (v2.4 신규 벡터 포함: `SCR_PREP` 1세트 진입, `plate_heavy` 3단 단위 순환 `±10/5/2.5`, `SCR_WORK` 최소단위 고정, Epley 1RM `1~18회` 클램프 & 미달 앵커 전환, `W1` 현실 처방·격리·`PIN_WARMUP`, `REST_OVERTIME` + 15분 `REST_OVERTIME_SLEEP`, `REST_PIN` 경과 시간 즉시 차감, 5회 여유 진동 `600/1100`, 마지막 세트 무진동, `HOLD BACK` OFF 시 `설정` 하단 1줄 폴백)
5. `python3 tools/run_tests.py --canary` 정상 실패 탐지 PASS
6. `harness/probe` (`FITPROBE.PRG`)에 v2.4 확정 진동 패턴(`600ms/1100ms` × 5) 및 `HOLD BACK` / `HOLD START` 1회성 타이머 검증 항목 포함
