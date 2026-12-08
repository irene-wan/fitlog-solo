# PM Brief W2-2A3: Phase 2 Bytecode & Data Compaction (`release <= 85,000 B`, `profile <= 88,000 B`)

- **Owner**: OpenAI Codex (`gpt-6.2-sol`, `xhigh`)
- **Context**: All 4 Phase 2 modules just passed **66 / 66 FR55 unit tests across 13 PRGs + Canary PASS + 14 / 14 PC `.FIT` tests + 0 lint violations + 0 compiler warnings**!
- **Only remaining blocker before Wave 3 UI integration & real-watch Phase 2 verification**:
  - Current `release`: **`92,801 B`** (`83,302 B` code + `9,499 B` data) -> **HARD GATE: `<= 85,000 B`** (`-7,801 B` required!)
  - Current `profile`: **`95,635 B`** (`85,926 B` code + `9,709 B` data) -> **HARD GATE: `<= 88,000 B`** (`-7,635 B` required!)
  - Real FR55 `totalMemory = 126,992 B`. At `95.6 KB` profile + `~21 KB` runtime heap/stack (`~117 KB`), real-watch `ActivityRecording` / `Storage.setValue` / seed unpack spikes risk OOM. Dropping foreground by `-8 KB+` brings real FR55 peak safely under `< 110,000 B`!

## Non-Negotiable Constraints

1. **ZERO feature removal**: Keep 100% of Phase 1 + Phase 2 features intact (`Progression.mc` conditional 1x & strict 2x, 54-exercise catalog, Swap, 2-Step Add, Set Count editing, 1-Click Routine Update, 7B LAP + 4B SESSION `FitSink.mc`, `HrSource.mc` `>=165` hysteresis, `CardioEngine.mc` Interval Running & Incline Walking, `seedRev=5`, Schema 3 SHA-256 + Schema 2 CRC-16 fallback).
2. **ZERO Zero-Lag hot-path regression**: Keep `Dispatcher.press`, `SessionCore._adj*`, `DualAnchor`, `ViewModel._work`, `Wireframe._work` allocation-free, I/O-free, and equally fast.
3. **All `tools/lint.py` rules = 0 violations**, `tools/seedgen.py --check` PASS, 0 compiler warnings, `tools/test_fit_report.py` 14/14 PASS.
4. **Do NOT launch Connect IQ Simulator or run `tools/run_tests.py`** (PM runs all simulator suites centrally after build passes!). Do NOT touch `/Volumes/GARMIN` or `git commit`.

## Measured Module Breakdown (`bin/release/FITSOLO2.prg.debug.xml`, 83,301 PC bytes + 9,499 data bytes)

| Module Cluster | Current PC Bytes | Target Savings | Concrete Compaction Levers |
|---|---:|---:|---|
| `SessionCore` (10,038) + `SessionStore` (8,760) + `SessionEdit` (3,699) | **22,497 B** | **-2,600 B+** | Merge duplicate slot/set scan loops, collapse thin getter/setter wrappers across `SessionStore`/`SessionCore`/`SessionEdit`, share slot-index/phase transition helpers (cold/warm paths only; keep hot `_adj*` fast!). |
| `ViewModel` (8,476) + `UiState` (4,205) + `Wireframe` (2,320) | **15,001 B** | **-2,200 B+** | Unify list/menu/swap/muscle-group/cardio ViewModel population through one compact row-builder helper; merge redundant string formatting & state checks; streamline `Wireframe` list/workout/cardio shared drawing primitives. |
| `Catalog` (4,402) + `ProfileStore` (3,274) + `Preloader` (4,435) + `Persistence` (3,901) + `HistoryCodec` (2,912) | **18,924 B** | **-1,800 B+** | Deduplicate cold binary read/write/bounds-check loops; unify `ProfileStore` overlay & warm-pin encoding helpers; collapse `Preloader` step dispatch overhead and single-use helper wrappers. |
| `Dispatcher` (5,399) + `FitSink` (2,242) + `CardioEngine` (2,090) + `Planner` (1,945) + `Keymap` (1,506) | **13,182 B** | **-1,500 B+** | Consolidate `Dispatcher` cold/edit/cardio routing branches; tighten `FitSink` field setup & pending/tombstone state encoding (preserving 100% of `docs/16-FIT-SCHEMA-AND-REPORT.md` contract!); share `CardioEngine` Interval/Incline timer & screen state; merge `Planner`/`Progression` overlapping helpers. |
| **Static Data & Symbol Overhead** (`Data: 9,499 B`, module/function metadata) | **9,499 B** | **-800 B+** | Audit why Data grew from `7,750 B` -> `9,499 B` (`+1,749 B`): consolidate duplicated Korean string literals, replace verbose per-branch static tables with compact packed arrays/strings, merge tiny single-caller helper modules (`RawHold` 847B -> into `InputAdapter`, `Lifecycle` 865B / `TaskQueue` 274B / `Clocks` 240B where clean without violating lint L1–L11 or module member limit `<= 253`!). |

> **Monkey C Tip**: Each separate `module` and `function` incurs symbol-table + call-site overhead in BOTH Code and Data, while Monkey C caps members per module at `253`. Consolidating tiny 1-caller modules (like `RawHold` into `InputAdapter`, `TaskQueue`/`Clocks` into `Scheduler`/`Dispatcher` if lint-clean, or `Planner` + `Progression`) and collapsing trivial 1-line wrapper functions (in cold/warm paths) yields huge, clean, maintainable byte savings without hurting readability or speed!

## Bonus Cleanup: Re-Pack Test Suites

Once `release <= 85,000 B` and `profile <= 88,000 B`, every test PRG automatically gains ~8 KB of headroom! Re-consolidate `test*.jungle` + `tools/run_tests.py` from 13 tiny PRGs down to **4–6 clean suites** (each strictly `<= 115,000 B` foreground, running ALL 66+ tests + standalone canary) so simulator test runs are 2–3x faster too!

## Deliverables & Verification (NO Simulator)

1. `python3 tools/seedgen.py --check` -> **PASS**
2. `python3 tools/lint.py` -> **0 violations**
3. `python3 -m unittest discover -s tools -p test_fit_report.py -v` -> **14 / 14 PASS**
4. `tools/build.sh release`, `tools/build.sh profile`, all `test*` targets, and `canary` -> **ALL PASS with 0 warnings AND `tools/build.sh` size gates passing (`release <= 85,000 B`, `profile <= 88,000 B`, every test target `<= 115,000 B`)**!
5. Report exact Before vs After Foreground Code / Data / Total table across `release`, `profile`, and all test targets.
