# PM Brief W2-2C: PC `.FIT` 7B LAP Binary Parser, Progression Report CLI & Schema Contract

- **Owner**: OpenAI Codex (`gpt-6.2-sol`, `high`)
- **Scope (File Ownership — ZERO overlap with Track 2A/2B)**:
  - Create `docs/16-FIT-SCHEMA-AND-REPORT.md`
  - Create `tools/fit_report.py`
  - Create `tools/test_fit_report.py`
  - Do NOT edit `source/`, `source-perf/`, `test/`, `*.jungle`, `data/`, `resources/`, `docs/10..15`, or `tools/run_tests.py`.

## Locked FITLOG v2 `.FIT` Developer-Field Binary Contract

Per `docs/08-V2-ARCHITECTURE.md` §5-9 and `docs/14-RUN4-M3-SIGNOFF-AUDIT.md` §4 (upgrading `reps` to `UINT16` so timed sets >254s like 300s never truncate):

1. **App Identity**:
   - Developer data UUID matches `manifest.xml` (`id` of `FITLOG v2` — read `manifest.xml` to embed exact 16-byte UUID in `developer_data_id` mesg 207!).
   - Sport: `SPORT_TRAINING (10)` / `SUB_SPORT_STRENGTH_TRAINING (20)` (and optional cardio support).
2. **Developer Fields (v2 7B LAP + 4B SESSION)**:
   - `MESG_TYPE_LAP` (global mesg `19`):
     - `field_def_num = 0`, `ex_id`: `UINT16` (`base_type = 0x84`, 2B) — stable catalog `exId` (`0..254`).
     - `field_def_num = 1`, `set_num`: `UINT8` (`base_type = 0x02`, 1B) — `bits 0..5` = 1-based set number (`1..63`), `bits 6..7` = set kind (`0 = main`, `1 = warmup`, `2 = drop`).
     - `field_def_num = 2`, `weight_x10`: `UINT16` (`base_type = 0x84`, 2B) — `kg * 10` (`0xFFFF` = unset/bodyweight).
     - `field_def_num = 3`, `reps_or_sec`: `UINT16` (`base_type = 0x84`, 2B) — reps or seconds (`0..65534`), **`0xFFFF` = undo tombstone**.
   - `MESG_TYPE_SESSION` (global mesg `18`):
     - `field_def_num = 4`, `sess_id`: `UINT32` (`base_type = 0x86`, 4B) — session `startEpoch` used to stitch crash/restart-split `.FIT` files into one logical workout!
   - **Backward compatibility**: If a legacy/6B `.FIT` file defines `field_def_num = 3` as `UINT8` (`base_type = 0x02`, 1B), accept it gracefully with `255` as tombstone!
3. **Deduplication, Merging & Semantics**:
   - Multiple `.FIT` files sharing the same `sess_id` are merged in chronological order (timestamp / file order).
   - Within a logical session, laps with valid `ex_id` are resolved by key `(ex_id, set_num_raw)` using **last-write-wins**:
     - If the final record has `reps_or_sec == tombstone` (`0xFFFF` for UINT16, `255` for UINT8), that set is deleted (undone).
     - If undone and later re-completed with the same `(ex_id, set_num_raw)`, the later non-tombstone record wins.
   - Standard FIT fields also extracted when present: lap `timestamp`, `start_time`, `total_elapsed_time` (ms -> s), `avg_heart_rate`, `max_heart_rate`, session `start_time`, `total_elapsed_time`, `total_calories`.

## Deliverables

### 1. `docs/16-FIT-SCHEMA-AND-REPORT.md`
- Complete canonical specification for BOTH `FitSink.mc` (Track 2A-2 watch writer) and `tools/fit_report.py` (PC parser):
  - Exact `resources/fit/fitcontributions.xml` ready to copy into Track 2A-2.
  - Exact Monkey C `createField()` calls (`ex_id`, `set_num`, `weight_x10`, `reps_or_sec`, `sess_id`) + delayed-commit (`10s` / `ENTER_SET` / `FINISH`) & `FIT_MIN_GAP_MS = 1500` rules.
  - Exact PC CLI usage & report format examples.

### 2. `tools/fit_report.py` (Pure Python 3 Stdlib — ZERO Third-Party Dependencies!)
- Full, standards-compliant Garmin `.FIT` binary decoder (supports 12B & 14B headers, FIT CRC-16 validation with `--ignore-crc` flag, little-endian & big-endian architectures, normal & compressed timestamp headers, developer data fields via mesg 206 `field_description` + mesg 207 `developer_data_id`, multi-file / directory input).
- Loads exercise metadata (Korean name, equipment, muscle group, unit `reps`/`sec`) from `data/seed-v2.json` (with graceful fallback `ex#<id>` for unknown future IDs).
- CLI interface:
  - `python3 tools/fit_report.py <file_or_dir>... [--seed data/seed-v2.json] [--format md|json|csv] [--exercise <id_or_name>] [--include-warmup] [--out <path>]`
- Report outputs:
  - **Markdown (`md`, default)**: Workout summary table (date, duration, completed main sets, total tonnage kg, avg/max HR), per-session exercise breakdown, and **Long-Term Progression Trend** per exercise (chronological sessions with best set, Epley est-1RM, total volume, and delta vs previous session + PR markers!).
  - **JSON (`json`)**: Structured machine-readable output for future dashboards/scripts.
  - **CSV (`csv`)**: Flat one-row-per-set export (`session_id,date,ex_id,ex_name,muscle,kind,set_num,weight_kg,reps_or_sec,est_1rm,lap_sec,avg_hr`).

### 3. `tools/test_fit_report.py` (Standard `unittest` Suite)
- Includes a real binary `.FIT` encoder helper in the test file (writes valid 14B FIT header, header CRC, mesg 0 `file_id`, mesg 207 `developer_data_id`, mesg 206 `field_description` for fields 0–4, mesg 18 `session`, mesg 19 `lap` with dev fields, and trailing file CRC-16).
- Tests ALL critical edge cases:
  1. Normal multi-exercise strength session (mixed barbell/pin/dumbbell, fractional `weight_x10` like `42.5 kg`, warmups vs main sets vs drop sets).
  2. Long timed set (`300 sec` > 254s!) proving 7B `UINT16` lossless preservation.
  3. Undo tombstone (`0xFFFF`) deleting a completed set cleanly.
  4. Undo followed by re-completion of the same `(ex_id, set_num)` keeping the new set (last-write-wins).
  5. Crash-split workout across 2 `.FIT` files sharing the same `sess_id` stitched into 1 logical session (including cross-file undo tombstone!).
  6. Legacy 6B `UINT8` (`255` tombstone) backward-compat decoding.
  7. Corrupted CRC detection (fails by default, decodes with `--ignore-crc`).
  8. Multi-session progression report (Markdown, JSON, CSV outputs + Epley 1RM delta & PR calculation).
- Run `python3 -m unittest discover -s tools -p 'test_fit_report.py' -v` and verify 100% PASS!
