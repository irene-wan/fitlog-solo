# PM Brief W2-FINAL: Structural Compaction (`release <= 85,000 B`, `profile <= 88,000 B`) + Phase 2 Audit P1/P2 Fixes

- **Owner**: OpenAI Codex (`gpt-6.2-sol`, `xhigh`)
- **Context**: Independent Phase 2 cross-audit (`docs/17-PHASE2-CODEX-AUDIT.md`) confirmed all core algorithms (`Progression`, 54-ex catalog/swaps, 7B FIT layout, HR/Cardio) are solid, and issued **NO-GO** solely due to:
  - **[P0]** `release = 91,440 B` (`+6,440 B` over `85,000 B`) and `profile = 94,306 B` (`+6,306 B` over `88,000 B`).
  - **[P1]** `FitSink.mc:94` failure handling (silently drops failed LAPs/part close).
  - **[P2 × 6]** Edge cases documented in `docs/17-PHASE2-CODEX-AUDIT.md` §4.

## Why Previous Micro-CSE Only Saved 1.4 KB -> Go Structural Now!

Previous compaction kept **all 29 separate Monkey C modules** and **~50 trivial 1-line wrapper getters** intact. In Monkey C bytecode, every module and every small function costs fixed prolog/epilog/symbol-table bytes AND every cross-module call emits extra `getm + getv` instructions!

### Structural Compaction Strategy (Target: `-7,500 B` to `-10,000 B` -> `release <= 84,500 B`, `profile <= 87,500 B`)

Apply these high-leverage structural consolidations FIRST (keeping every module strictly `<= 230` members, `tools/lint.py` **0 violations**, and **ZERO hot-path latency regression**):

1. **Collapse trivial 1-line wrapper functions in `SessionStore` (`8,760 B`) & `Catalog` (`4,402 B`) & `ProfileStore` (`3,274 B`)** (est. **`-2,500 B` to `-3,500 B`**):
   - Replace dozens of 1-line buffer getter/setter functions (`nSlots()`, `nSets()`, `curSlot()`, `curSet()`, `h8()`, `p8()`, `slEx()`, `slN()`, `slFirst()`, `stSlot()`, `stStatus()`, `stFlags()`, etc.) in cold/warm callers with direct `SessionStore.buf[...]` / `Bytes.u16(...)` / indexed helper calls (or a single compact parameterized getter if smaller). Keep `SessionStore` validation (`_bounds`/`validate`) and structural ops (`insertSet`/`eraseUnrecorded`) tight and loop-unified!
   - Deduplicate `Catalog` field getters (`equip`, `muscle`, `isTimed`, `isAssisted`, `tableId`, etc.) into compact direct `cat[ex * REC + off]` reads where cheaper in bytecode.
2. **Consolidate tiny single-caller modules (29 modules -> ~16 cohesive modules)** (est. **`-2,000 B` to `-3,000 B`**):
   - Merge `RawHold` (`847 B`) directly into `InputAdapter` (`source/ui/InputAdapter.mc`).
   - Merge `Clocks` (`240 B`) + `TaskQueue` (`274 B`) + `EventBus` (`~100 B`) + `Lifecycle` (`865 B`) cleanly into `Scheduler` / `Dispatcher` (all live in `source/app/`, respecting `tools/lint.py` rules L1–L11!).
   - Merge `Progression` (`1,222 B`) directly into `Planner` (`source/core/Planner.mc`) so they share L2 traversal and helper logic with zero cross-module overhead.
   - Merge `SessionEdit` (`3,699 B`) cold editing helpers directly into `SessionCore` (or keep `SessionCore` + `SessionEdit` deduplicated if member count nears `230` — check member count!).
   - Keep `tools/lint.py` 100% happy (do NOT weaken any Zero-Lag lint rule L1–L11 — if a merged file moves an allowed path like `Scheduler`/`Persistence`/`Preloader`, keep strict module isolation: `core/` stays 100% pure with NO `WatchUi`/`Application`/`Storage`/`Timer`; `Storage`/`loadResource` stays ONLY in `Persistence`/`Preloader`; `new Timer.Timer()` stays ONLY in `Scheduler`!).
3. **Unify `ViewModel` (`8,476 B`) + `UiState` (`4,205 B`) + `Wireframe` (`2,320 B`)** (est. **`-2,200 B` to `-3,000 B`**):
   - Consolidate list/menu/swap/muscle-group/cardio/summary row building in `ViewModel` into ONE compact row builder helper (instead of 7 parallel screen branches repeating `title`, `rows`, `detail`, `cursor` boilerplate).
   - Compact `UiState` menu/overlay builders (data-driven item arrays instead of repetitive push/if chains).
   - Simplify `Wireframe` redundant draw branches and static Korean string duplicates (also shaves `Data: 9,577 B` -> `<= 8,800 B`!).
   - **CRITICAL**: Keep `ViewModel._work` and `Wireframe._work` hot number-tap path allocation-free and `<=` current instruction count!
4. **Tighten `Preloader` (`4,435 B`) + `Persistence` (`3,901 B`) + `HistoryCodec` (`2,912 B`) + `FitSink` (`2,242 B`) + `CardioEngine` (`2,090 B`)** (est. **`-1,500 B`**):
   - Unify A/B read/write/commit boilerplate and cold `Preloader` stage table.
   - Share `CardioEngine` Interval & Incline timer/summary logic cleanly.

> **Verify after each structural step** with `./tools/build.sh release --no-gates` so you immediately see real multi-KB drops! Do NOT stop until BOTH `tools/build.sh release` (`<= 85,000 B`) AND `tools/build.sh profile` (`<= 88,000 B`) PASS cleanly!

## Fix ALL Audit P1 & P2 Items (`docs/17-PHASE2-CODEX-AUDIT.md`)

1. **[P1] `FitSink.mc:94` — Preserve failed FIT writes & surface unsuccessful part closes**:
   - Do NOT reset cursor/pending tombstone or call `end(true)` on a false/throwing `start()` or `addLap()`. Retain ordered unwritten LAPs/tombstones until acknowledged.
   - Check return values/exceptions of `stop()`, `save()`, `discard()` in `closePart()`, track a separate non-blocking FIT warning flag (`fitWarn`), and safely release/guard unclosed session handles while letting local workout history save & finish cleanly.
2. **[P2] `SessionCore.mc:511` — Release pending FIT LAP on fresh `A_TIMED_START`**:
   - When starting a fresh timed set (e.g., appended from `ALL_DONE` -> `PH_TIMED_PREP`), emit `EV_ENTER_SET` so any buffered 10s-delayed FIT LAP commits immediately (without firing on pause->resume!).
3. **[P2] `SessionEdit.mc:143` — Honor saved `W1` warmup pin on ADD/SWAP new slot**:
   - When adding or swapping in an exercise with a saved `warmupPin` (and spare capacity within 60 sets), insert W1 just like `Planner` does; when merging into an existing slot, preserve its existing warmup.
4. **[P2] `SessionStore.mc:548` — Preserve pending `REST_PIN` owner when its slot is removed**:
   - Store/retain pending `REST_PIN` by `exId` (not transient slot index that disappears when Set Count removes the slot) so transient profile write retries never lose a confirmed rest pin.
5. **[P2] `Dispatcher.mc:150` — Yield frame before HR poll, Cardio START haptics, and Summary routine copy**:
   - Move confirmed-key `HrSource` poll, Cardio START haptics, and Summary `COMMIT_ROUTINE` profile-image copy to post-frame `Scheduler` slots (retaining routine update dirty state until write outcome is confirmed) so input-to-draw stays pure!
6. **[P2] `Dispatcher.mc:119` — Consume boundary key racing Cardio final deadline**:
   - If `tick()` transitions Cardio into `SUMMARY` during a key callback at/after final deadline, consume that key so the user sees the summary instead of accidentally dismissing it on the same press.
7. **[P2] `Dispatcher.mc:303` — Keep FIT & HR inactive when booted strength snapshot is locked (`ERR_FUTURE`)**:
   - Include the session lock check in the strength service activation predicate so a locked mixed-version boot never opens/saves a FIT recording or enables HR sensor.

## Verification Gates (NO Simulator GUI)

1. Add focused regression tests covering the 1 P1 + 6 P2 fixes above, keeping ALL test PRGs (`test`, `test-b`, ..., `canary`) strictly **`<= 115,000 B`** foreground and registered in `tools/run_tests.py`!
2. `python3 tools/seedgen.py --check` -> **PASS** (54 exercises, 6 routines, 19 histories, lockfile intact)
3. `python3 tools/lint.py` -> **0 violations** (do NOT relax L1–L11!)
4. `python3 -m unittest discover -s tools -p test_fit_report.py -v` -> **14 / 14 PASS**
5. **`tools/build.sh release`** (`<= 85,000 B`), **`tools/build.sh profile`** (`<= 88,000 B`), all `test*` targets (`<= 115,000 B`), and `canary` -> **ALL PASS WITH 0 WARNINGS AND ALL SHELL SIZE GATES PASSING!**
6. Report exact Before vs After Foreground Code / Data / Total table + list of all new regression test names.
