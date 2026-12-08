# PM Brief W2-CLAUDE-COMPACT: Final `-4.6 KB` Phase 2 Bytecode & Data Compaction (`release <= 85,000 B`, `profile <= 88,000 B`)

- **Owner**: Claude Code (`opus`, `xhigh`, `/improve-codebase-architecture`)
- **Context**: All 4 Phase 2 modules + ALL 1 P1 + 6 P2 audit fixes from `docs/17-PHASE2-CODEX-AUDIT.md` are implemented and passing **75 / 75 FR55 unit tests across 6 suites + Canary + 14 / 14 PC `.FIT` tests + 0 lint violations + 0 warnings**!
- **Exact Remaining Gap (ONLY 4.4 KB!)**:
  - Current `release`: **`89,432 B`** (`80,683 B` code + `8,749 B` data) -> **HARD GATE: `<= 85,000 B`** (`-4,432 B` needed!)
  - Current `profile`: **`92,316 B`** (`83,357 B` code + `8,959 B` data) -> **HARD GATE: `<= 88,000 B`** (`-4,316 B` needed!)
  - All 6 test suites (`test`, `test-b`, `test-c`, `test-d`, `test-e`, `test-f`) + `canary` must stay **`<= 115,000 B`** each!

## Non-Negotiable Rules

0. **Fix 1 Regression Test Failure Caught in PM Simulator Run (`SessionCoreTest.timedEarlyAndCorrection`, `:suiteD`)**:
   - Suites A (`11/11`), B, C (`8/8`), and D (`13/14`) ran cleanly except `SessionCoreTest.timedEarlyAndCorrection` failed (likely due to the new `EV_ENTER_SET` emission on fresh `A_TIMED_START` shifting `SessionCore.evN` / `ev[0]` — inspect `test/SessionCoreTest.mc` & `source/core/SessionCore.mc`, and also audit `:suiteE`/`:suiteF` tests for any similar assertion impact!).
1. **ZERO feature or behavior removal**: Keep 100% of Phase 1 + Phase 2 features, ALL 7 audit fixes (`FitSink.fitWarn` + retry preservation, `W1` pin on ADD/SWAP, `H_PIN_OWNER` by exId, post-frame HR/haptics/routine copy, Cardio deadline key consumption, locked-snapshot service guard, timed append FIT release), and ALL 75 unit tests intact!
2. **ZERO Zero-Lag hot-path latency regression**: Do NOT add allocations, extra timers, extra I/O, or extra call depth to `InputAdapter.onKeyPressed`, `Dispatcher.press`, `SessionCore._adjReps`/`_adjWeight`, `DualAnchor`, `ViewModel._work`, or `Wireframe._work`!
3. **ZERO lint relaxation**: `python3 tools/lint.py` MUST pass with **0 violations** (do NOT weaken L1–L11!).
4. **Do NOT launch Connect IQ Simulator or run `tools/run_tests.py`** (PM runs simulator tests centrally!). Do NOT touch `/Volumes/GARMIN` or run `git commit`.
5. **Do NOT redesign visual layout** in `Wireframe.mc` beyond clean code deduplication (Wave 3 will apply `docs/15-V2-UI-VISUAL-SPEC.md` after user review of `v2-ui-design-v3.html`).

## Current Module Bytecode Breakdown (`bin/release/FITSOLO2.prg.debug.xml`, 80,683 code + 8,749 data = 89,432 B)

| Module | Current PC Bytes | Target Trim | Highest-ROI Compaction Opportunities |
|---|---:|---:|---|
| `SessionCore` (+ Store + Edit) | **19,245 B** | **-1,600 B+** | Inspect largest functions in `debug.xml` (`_bounds`, `validate`, `dispatch`, `_complete`, `SessionEdit` swap/add/set-count, `SessionStore` helpers). Merge duplicate slot/set scan loops, collapse redundant cold/warm validation & bounds checks, unify `insertSet`/`eraseUnrecorded`/reindex paths, share `SessionStore` buffer read/write helpers without hurting hot `_adjReps`/`_adjWeight`. |
| `ViewModel` (+ UiState + Keymap + Wireframe) | **18,265 B** | **-1,800 B+** | Unify all list/menu/reorder/swap/muscle-group/cardio-setup/summary row formatting into one shared table-driven helper! Deduplicate Korean literal strings & label construction (also cuts `Data: 8,749 B`!). Simplify `UiState` overlay/menu item builders into compact data/bitmask tables. Deduplicate `Wireframe` list/cardio/header draw boilerplate while keeping `_work` hot path lean. |
| `Catalog` (+ WeightModel + Planner + Progression) | **10,457 B** | **-800 B+** | Merge duplicate catalog record reads, share L2 history inspection between `Planner` and `Progression`, collapse repeated guard checks into shared helpers. |
| `Persistence` (+ Preloader) + `Dispatcher` + `ProfileStore` + `HistoryCodec` + `FitSink` + `CardioEngine` | **23,176 B** | **-1,000 B+** | Collapse cold `Preloader.bootStep` boilerplate, A/B selection/flush repetition, `HistoryCodec` / `ProfileStore` read/write helpers, `FitSink` field-create loop/table, `CardioEngine` shared timer/summary code. |

> **Monkey C Code-Size Gold**: Use `python3` to inspect the top 40 largest `functionEntry` items in `bin/release/FITSOLO2.prg.debug.xml` first! Attack the biggest cold/warm functions systematically and run `./tools/build.sh release --no-gates` after each wave so you track real bytes saved down to **`<= 84,800 B`** (`release`) and **`<= 87,700 B`** (`profile`)!
> **Watch out for Monkey C's 253-member limit per module** — stay safely `<= 230` members per module!

## Verification Gates (NO Simulator)

1. `python3 tools/seedgen.py --check` -> **PASS**
2. `python3 tools/lint.py` -> **0 violations**
3. `python3 -m unittest discover -s tools -p test_fit_report.py -v` -> **14 / 14 PASS**
4. **`./tools/build.sh release`** (`<= 85,000 B` PASS!)
5. **`./tools/build.sh profile`** (`<= 88,000 B` PASS!)
6. **`./tools/build.sh test` through `test-f` and `canary`** -> **ALL PASS with 0 warnings and `<= 115,000 B` each!**
7. Report exact Before vs After Foreground Code / Data / Total table and confirm zero hot-path regressions.
