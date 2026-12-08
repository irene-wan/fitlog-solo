# PM Brief W2-AUDIT: Independent Phase 2 Cross-Audit (Correctness, FIT Contract, FR55 RAM Safety)

- **Owner**: OpenAI Codex (`gpt-6.2-sol`, `xhigh`, `$review-agent`)
- **Mode**: **Read-only code audit + Markdown report ONLY** (`docs/17-PHASE2-CODEX-AUDIT.md`). Do NOT edit `source/`, `test/`, `data/`, `resources/`, or `tools/`, and do NOT launch Connect IQ Simulator.

## Scope (Auditing All 4 Phase 2 Modules + Compaction Changes Since `bde4e7a`)

1. **`Progression.mc` & `Planner.mc`** (against `docs/03-RECOMMENDATION-POLICY.md` & `docs/06` §4-3):
   - Conditional 1x (`<= 5%` jump) vs 2x consecutive (`> 5%` jump), `PROG_STRICT_2X` / `PROG_OFF`, `assisted` effective load (`bodyKg - kg`) & reverse step down, all-skipped latest session protection (never pull older pre-skip success!), config mismatch, mixed weight, `0 kg` bodyweight, timed, `> 10%` jump guard, `step` mismatch, lowest-rep `+1` front-set tie-break, and compatibility with existing 19 seed histories.
2. **54-Exercise Catalog (`data/seed-v2.json`, `data/exid.lock.json`, `Catalog.mc`, `ProfileStore.mc`) & `SessionEdit.mc`**:
   - Verify ZERO mutation/reassignment of `exId 0..21` (`exId 1` still unused), all 6 routines & 19 seed histories preserved, valid swap IDs, equipment presets (`EQ_DUMBBELL` 1kg uniform `1/2/5`, `EQ_BARBELL` 20kg base `5/10/2.5`, `matrix-wire-10lb` on wire pin-load machines, `EQ_PIN` `5/10/1`, `EQ_PLATE_HEAVY` `10/5/2.5`).
   - Audit `SWAP_EXERCISE` (completed sets preserved on old slot, remaining sets moved cleanly, L2 preloaded, `DualAnchor`/undo/finish integrity), `ADD_EXERCISE` (2-step muscle-group sorting with today's groups first, duplicate exercise appends 1 set, 16-slot / 60-set caps), `ADJ_SET_COUNT` (never deletes completed sets, `<= 20` main sets / `<= 60` total), `COMMIT_ROUTINE` (overlay schema, A/B recovery, future-version protection, interaction with existing `REST_PIN` & `warmupPins`).
3. **`FitSink.mc` & `resources/fit/fitcontributions.xml` & `manifest.xml`** (against `docs/16-FIT-SCHEMA-AND-REPORT.md`):
   - Byte-for-byte schema match (`ex_id u16`, `set_num u8` `(kind << 6) | setIndex`, `weight_x10 u16` `0xFFFF` unset/bodyweight, `reps_or_sec u16` `0xFFFF` tombstone, `sess_id u32` `startEpoch` across crash/resume).
   - Delayed commit timing (`10,000 ms` / `ENTER_SET` / next `COMPLETE_SET` / `FINISH_SESSION`), `FIT_MIN_GAP_MS = 1500` enforcement, Undo before vs after commit, re-completion after Undo, `onStop` part save, handle release (`null`) on finish/discard, and ZERO hot-path I/O / ZERO input-callback latency regression.
   - Check if `FitSink.mc` handles `set_num` correctly when warmup sets, drop sets, swaps, or set-count edits occur in the same exercise!
4. **`HrSource.mc` & `CardioEngine.mc`**:
   - Zero `enableSensorEvents` (lint L7), sensor cleanly disabled on idle/exit, `>= 165` / `<= 160` hysteresis, zero extra `Timer.Timer`, 0Hz while paused, interval haptics, and complete isolation from strength `SessionStore` / `ProfileStore` (confirm cardio never corrupts or overwrites a paused/resumable strength workout!).
5. **FR55 Runtime Memory Risk (`release 91,440 B`, `profile 94,306 B` vs `totalMemory = 126,992 B`)**:
   - Assess real worst-case FR55 peak RAM for `release` (`91.4 KB` fg, no `Perf` ring) and `profile` (`94.3 KB` fg) during `ActivityRecording.createSession` + 54-ex `catBin`/L1 + L2 read-modify-write + `Storage.setValue` + `COMMIT_ROUTINE`.
   - Give an explicit **GO / CONDITIONAL-GO / NO-GO** verdict for real-FR55 testing and Wave 3 UI integration (`docs/15-V2-UI-VISUAL-SPEC.md`), and list concrete P0/P1 blockers + top structural compaction levers if RAM margin is unsafe.

## Deliverable -> `docs/17-PHASE2-CODEX-AUDIT.md`
Follow our exact audit format:
1. Verdict (`GO` / `CONDITIONAL-GO` / `NO-GO`) + 5-line PM executive summary
2. P0 blockers (must fix before real FR55 Phase 2 install)
3. P1 items (fix before release)
4. P2 / observations & FR55 RAM safety verdict (including exact `release` vs `profile` safety margin & whether `tools/build.sh` foreground limits should stay `85KB/88KB` with structural compaction or be adjusted after real measurement)
5. Regression test blind spots & checklist table
