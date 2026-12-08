# BRIEF-W2C-WEIGHT-TABLES — 기구 무게표·점핑 단위 정상화 (대표님 확정 + 실제 헬스장 사진)

- **담당**: Claude Code (`opus`, `high`) — `/tdd`
- **절대 금지**:
  - **아래 허용 파일 외 수정 금지** (`Dispatcher.mc`, `MainView.mc`, `ViewModel.mc`, `Wireframe.mc`, `InputAdapter.mc`, `Keymap.mc`, `UiState.mc`, `SessionStore.mc`, `Persistence.mc`, `Preloader.mc`, `InputKeymapTest.mc`, `SessionCoreTest.mc`, `PersistenceCodecTest.mc`는 병렬 탭 A/B가 수정 중이므로 절대 건드리지 말 것! `/Volumes/GARMIN`도 금지).
  - **`tools/run_tests.py` 실행 금지!** (시뮬레이터 GUI 띄우지 말 것.)
  - **바이트코드 주의**: `test` 빌드가 129.6 KB이므로 테스트 코드는 컴팩트하게 유지!

---

## 허용 수정 파일 (Strict File Ownership)

1. `data/seed-v2.json`
2. `tools/seedgen.py`
3. `resources/seed/seed.xml` (seedgen 생성물)
4. `source/seed/SeedMeta.mc` (seedgen 생성물)
5. `source/core/Catalog.mc`
6. `source/core/WeightModel.mc`
7. `test/Fixture.mc`
8. `test/WeightModelTest.mc`
9. `test/DualAnchorTest.mc`

---

## 대표님 확정 기구별 무게 & 3단 점핑 스펙

### 1. 덤벨 (`dumbbell`, `EQ_DUMBBELL`) — 엉터리 비균등 표 완전 삭제!
- **문제**: 기존 `kr-dumbbell`에 `..., 16, 17.5, 18, 20, 22, 22.5, 24`가 섞여 1클릭마다 0.5kg/1kg/1.5kg/2kg 제멋대로 점프함.
- **확정 스펙**:
  - `data/seed-v2.json`에서 **`kr-dumbbell` 테이블 완전 삭제** 및 모든 덤벨 종목(`덤벨로우`, `불가리안 스플릿 스쿼트`, `사이드 레터럴 레이즈`, `해머컬`, `이두 운동`)의 `weightTableId` 제거!
  - 순수 균등 **`1 kg` 격자**: `presetStep(EQ_DUMBBELL) = 10` (1.0 kg), `minKg = 10` (1.0 kg), `maxKg = 600` (60.0 kg).
  - **`BACK` 3단 순환 (`Catalog.cycleStep(EQ_DUMBBELL, idx)`)**: **`±1 kg (10) → ±2 kg (20) → ±5 kg (50)`**! 기본 시작 = index 0 (`±1 kg`).
  - `WeightModel.step()`: `tableId(ex) != NO_IDX`일 때만 비균등 칸 이동(`offset(ex, cur, dir * (stepIdx + 1))`), **`EQ_DUMBBELL`은 `tableId == NO_IDX`이므로 균등 격자 `±1 / ±2 / ±5 kg` 스냅 이동**! (16→17→18, 2kg 모드면 16→18→20, 5kg 모드면 15→20→25!)

### 2. 바벨 (`barbell`, `EQ_BARBELL`) — 기본 빈봉 20kg · 첫 단위 5kg!
- **확정 스펙**:
  - 기본 바벨 무게 **`20 kg`**: `presetMin(EQ_BARBELL) = 200` (20.0 kg) — `Catalog.minKg(ex)`가 `KG_UNSET`일 때 `EQ_BARBELL`은 `200`(20kg), 그 외 `0`(덤벨은 `10` 또는 `0` — 덤벨은 `10`(1kg) 추천, 단 기존 `0kg` 테스트 호환 확인 후 결정; 바벨은 확실히 `200`!).
  - `SCR_WORK` 최소 격자 단위: `presetStep(EQ_BARBELL) = 25` (**2.5 kg**).
  - **`BACK` 3단 순환 (`Catalog.cycleStep(EQ_BARBELL, idx)`)**: **`±5 kg (50) → ±10 kg (100) → ±2.5 kg (25)`**! (기본 시작 index 0 = **`±5 kg`**! 1번 BACK = `±10 kg`, 2번 BACK = `±2.5 kg`!)
  - 주의: `WeightModel.defaultStepIdx(ex, kg)` — 바벨은 이미 index 0이 `5kg`, index 1이 `10kg`이므로 미설정/0kg일 때 index 1(`±10kg`) 또는 index 0(`±5kg`)이 자연스럽다 (`unset && eq == EQ_BARBELL ? 1 : 0`).
  - 주의: `data/seed-v2.json`의 바벨 종목들(`인클라인 벤치프레스`, `벤치프레스`, `데드리프트`, `바벨로우`, `오버헤드프레스`)의 기존 이력·시작 중량이 모두 `>= 20kg`인지 확인하라! (만약 `20kg` 미만 이력이 있다면 `minKg = 200`으로 `SessionStore` 검증에 걸리지 않는지 확인 — `오버헤드프레스` 등 15kg 이력이 있으면 `startKg`/`presetMin` 충돌 점검 필수!)

### 3. 실제 헬스장 와이어 핀로드 사진 반영 (`matrix-wire-10lb`) + 일반 한국 핀로드 머신
- **대표님 헬스장 실측 사진 (Matrix 10lb 와이어 스택)**:
  ```json
  "matrix-wire-10lb": [4.5, 9, 14, 18, 23, 27, 32, 36, 41, 45, 50, 54, 59, 64, 68, 73, 77, 82, 86, 91]
  ```
- **적용 대상 (와이어/케이블 핀로드 한정)**:
  - `랫풀다운` (`exId=4`), `시티드로우` (`exId=10`), `삼두 운동` (`exId=15`, 케이블 푸시다운) → `weightTableId: "matrix-wire-10lb"`.
  - 이 종목들은 `tableId != NO_IDX`이므로 `BACK` 3단 순환이 `1칸 → 2칸 → 3칸`으로 동작하며, 정확히 실제 헬스장 핀 구멍(`4.5 → 9 → 14 → 18 → 23 → 27 → 32 → 36 → 41 → 45 → 50 → 54...`)을 밟는다!
- **나머지 일반 핀로드 머신 (`펙덱 플라이`, `레그 컬`, `후면 어깨 머신`)**:
  - `kr-pin-5kg` 대신 깔끔한 균등 **`EQ_PIN`** (`presetStep = 10` [1kg], `cycleStep = ±5 kg (50) → ±10 kg (100) → ±1 kg (10)` — 기본 `±5kg`로 한국 헬스장 5kg 핀 머신에 딱 맞고, 미세 보조핀도 `±1kg`로 조절 가능!).
- **어시스트 풀업 (`EQ_ASSISTED`)**:
  - `presetStep = 25` (2.5kg) 또는 `50` (5kg) — 기존 `25` 유지, `cycleStep = ±5 kg (50) → ±10 kg (100) → ±2.5 kg (25)` (또는 기존 `±2.5 → ±5 → ±10` 유지, 둘 중 깔끔한 쪽으로 일관화하고 테스트에 반영).
- **고중량 플레이트 머신 (`EQ_PLATE_HEAVY`: `레그프레스`, `핵스쿼트`)**:
  - 기존 유지: `presetStep = 25` (2.5kg), `cycleStep = ±10 kg (100) → ±5 kg (50) → ±2.5 kg (25)`.

### 4. `seedRev` 갱신 & 코드 생성 & 테스트 업데이트
- `data/seed-v2.json`의 `seedRev`를 `4`로 올리고 `tools/seedgen.py`의 `PRESET_STEP_X10`도 `dumbbell: 10`으로 동기화!
- `python3 tools/seedgen.py` 실행 후 `python3 tools/seedgen.py --check` 통과 확인!
- `test/WeightModelTest.mc`, `test/DualAnchorTest.mc`, `test/Fixture.mc`를 새 기구 규칙에 맞게 업데이트:
  - 덤벨 `13kg`에서 `±1` → `14kg` → `15kg` → `16kg` → `17kg` → `18kg` (절대 `17.5` 없음!)
  - 덤벨 `±2` → `13 → 15 → 17`, `±5` → `13 → 18 → 23`
  - 바벨 `minKg = 20kg`, 기본 `±5` → `±10` → `±2.5`
  - 와이어 핀로드(`matrix-wire-10lb`) `4.5 → 9 → 14 → 18 → 23 → ... → 91` 칸 이동 검증!
  - 기존 덤벨로우 혼합 중량 테스트(`13kg×12, 15kg×12, 15kg×12` → `14kg` 시 9회 추천) 유지 통과 확인!

---

## 검증 (시뮬레이터 띄우지 말 것!)
1. `python3 tools/seedgen.py --check`
2. `python3 tools/lint.py` (0 violations)
3. `./tools/build.sh release` & `./tools/build.sh test` (바이트코드 크기 및 경고 0건 확인)
