# PM Brief W2-2A2: Phase 2 Core Full Implementation (Progression, 54-Exercise Catalog/Edit, FIT 7B + HR, Cardio 2 Modes)

- **Owner**: OpenAI Codex (`gpt-6.2-sol`, `xhigh`)
- **Required Discipline**: TDD + strict FR55 memory/bytecode discipline + zero hot-path Zero-Lag regression.
- **Constraints**:
  - Do NOT launch Connect IQ Simulator or run `tools/run_tests.py` (PM runs simulator tests centrally after build succeeds).
  - Do NOT touch `/Volumes/GARMIN` or run `git commit`.
  - Do NOT redesign visual styling in `Wireframe.mc` beyond minimal clean hooks needed for new Phase 2 screens/badges (final 8-color visual UI from `docs/15-V2-UI-VISUAL-SPEC.md` will be applied cleanly in Wave 3 after user sign-off on `reference/v2-ui-design-v3.html`).

## Read These Ground-Truth Specs First

1. `docs/14-RUN4-M3-SIGNOFF-AUDIT.md` (§4 Phase 2 Foreground & Runtime RAM Budgets — HARD CEILINGS!)
2. `docs/16-FIT-SCHEMA-AND-REPORT.md` (Locked 7B LAP + 4B SESSION FIT contract & exact `resources/fit/fitcontributions.xml` + Monkey C writer calls)
3. `docs/03-RECOMMENDATION-POLICY.md` & `docs/06-V2-PRODUCT-DIRECTION.md` (§4-3 Conditional 1-Time Double Progression, §5-2 Swap Graph & 2-Step Add, §5-3 Routine Commit, §5-4 FIT, §5-5 HR & Cardio 2 Modes)
4. `docs/07-V2-UX-INTERACTION-SPEC.md` & `docs/10-V2-PHASE1-CONTRACT.md`

## Hard FR55 Resource & Zero-Lag Gates (Non-Negotiable)

Current compacted Stage 1 baseline:
- `release` foreground = `76,419 B` -> **Phase 2 ceiling: `<= 85,000 B`** (`<= +8,581 B` total delta!)
- `profile` foreground = `79,331 B` -> **Phase 2 ceiling: `<= 88,000 B`** (`<= +8,669 B` total delta!)
- Every unit test PRG (`test`, `test-b`, `test-c`, and add `test-d.jungle` `:suiteD` if needed) **strictly `<= 115,000 B` foreground**!
- Real FR55 peak RAM budget: **`< 110,000 B`** (concurrent delta `<= +2,500 B` over compacted Stage 1). Release unused buffers between strength & cardio modes; keep catalog names scoped to active session + active muscle group only!
- Zero-Lag invariants (`tools/lint.py` **0 violations**):
  - ZERO `Storage.*`, `loadResource`, `FitContributor`/`ActivityRecording` calls inside hot input callbacks (`InputAdapter`/`Dispatcher.press`/`SessionCore`).
  - ZERO `enableSensorEvents` (poll HR ONLY on existing ticks/inputs — lint L7!).
  - ZERO extra `new Timer.Timer()` (share single `Scheduler` — lint L2!).
  - ZERO `pushView`/`switchToView`/`Menu2` (single `MainView` — lint L8!).

## Module 1: `source/core/Progression.mc` (Budget: `<= 1,400 B` fg, `<= 128 B` RAM)

Replace `Planner.mc`'s Phase 1 stub decision branch with the full deterministic **Conditional 1-Time Double Progression** engine (`docs/03-RECOMMENDATION-POLICY.md` + `docs/06` §4-3):
1. **Safety Guards (priority order)**:
   - No history OR most recent session had 0 completed main sets (all skipped) -> use routine defaults (NEVER pull older pre-skip success!).
   - Config mismatch vs previous session (`unit`, `assisted`, main-set count, `minReps`, `maxReps`, `restSec`, or incomplete planned sets) -> keep previous completed set values (Reason 5).
   - Any set in most recent session missed `minReps` or missed its `planReps` -> repeat same target (Reason 3).
   - Special exercises: `timed` (keep last seconds, Reason 7), mixed-weight sets (keep per-set weights, Reason 4).
2. **Below `maxReps` -> `+1 rep` to lowest-rep set** (tie-break: earliest set first, Reason 1).
   - Example (`8..12`, `40 kg`): `10, 10, 9` -> `10, 10, 10` -> `11, 10, 10`.
3. **All sets hit `maxReps` -> Weight Step Progression (Reason 2 / 8)**:
   - Strategy flag (`PROG_CONDITIONAL_1X` default; `PROG_STRICT_2X` v0.1 compatible; `PROG_OFF` keep):
     - Calculate `nextKg` via `WeightModel` (1 step up for normal; 1 step down toward `0` for `assisted`).
     - Guards: `0 kg` bodyweight (Reason 9), `> 10%` effective-load jump or `> maxKg` (Reason 10), inconsistent step (Reason 11) -> keep.
     - Effective load = `bodyKg - kg` for `assisted`, else `kg`.
     - If `PROG_CONDITIONAL_1X`:
       - If `|nextKg - kg| * 100 <= effLoad * 5` (`<= 5%` jump) -> **immediate bump on 1st completion** (`nextKg x minReps` all sets, Reason 2)!
       - If `> 5%` jump -> require **2 consecutive matching `maxReps` completions** (1st time: Reason 8 keep; 2nd consecutive: Reason 2 bump)!
     - If `PROG_STRICT_2X`: always require 2 consecutive matching completions (v0.1 exact parity).
4. Pure integer arithmetic (no floats, no heap arrays), O(1) working memory, fully unit-tested against all `docs/03` §3 checklist cases!

## Module 2: 54-Exercise Catalog + Swap Graph + 2-Step Muscle-Group Add + Flexible Session Editing (`<= 3,200 B` fg, `<= 1,180 B` RAM)

1. **Expand `data/seed-v2.json` & `data/exid.lock.json` (`seedRev = 5`, 21 -> 54 exercises)**:
   - **NEVER change or reassign any existing `exId` `0..21`** (keep `exId 1` unused as locked!) and keep all 6 existing routines & 19 seed histories intact!
   - Add 33 well-chosen Korean gym exercises (`exId 22..54`, total **54 exercises**, 8–10 per each of the 6 muscle groups `가슴`, `등`, `하체`, `어깨`, `팔`, `코어`) with accurate equipment (`barbell` 20kg base `5/10/2.5`, `dumbbell` 1kg uniform `1/2/5`, `pin` 5/10/1 + `matrix-wire-10lb` for wire/cable machines, `plate_heavy` `10/5/2.5`, `assisted`, `bodyweight`, `timed`) and curated Top 3–4 `swaps` IDs per exercise (including PRD example `인클라인 벤치프레스 -> [인클라인 덤벨 프레스, 인클라인 머신 프레스, 벤치프레스, 딥스]`).
   - Run `python3 tools/seedgen.py --write` (and verify `--check`) keeping `catBin`, `rtBin`, `names0..5` compact (`<= 15` exercises per muscle group!). Keep `Catalog._names` dynamically scoped to active session slots + active muscle group only so RAM stays tiny!
2. **Flexible Session Editing (`source/plugins/SessionEdit.mc` or cleanly wired route)**:
   - **`SWAP_EXERCISE` (`HOLD BACK` -> `현재 운동 대체`)**: Displays up to 4 curated swap candidates (with their names prefetched in Warm task). Selecting one preserves any already-completed sets on the old slot and moves/replaces remaining uncompleted sets onto the swapped exercise, preloading its L2 history (`Progression`) via `TaskQueue`!
   - **`ADD_EXERCISE` (`HOLD BACK` -> `다른 종목 추가`)**: 2-step flow:
     - Step 1: 6 muscle groups sorted with **today's routine muscle groups pinned to the top**!
     - Step 2: 8–10 exercises inside the selected muscle group (lazy-loading only that 1 group's name chunk!). Adding an exercise already in the session appends 1 set; adding a new exercise creates a new slot (within 16-slot / 60-set caps) with L2 history preloaded.
   - **`ADJ_SET_COUNT` (`HOLD UP` -> `세트 수 변경`)**: Adjust main set count `±1` (`completedMain <= count <= 20`, total session sets `<= 60`) cleanly in-place inside `SessionStore`.
   - **`COMMIT_ROUTINE` (`SCR_SUMMARY` -> `기본 루틴 업데이트`)**: Track a routine-modified flag when today's session altered exercise order, set counts, swaps, or additions; expose 1-click `기본 루틴 업데이트` on `SCR_SUMMARY` that persists a compact routine overlay in `ProfileStore` (without breaking existing schema/recovery!).

## Module 3: `.FIT` 7B LAP + 4B SESSION Pipe & High-HR Warning Badge (`<= 1,900 B` fg, `<= 1,500 B` RAM)

1. **`resources/fit/fitcontributions.xml` & `manifest.xml`**:
   - Copy the exact compile-verified `<fitContributions>` XML from `docs/16-FIT-SCHEMA-AND-REPORT.md` into `resources/fit/fitcontributions.xml`.
   - Add `<iq:uses-permission id="Fit"/>`, `<iq:uses-permission id="FitContributor"/>`, and `<iq:uses-permission id="Sensor"/>` to `manifest.xml`.
2. **`source/plugins/FitSink.mc`**:
   - Implement the exact 7B LAP + 4B SESSION contract in `docs/16-FIT-SCHEMA-AND-REPORT.md`:
     - `ex_id` (`UINT16`, field 0), `set_num` (`UINT8`, field 1: `(kind << 6) | setIndex`), `weight_x10` (`UINT16`, field 2, `0xFFFF` unset/bodyweight), `reps_or_sec` (`UINT16`, field 3, **`0xFFFF` = undo tombstone**), `sess_id` (`UINT32`, field 4 = `startEpoch` preserved across crash/resume!).
     - Cold session creation AFTER first frame via `TaskQueue`.
     - **Delayed commit**: buffer 1 pending completion on `EV_SET_DONE`; commit at earliest of `10,000 ms`, `ENTER_SET`, next `COMPLETE_SET`, or `FINISH_SESSION`. Undo before commit simply drops buffer (0 FIT writes!); Undo after commit queues a tombstone (`0xFFFF`) honoring `FIT_MIN_GAP_MS = 1500` via `Scheduler` (`SL_FIT` / `SL_TASK`).
     - On `FINISH_SESSION`: drain eligible LAPs -> `stop()` + `save()` + null all handles. On `DISCARD_SESSION`: `stop()` + `discard()` + null handles. On `onStop`: commit immediately-eligible LAP (honoring gap) + `stop()` + `save()` part 1!
     - Provide clean `(:test)` fake sink injection so unit tests verify every delayed-commit, undo, re-completion, gap-deferral, and resume `sess_id` edge case without needing real FIT hardware!
3. **`source/plugins/HrSource.mc`**:
   - Enable `Sensor.SENSOR_HEARTRATE` during active sessions (`Sensor.setEnabledSensors`), disable on exit/idle. **NEVER call `enableSensorEvents` (lint L7)!**
   - Poll `Sensor.getInfo().heartRate` inside existing ticks/inputs.
   - Hysteresis state machine: `>= 165 bpm` -> `hrAlert = true`, `<= 160 bpm` -> `hrAlert = false`. Emit `CM_HR` (rerender) ONLY when alert state changes or while active HR badge is visible & bpm changed! Expose `hrAlert` & `hrBpm` to `ViewModel` (`0px` hidden when false).

## Module 4: 2 Cardio Modes (`source/plugins/CardioEngine.mc`) (`<= 2,000 B` fg, `<= 300 B` RAM)

Add 2 lightweight cardio entries at the bottom of `SCR_HOME` (`인터벌 러닝`, `인클라인 워킹`), sharing the single `Scheduler`, `Feedback`, `ViewModel`, and `MainView`:
1. **인터벌 러닝 (Interval Running)**:
   - Setup screen: 3 built-in presets (e.g. `1분 질주 / 1분 회복 x 8`, `30초 질주 / 90초 회복 x 10`, `2분 질주 / 1분 회복 x 6`) + custom `UP/DOWN` round/interval adjustment.
   - Run state (1Hz shared tick): Run/Rest phase countdown, current round `3/8`, optional HR display, Garmin-standard haptics (`start 120ms`, `3-2-1 warn 80ms`, `phase switch 2x 250ms/430ms`), `START` pause/resume (0Hz when paused), paused `BACK` finish -> summary -> `SCR_HOME`.
2. **인클라인 워킹 (Incline Walking)**:
   - Setup screen: target duration (`UP/DOWN` ±5 min, default 30 min).
   - Run state (1Hz shared tick): elapsed/remaining timer, `UP/DOWN` toggles HR display ON/OFF (reuses `HrSource`), `START` pause/resume, paused `BACK` finish -> summary -> `SCR_HOME`.
3. Optional FIT recording toggle (off by default per PRD: cardio FIT is optional, never forced) or cleanly scoped so strength buffers and cardio buffers never inflate concurrent RAM.

## Verification Gates (NO Simulator GUI)

1. `python3 tools/seedgen.py --check` -> **PASS** (54 exercises, 6 routines, 19 histories, valid lockfile & swaps)
2. `python3 tools/lint.py` -> **0 violations** across all files!
3. Add comprehensive `(:test)` unit tests for ALL 4 modules (`ProgressionTest`, `SessionEditTest`, `FitHrTest`, `CardioTest`), adding `test-d.jungle` (`:suiteD`) as needed so **EVERY test PRG is `<= 115,000 B` foreground**, and register every test name in `tools/run_tests.py` `SUITES` + `tools/build.sh`!
4. Compile ALL targets (`release`, `profile`, `test*`, `canary`) with **0 warnings** and report exact Foreground Code / Data / Total table proving:
   - `release <= 85,000 B`
   - `profile <= 88,000 B`
   - Every test target `<= 115,000 B`
5. Also run `python3 -m unittest discover -s tools -p test_fit_report.py -v` to confirm `tools/fit_report.py` still passes 14/14 against the expanded 54-exercise `data/seed-v2.json`!
