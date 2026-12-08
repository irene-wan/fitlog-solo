# BRIEF-W2A-SPEED-UI-INPUT — FR55 속도 대수술 A: 화면 병합 · 드로우 경량화 · START 즉시반응

- **담당**: Claude Code (`opus`, `high`) — `/diagnosing-bugs` + `/tdd`
- **근거 문서**: `docs/12-CODEX-LATENCY-DIAG.md` 필독!
- **절대 금지**:
  - **아래 허용 파일 외 수정 금지** (`SessionStore.mc`, `Persistence.mc`, `Preloader.mc`, `Catalog.mc`, `WeightModel.mc`, `data/`, `tools/seedgen.py`, `PersistenceCodecTest.mc`, `WeightModelTest.mc`, `DualAnchorTest.mc`, `Fixture.mc`는 병렬 탭 B/C가 수정 중이므로 절대 건드리지 말 것! `/Volumes/GARMIN`도 금지).
  - **`tools/run_tests.py` 실행 금지!** (시뮬레이터 GUI 창 띄우지 말 것. `lint.py` + `build.sh`까지만 검증.)
  - **바이트코드 상한 엄수**: 현재 `test` 빌드가 129.6 KB / 131.0 KB이므로 `test` 빌드 크기를 **늘리지 말고 유지하거나 줄여라**!

---

## 허용 수정 파일 (Strict File Ownership)

1. `source/app/Dispatcher.mc`
2. `source/ui/MainView.mc`
3. `source/ui/ViewModel.mc`
4. `source/ui/screens/Wireframe.mc`
5. `source/ui/InputAdapter.mc`
6. `source/ui/Keymap.mc`
7. `source/ui/UiState.mc`
8. `source/ui/TextCache.mc`
9. `source-perf/profile/Perf.mc`
10. `test/InputKeymapTest.mc`
11. `test/SessionCoreTest.mc`

---

## 대수술 4건

### 1. 연타 1~2초 프리징 근본 제거 — 지연 프레임 병합 (`Dispatcher.mc`, `MainView.mc`)
- **원인 (`docs/12-CODEX-LATENCY-DIAG.md` §2)**: `_framePending == true`인 동안 연타가 들어올 때마다 `ViewModel.refresh()`(문자열·추천·캐시 계산)와 `WatchUi.requestUpdate()`를 중복 호출해 `onUpdate()`가 1,012~2,062ms 굶어죽음.
- **해법**:
  - `Dispatcher`에 `_dirtyMask` 누적 + `_lastInputAt` 기록 추가.
  - `Dispatcher._render(m)`: `visible`일 때 `_dirtyMask |= m;`만 누적하고, **`!_framePending`일 때만** `_framePending = true; _frameAt = Clocks.ms(); WatchUi.requestUpdate();`를 1회 호출한다! (단, `ViewModel.refresh()`는 여기서 동기 호출하지 않는다 — 연타 5회 들어와도 각 키 입력은 상태 갱신 + 비트 OR만 하고 `< 1ms`에 즉시 반환!)
  - `MainView.onUpdate(dc)`: 진입 직후 `Dispatcher.prepareFrame()`을 호출해 누적된 `_dirtyMask`로 `ViewModel.refresh(_dirtyMask)`를 **단 1회** 실행(`_dirtyMask = 0`)한 뒤 `Wireframe.render(dc)` → `Dispatcher.frameDrawn()` → `Perf.frameEnd()`를 실행한다!
  - 주의: 단위 테스트(`test/SessionCoreTest.mc`)가 `ViewModel.refresh(CM_ALL)`을 직접 호출하는 시그니처는 그대로 유지.
  - `Dispatcher.onSlot(S_FLUSH)`: 일반 비긴급 저장(`!Persistence.busy()` 등)은 `_framePending`이거나 마지막 입력 후 `1000ms` 미만이면 `Scheduler.MIN_DELAY` 또는 남은 시간만큼 양보한다 (기존 8초 상한·종료/폐기/PIN 우선순위는 `Persistence`가 그대로 유지).

### 2. 운동 화면 `270~325ms` → `< 130ms` 경량화 (`ViewModel.mc`, `Wireframe.mc`)
- **원인 (`docs/12-CODEX-LATENCY-DIAG.md` §1)**: `U_STEP`(단위만 바뀜)과 `A_ADJ_WEIGHT`(무게/추천만 바뀜)에도 매번 `TextCache.fit()` 3회(`fitTextToArea` 캐시 미스 +50ms!), `_dots()` 루프, `fillRoundedRectangle`, 빈 문자열 `drawText`까지 풀로 돌림.
- **해법**:
  - **운동 중 `UP/DOWN/BACK` 핫패스에서 `TextCache.fit()` / `Graphics.fitTextToArea()` 호출 = 정확히 0회!**
    - `ViewModel`에서 종목 제목(`title`)은 `(slot, ex, nextPrefix)`가 바뀔 때만 1회 `TextCache.fit()`하고 캐시 변수를 재사용한다!
    - 짧은 하단 문구 `line1` (`"직전 13kg × 12회"`), `line2` (`"9회 추천"` / `"직전 6회 · 감량 권장"`)에는 **`TextCache.fit()` 호출을 완전히 제거**한다! (y=128/148 폭 168~184px에서 `FONT_XTINY`로 절대 넘치지 않음.)
  - **증분 ViewModel 갱신**: 같은 `(phase, target)`에서 `U_STEP` 등 단위만 바뀐 경우 `badge`/`stepDot`만 갱신하고 `_dots()`/`title`/`line1` 재계산을 건너뛴다.
  - **`Wireframe._work(dc)` 드로우 대폭 경량화**:
    - **빈 문자열(`length() == 0`)이면 `dc.drawText()` 호출 자체를 스킵** (`aux`, `line1`, `line2`, `badge`, `unit`, `rowUp`, `rowDown`, `subtitle`, `hint`, `detail`, `footer` 전부!).
    - CPU 무거운 **`dc.fillRoundedRectangle(...)` 3곳을 전부 빠른 `dc.fillRectangle(...)`로 교체** (FR55 64MHz MCU 소프트웨어 라운드 래스터 제거).
    - `dots` / `stepDot` 원 그리기(`fillCircle`/`drawCircle` 최대 15회)를 빠른 작은 사각형 **`fillRectangle` / `drawRectangle`**(예: `5×5` 픽셀)로 교체해 소프트웨어 원 래스터 비용 제거! (시각적으로도 208×208 MIP에서 훨씬 선명하고 빠름; Phase 3 UI 폴리싱에서 검증 가능).
  - **병렬 탭 C(`WeightModel`/`Catalog`)와의 단일 계약**:
    - `ViewModel._stepLabel(ex, idx)`: 기존 `if (eq == EQ_DUMBBELL)` 대신 **`if (Catalog.tableId(ex) != NO_IDX)`**일 때만 `"1칸"/"2칸"/"3칸"` 표시하고, 그 외(균등 덤벨 `±1/±2/±5`, 바벨 `±5/±10/±2.5`, 핀 `±5/±10/±1`, 플레이트 `±10/±5/±2.5`)는 `"±" + num(v)` 표시!

### 3. `HOLD START` 완전 제거 → `START` 15ms 즉각 반응! (`InputAdapter.mc`, `Keymap.mc`, `UiState.mc`, `test/`)
- **사용자 확정 결정**: `HOLD START`(운동 종료 단축키)가 모든 `START` 클릭을 `+145ms` 느리게 만들므로 **완전 삭제**! 운동 종료는 `HOLD UP(설정) → 운동 종료`로 통일.
- **수정**:
  - `Keymap.mc`: `HOLD_START` 바인딩을 `A_NONE`으로 제거 (`if (key == HOLD_START) return A_NONE;`).
  - `InputAdapter.mc`: `RawHold`는 **`KEY_ESC`(`BACK`) 전용**으로만 동작하도록 단순화! `KEY_ENTER`(`START`)는 `onKeyPressed`에서 절대 가로채지 않고 `false` 반환 → FR55 `onSelect()`가 **15ms 만에 즉시 발화**! (코드도 줄어 바이트코드 절감!)
  - `HOLD BACK`(550ms, FR55 release 누락 대응)은 그대로 유지 (`종목 전환` 진입).
  - `test/InputKeymapTest.mc` 및 `test/SessionCoreTest.mc`:
    - `HOLD_START`는 `A_NONE`이고 `START`는 즉시 `onSelect()` 통과함을 검증하도록 테스트 업데이트.
    - **병렬 탭 C와 일치할 `stepCycleAndWorkMinStep` 계약**:
      - `EQ_BARBELL`: `cycleStep` = `50 (5kg) → 100 (10kg) → 25 (2.5kg)`, `minKg = 200 (20kg)`, `SCR_WORK` 최소단위 `25 (2.5kg)`.
      - `EQ_DUMBBELL`: `cycleStep` = `10 (1kg) → 20 (2kg) → 50 (5kg)`, `SCR_WORK` 최소단위 `10 (1kg)` (단, `tableId != NO_IDX`인 Fixture 종목은 1/2/3칸).
      - `EQ_PIN`: `cycleStep` = `50 (5kg) → 100 (10kg) → 10 (1kg)` (또는 `tableId != NO_IDX`면 1/2/3칸), `SCR_WORK` 최소단위 `10 (1kg)`.
      - `EQ_PLATE_HEAVY`: `cycleStep` = `100 (10kg) → 50 (5kg) → 25 (2.5kg)`.
      - `stepCycleAndWorkMinStep` 테스트가 위 새 계약에 맞도록 업데이트하라!

### 4. `Perf.drain()` 운동 중 플래시 간섭 차단 + 세분화 계측 (`Dispatcher.mc`, `source-perf/profile/Perf.mc`)
- `Dispatcher.onSlot(S_FLUSH)`와 `S_TASK`에서 **운동 중 `Perf.drain()` 호출 제거** (운동 중 `System.println`이 플래시 I/O 간섭을 일으키지 않게!). `Perf.drain()`은 `hide()`와 `stop()`에서만 호출.
- `Perf.frameEnd()`에 `onUpdate` 순수 그리기 시간(`t_dc`: `MainView.onUpdate` 진입~종료 ms)을 마지막 열(`d` 또는 `c`)로 함께 기록해, 다음 실기기 측정에서 **`t_total(입력→완료)`와 `t_dc(순수 드로우)`**를 바로 분리 판독할 수 있게 하라! (`source-perf/noop/Perf.mc`가 있다면 시그니처 호환 확인 — 만약 `noop/Perf.mc` 수정이 필요하면 허용 파일로 간주하고 빈 메서드만 맞출 것!)

---

## 검증 (시뮬레이터 띄우지 말 것!)
1. `python3 tools/lint.py` (0 violations)
2. `./tools/build.sh release` & `./tools/build.sh profile` (주의: 병렬 탭 B/C가 동시에 코어를 편집 중일 수 있으므로 마지막에 한 번 더 빌드 확인)
