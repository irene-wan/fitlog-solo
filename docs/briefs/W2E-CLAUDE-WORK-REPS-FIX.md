# PM Brief W2E-B: Fix `SCR_WORK` Recommended-Reps Bug & Sync M3 Contract Doc

- **Owner**: Claude Code (`opus`, `high`)
- **Required Skills / Discipline**: Use `/diagnosing-bugs` and `/tdd`.
- **Constraints**:
  - Do NOT launch Connect IQ Simulator or run `tools/run_tests.py` (PM will run simulator tests centrally after build succeeds).
  - Do NOT touch `/Volumes/GARMIN` or run `git commit` (PM handles commit & watch install).
  - Preserve W2D Zero-Lag hot-path guarantees (0 extra heap allocations, 0 extra timers, 0 storage I/O on key press).

## Task 1: Diagnose & Fix `SCR_WORK` Recommended-Reps Bug (`/diagnosing-bugs` + `/tdd`)

User tested W2D on real Garmin Forerunner 55 and reported:
> "사용도중 기록세션에서 횟수를 늘릴때 추천횟수가 같이 따라서 변경되는문제를 발견했어."
> ("During the logging session (`SCR_WORK`), when increasing reps, the recommended reps also changes along with it.")

Requirements:
1. Trace the exact root cause across `SessionCore`, `DualAnchor`, `ViewModel`, `Dispatcher` (including `onKeyPressed` instant preview & `onKeyReleased` commit paths).
2. Verify intended behavior against `docs/06-V2-PRODUCT-DIRECTION.md` and `docs/07-V2-UX-INTERACTION-SPEC.md`:
   - In `SCR_WORK`, the big center number is the user's live logged reps (`UP`/`DOWN`).
   - The reference / recommendation line (`N회 추천` / target) MUST stay anchored to the set's immutable recommendation for the current set's weight (recomputing ONLY if the user switches to weight-edit mode via `BACK` and changes the set's weight), NEVER mutating when the user adjusts logged reps!
   - Also verify warmup sets, timed sets, and `SCR_PREP` / `SCR_REST` remain 100% correct, and check rollback (`HOLD UP` / `HOLD BACK` / hide) behavior.
3. Add focused unit test(s) reproducing the exact bug first and proving the fix:
   - Keep `test.jungle` (`:suiteA`) and `test-b.jungle` (`:suiteB`) well under FR55 128 KB.
   - Register any new `(:test)` function names in `tools/run_tests.py` `SUITES` so PM's automated test runner executes them.

## Task 2: Sync `docs/10-V2-PHASE1-CONTRACT.md` to Shipped M3 Reality

Update `docs/10-V2-PHASE1-CONTRACT.md` cleanly so Wave 2 agents read accurate ground truth:
- SessionStore Schema 3 (`Toybox.Cryptography.Hash` `HASH_SHA256`, `1,240 B` zero-copy, ~12 ms on FR55) + Schema 2 CRC-16 read-only fallback.
- `HOLD START` removed — `START` fires immediately on `onSelect()`; workout exit is strictly `HOLD UP (설정) -> 운동 종료`.
- `onKeyPressed` instant preview + atomic rollback for `UP`/`DOWN`/`BACK` (with Resume Gate safety guard).
- `seedRev = 4` weight rules:
  - `EQ_DUMBBELL`: uniform `1 kg` grid, `1 -> 2 -> 5 kg` cycle (`SCR_WORK` `1 kg`).
  - `EQ_BARBELL`: `20 kg` base (`minKg = 200`), `5 -> 10 -> 2.5 kg` cycle (`SCR_WORK` `2.5 kg`).
  - `matrix-wire-10lb`: `[4.5, 9, 14, 18, 23, 27, 32, 36, 41, 45, 50, 54, 59, 64, 68, 73, 77, 82, 86, 91]` applied to wire pin-load exercises (`랫풀다운`, `삼두 운동`, `시티드로우`), `1/2/3칸`.
  - `EQ_PIN` (standard Korean pin machines): `5 -> 10 -> 1 kg`.
  - `EQ_PLATE_HEAVY`: `10 -> 5 -> 2.5 kg`.
- Split test suite contract (`test.jungle` `:suiteA` + `test-b.jungle` `:suiteB` + `canary.jungle`, orchestrated by `tools/run_tests.py`).

## Task 3: Local Build & Static Verification (No Simulator)

Run and report exact outputs:
1. `python3 tools/seedgen.py --check`
2. `python3 tools/lint.py`
3. Compile all 5 `.jungle` targets via `monkeyc` (`release`, `profile`, `test`, `test-b`, `canary`) with 0 warnings and report exact `.prg` byte sizes.
4. Concise summary of root cause, diff, new test names, and doc sync.
