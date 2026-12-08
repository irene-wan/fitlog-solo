# PM Brief W2-2A1: FR55 Compaction Pre-Gate, Remaining P1/P2 Polish, Test Split & Contract Sync

- **Owner**: OpenAI Codex (`gpt-6.2-sol`, `xhigh`)
- **Scope (File Ownership — ZERO overlap with Track 2B/2C)**:
  - `source/**`, `source-perf/**`, `test/**`, `*.jungle`, `tools/run_tests.py`, `docs/10-V2-PHASE1-CONTRACT.md`
  - Do NOT edit `docs/15-*`, `docs/16-*`, `reference/v2-ui-design-v3.html`, `tools/fit_report.py`, or `tools/test_fit_report.py`.
  - Do NOT launch Connect IQ Simulator or run `tools/run_tests.py` (PM runs simulator tests once centrally after build succeeds).
  - Do NOT touch `/Volumes/GARMIN` or run `git commit`.

## Context & Hard Gates (From `docs/14-RUN4-M3-SIGNOFF-AUDIT.md`)

Run 4 real-FR55 telemetry proved:
- Single-tap & rapid-tap feel PASSED by user (`early=1` weight 1-tap `162 ms`, reps `152 ms`, SHA-256 `12 ms`, 0 crashes).
- **Critical Blocker for Phase 2**: Real FR55 peak `usedMemory` hit **`108,616 B / 126,992 B`** (85.5%, only `1,384 B` below the `110,000 B` ceiling!).
- **Mandatory Pre-Gate before adding Phase 2 features**:
  1. Compact `profile` foreground from `85,792 B` -> **`<= 79,635 B`** (`-6,000 B+` code/data savings), and `release` foreground from `82,712 B` -> **`<= 76,500 B`**.
  2. Shave **`>= 4,600 B`** of concurrent runtime heap/stack so real FR55 peak drops toward **`<= 98,000 B`** (leaving clean `>= 11 KB` headroom for Phase 2's `<= 8,500 B` foreground + `<= 2,500 B` concurrent RAM).
  3. **ZERO hot-path speed regression**: NEVER sacrifice W2D Zero-Lag speed (`Dispatcher.press`, `SessionCore._adj*`, `DualAnchor`, `ViewModel._work`, `Wireframe._work`). Keep `t_logic` / `t_vm` / `t_dc` equal or faster!

## Task 1: Bytecode & Runtime RAM Compaction (Execute `docs/14` §4 Priorities 1–4)

1. **UI / ViewModel / UiState / Wireframe / TextCache** (target `-2,000 B+` fg, `-480 B+` RAM):
   - Deduplicate string formatting / model init / list & workout helper paths across `ViewModel.mc`, `UiState.mc`, `Wireframe.mc`.
   - Compact `TextCache` from 24 generic LRU slots -> lean 8-slot cache with bit-packed `(id, font, w, h)` key (preserving 0 `fitTextToArea` calls on hot number taps!).
   - Clean up redundant `setColor` / `header` re-assignments in `Wireframe.mc` / `ViewModel.mc`.
2. **Cold Persistence / Preloader / SessionStore / HistoryCodec / Bytes** (target `-2,200 B+` fg, `-1,200 B+` RAM):
   - Consolidate A/B candidate validation & generation selection helpers, `bootStep()` routing, and L2 iteration/validation.
   - Compact `Bytes._crcTbl` (256 Number slots -> packed `512 B` `ByteArray` lookup, `-768 B` RAM, preserving Schema 2 CRC-16 read fallback & zero-copy Schema 3 SHA-256!).
   - Bit-pack `SessionStore` validation `seen` tables (`61B + 256B` -> `8B + 32B`, `-277 B`).
   - Avoid intermediate `155 B` record buffer copy in `HistoryCodec` L2 upsert when writing directly to destination buffer.
3. **Core & Test-Hook Isolation** (target `-1,800 B+` fg):
   - Deduplicate cold/warm branches in `SessionCore`, `DualAnchor`, `WeightModel`, `Planner` WITHOUT adding call overhead to hot tap paths.
   - Cleanly share `DualAnchor.recommend()` / `derive()` pure branch without mutating+restoring buffer flags if cleaner and smaller.
   - Isolate test-only hooks (`Persistence.fake*`, `Scheduler.onTestSlot`/counters, `TextCache.calls`, etc.) using `(:test)` / `test/` (or `source-test/` overlay in test `.jungle`s!) so `release` and `profile` builds carry **0 bytes** of test scaffolding!
   - Compact `WeightModel` table cache (`<= 32` Number slots -> packed `ByteArray` or direct u16 reads from `Catalog` if smaller & equally fast).
4. **Profile Ring & Resident Resources** (`-1,824 B+` in `profile`, active-scoped names):
   - Reduce `source-perf/profile/Perf.mc` ring buffer from `192 x 19B` -> `96 x 19B` (`-1,824 B` immediate RAM savings in `profile`!) while keeping `lost` counter and hide/stop-only drain.
   - Scope `Preloader` temporary Base64/decoded blobs so they drop references immediately after each cold step, and keep `Catalog._names` scoped cleanly without retaining unneeded groups.

## Task 2: Fix Remaining P1 & P2 Findings (from `docs/14` & `docs/11`)

Fix every item cleanly with focused regression tests:
1. **`docs/14` [P2] `ViewModel.mc:396`**: When weight is `KG_UNSET` (`0xFFFF`) in `SCR_WORK` weight-edit mode, display `미설정` instead of `6553.5 kg`.
2. **`docs/14` [P2] `Dispatcher.mc:265`**: Handle simultaneous `UP` + `DOWN` before `HOLD UP` (`onMenu`) cleanly so `UP` preview is not stranded uncommitted/unrolled-back.
3. **`docs/14` [P2] `source-perf/profile/Perf.mc:76`**: Exclude no-op boundary taps (`inputCancel` path) from polluting frame `action` and `t_logic`.
4. **`docs/11` [P1] `Preloader.mc:326`**: In `planStep()`, distinguish empty L2 vs transient read error / future-schema L2 (retry or guard cleanly instead of silently starting with wiped defaults).
5. **`docs/11` [P1] `Persistence.mc:176`**: Ensure a persistent `REST_PIN` profile write fault cannot starve/deadlock `FINISH_SESSION` or `DISCARD_SESSION` (keep intent journal/error reporting while letting session/history close cleanly).
6. **`docs/11` [P1] `SessionCore.mc:625 & 768`**:
   - When `REST_PIN` extends an already-expired rest back into active countdown, cancel any pending remaining expiry vibration pulses.
   - When a restored session had invalid RTC (`SLEEP` fallback), `REST_PIN` updates the saved rest setting while keeping active rest in `SLEEP` (don't resurrect phantom 1Hz ticks).

## Task 3: Test Suite Split (`<= 115 KB` per test target)

- Currently `test-b.jungle` is `122,573 B` (93.5% — only `8.5 KB` from 128 KB!).
- Split cleanly into 3 test targets (e.g. `test.jungle` `:suiteA`, `test-b.jungle` `:suiteB`, `test-c.jungle` `:suiteC`) + `canary.jungle`, each **strictly `<= 115,000 B` foreground**, so Phase 2 has ample test headroom!
- Update `tools/run_tests.py` (`SUITES` + build/run orchestration) and `tools/build.sh` so `python3 tools/run_tests.py` runs ALL suites (`:suiteA` + `:suiteB` + `:suiteC`) and `--canary` verifies canary failure cleanly.
- Add regression tests for all Task 2 fixes and register them in `tools/run_tests.py`.

## Task 4: Sync `docs/10-V2-PHASE1-CONTRACT.md`

Update `docs/10-V2-PHASE1-CONTRACT.md` to reflect shipped M3 ground truth:
- SessionStore Schema 3 (`Toybox.Cryptography.Hash` `HASH_SHA256`, `1,240 B` zero-copy, ~12 ms FR55) + Schema 2 CRC-16 read-only fallback.
- `HOLD START` removed (`START` fires immediately on `onSelect()`; workout exit via `HOLD UP -> 운동 종료`).
- `onKeyPressed` instant preview + atomic rollback (Resume Gate excluded).
- `seedRev = 4` weight rules (`EQ_DUMBBELL` uniform 1kg `1/2/5`, `EQ_BARBELL` 20kg base `5/10/2.5`, `matrix-wire-10lb` for wire pin-load exercises, `EQ_PIN` `5/10/1`, `EQ_PLATE_HEAVY` `10/5/2.5`).
- Real FR55 hardware metrics (`run4` baseline + compacted targets, `totalMemory = 126,992 B`, runtime peak target `< 110,000 B`, `t_dc` p95 `<= 110 ms`) & 3-way split test suites.

## Task 5: Local Static & Build Verification (NO Simulator)

Run and report exact before/after numbers:
1. `python3 tools/seedgen.py --check`
2. `python3 tools/lint.py` (0 violations!)
3. Compile ALL targets (`release`, `profile`, `test`, `test-b`, `test-c`, `canary`) with 0 warnings and show a crisp Before vs After Foreground Code / Data / Total table proving `profile <= 79,635 B`, `release <= 76,500 B`, and every test target `<= 115,000 B`.
