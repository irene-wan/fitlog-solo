# BRIEF-W1D-P0-CORE — 코덱스 감사 P0 코어·추천·UX 5분 컷 수정

- **담당**: Claude Code (`opus`, `high`) — `/diagnosing-bugs` + `/tdd`
- **근거 문서**: `docs/11-W1-CODEX-AUDIT.md`를 먼저 읽고 아래 할당 항목만 정확히 수정하라.
- **절대 금지**:
  - **아래 허용 파일 외 수정 금지** (`source/app/Lifecycle.mc`, `source/app/Persistence.mc`, `source/app/Preloader.mc`, `test/PersistenceCodecTest.mc`는 병렬 탭 B가 수정 중이므로 절대 건드리지 말 것! `/Volumes/GARMIN` 및 `docs/`도 금지).
  - **`tools/run_tests.py` 실행 금지!** (시뮬레이터 GUI 띄우지 말 것. 컴파일 + `lint.py`까지만 검증.)
  - **메모리 주의**: `test` 빌드가 현재 125.3 KB / 131.0 KB (`~5.7 KB` 여유)이므로 신규 테스트는 기존 테스트 함수를 확장하거나 간결한 헬퍼를 재사용해 바이트코드 증가를 최소화하라 (`test` 빌드 129 KB 이하 유지).

---

## 허용 수정 파일 (Strict File Ownership)

1. `source/core/SessionStore.mc`
2. `source/core/Planner.mc`
3. `source/core/DualAnchor.mc`
4. `source/core/SessionCore.mc`
5. `source/ui/UiState.mc`
6. `test/Fixture.mc`
7. `test/DualAnchorTest.mc`
8. `test/SessionCoreTest.mc`

---

## 수정 항목 (5건 — 모두 `docs/11-W1-CODEX-AUDIT.md` 근거)

### 1. [P0] 세트별 직전 무게 보존 (`SessionStore.mc`, `Planner.mc`, `DualAnchor.mc`, `Fixture.mc`)
- **문제**: 현재 슬롯당 `SlotPrevKg[16×2B]` 1칸만 저장해 `가슴 + 등 A` 덤벨로우(`13kg×12, 15kg×12, 15kg×12`)의 1세트 14kg 조절 시 `15kg×12`로 잘못 환산(15회 추천, 정답 9회).
- **계약 고정 (병렬 탭 B와 `SessionStore.LEN`으로 연동)**:
  - `SlotPrevKg[16×2B]`(32B)를 **`SetPrevKg[60×2B]`(120B)**로 교체:
    - `PREVKG_OFF = 992` (60 × 2B = 120B)
    - `PREVREPS_OFF = 1112` (60 × 2B = 120B)
    - **`LEN = 1232`** (`SCHEMA = 2` 유지)
  - `stPrevKg(i)` / `stSetPrevKg(i, kg)`를 추가하고, `insertSet` / `deleteSet`에서 `PREVREPS_OFF`와 동일하게 `PREVKG_OFF`도 `Bytes.move`로 함께 이동·초기화(`KG_UNSET = 0xFFFF`)한다.
  - `validate()`에서 `PREVKG_OFF` 범위 검증(유효 무게 또는 `KG_UNSET`)도 추가한다.
  - `Planner.mc` L2 프리로드 시 매 세트 `i`마다 해당 세트의 `(prevKg, prevReps)` 쌍을 `stSetPrevKg(i, ...)` + `stSetPrevReps(i, ...)`로 정확히 기록한다.
  - `DualAnchor.mc` `ref()`/`derive()`에서 `stPrevKg(t)`와 `stPrevReps(t)`를 같은 세트 쌍으로 참조한다.
  - `Fixture.mc`의 `slSetPrevKg` 호출도 세트별 `stSetPrevKg`로 갱신한다.

### 2. [P1] 피라미드 세트 수동 조정 비교 기준 수정 (`DualAnchor.mc:105`)
- 레그프레스 1세트 `80kg×13` 완료 후 2세트(`90kg×10`)에서 80kg으로 수동 하향했을 때, 오늘 직전 실측 중량(80kg)과 같다는 이유로 Epley 분기가 건너뛰어지지 않도록: 수동 조정값 `dkg`를 **해당 세트의 조정 전 자동(계획) 중량**과 비교해 실제로 다르면 Epley 변환을 수행하도록 수정한다 (`90kg×10 → 80kg` 시 15회 추천 확인).

### 3. [P0] 앱이 발급한 세트 UID와 부팅 검증 범위 통일 (`SessionStore.mc:375, 426, 679`)
- 본세트 58개 루틴에서 W1 추가→취소→재추가 시 발급 UID가 61이 되어 부팅 검증(`uid <= 60`)이 세션을 버리는 버그 수정.
- `SE_UID`는 `u8`(1..255) 단조 발급 유지(포화 시 미사용 최소 양수 할당으로 충돌 방지), `validate()`는 **활성 세트 수 ≤ 60** 및 각 활성 세트의 **`uid >= 1` + 중복 없음**을 검증한다(60 상한 제거).

### 4. [P1] 휴식 연장 시 잔여 진동 취소 & 무효 RTC 절전 유지 (`SessionCore.mc:625, 768`)
- `REST_PIN`으로 휴식 목표를 늘려 `PH_REST_OVERTIME` → `PH_REST_RUNNING`으로 돌아오는 전이에서 이전 만료의 잔여 진동 예약이 남지 않도록 취소 플래그/효과를 반환한다 (`Dispatcher` / `Feedback`이 기존 효과 비트로 취소하거나, 기존 효과 체계 확인 후 최소 변경으로 구현).
  - 주의: `Dispatcher.mc` / `Feedback.mc`는 허용 파일이 아니므로, `SessionCore.mc` 내부 상태·반환값으로 처리 가능한지 먼저 확인하고, 만약 `Feedback.mc` 수정이 불가피하면 `SessionCore.mc` 내 무효 RTC 플래그만 먼저 처리하고 진동 취소 필요 시 보고서에 명시하라(임의로 허용 외 파일 편집 금지!).
- 무효 RTC로 복원된 `PH_REST_OVERTIME_SLEEP` 휴식에서 사용자가 `REST_PIN`으로 설정값을 바꿔도 설정값은 저장되되 실제 경과를 모르는 현재 휴식은 `PH_REST_OVERTIME_SLEEP`을 유지하게 수정한다.

### 5. [P1] 첫 세트 완료 전 `HOLD START`도 비파괴 종료 확인 열기 (`UiState.mc:227`)
- `seq == 0`이어도 논리 `HOLD START` 시 즉시 폐기하지 않고 `CONFIRM`("운동을 끝낼까요?") 오버레이를 열도록 수정한다.

---

## 회귀 테스트 추가 (컴팩트하게!)
- `test/DualAnchorTest.mc`: 번들 덤벨로우 혼합 중량(`13kg×12, 15kg×12, 15kg×12`) 첫 세트 14kg → 9회 추천, 피라미드 레그프레스(`80kg×13` 후 2세트 `90kg×10` → 80kg 하향) → 15회 추천 검증.
- `test/SessionCoreTest.mc`: 58본세트에서 W1 A/B 추가→A 취소→재추가(UID 61) 후 `SessionStore.seal()` + `SessionStore.validate()` 통과 검증, 무효 RTC 복원 후 `REST_PIN` 시 SLEEP 유지 검증, `seq == 0`에서 `HOLD START`가 `UiState.CONFIRM`을 여는지 검증.

---

## 검증 (시뮬레이터 띄우지 말 것!)
1. `python3 tools/lint.py`
2. `./tools/build.sh release`
3. `./tools/build.sh profile`
4. `./tools/build.sh test` (바이트코드 크기 확인)
