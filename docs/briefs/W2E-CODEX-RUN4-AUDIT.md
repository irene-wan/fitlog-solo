# PM Brief W2E-A: Real-FR55 `run4` M3 Sign-Off Audit & Wave 2 Budget Assessment

- **Owner**: OpenAI Codex (`gpt-6.2-sol`, `xhigh`, `$review-agent`)
- **Mode**: **Read-only code audit + Markdown report ONLY** (`docs/14-RUN4-M3-SIGNOFF-AUDIT.md`). Do NOT modify `source/`, `test/`, `tools/`, or `data/`, and do NOT launch Connect IQ Simulator.
- **Context**: User tested W2D ALL-IN Zero-Lag `FITSOLO2P.prg` on real Garmin Forerunner 55 (`run4`) and signed off on speed:
  - Single-click speed: approved ("이대로 가면 될 것 같아. 좋아졌어.")
  - Rapid-tap speed: acceptable ("나쁘진 않은데 약간의 딜레이는 있지만 참을만한 정도")
  - Bug reported on real watch: *"사용도중 기록세션에서 횟수를 늘릴때 추천횟수가 같이 따라서 변경되는문제를 발견했어."* ("In `SCR_WORK`, when increasing reps, the recommended reps also changes along with it.")
  - UI overlaps / aesthetics will be addressed in Track 2B (Visual UI Design phase).

## Deliverables -> `docs/14-RUN4-M3-SIGNOFF-AUDIT.md`

1. **Real-FR55 `run4` Telemetry Verification**:
   - Inspect:
     - `bin/run4-logs/FITSOLO2_run4.TXT`
     - `bin/run4-logs/FITSOLO2_run4.BAK`
     - `bin/run4-logs/CIQ_LOG_run4.YML`
   - Compare `run2` -> `run3` -> `run4` (reference `docs/13-RUN3-SPEED-POSTMORTEM.md`):
     - `early=1` press-to-draw latency, `t_logic`, `t_vm`, pure `t_dc` (single-tap & rapid-tap)
     - Flush / SHA-256 / `Storage.setValue` timings
     - Real FR55 peak RAM (`usedMemory` / `totalMemory = 126,992 B`) and remaining free RAM margin
     - Confirm `CIQ_LOG_run4.YML` has ZERO new crashes/watchdog trips from `run4`
     - Explain what accounts for the remaining slight rapid-tap delay (pure `t_dc` vs MIP refresh vs `early=1` cadence) and whether any zero-risk micro-win remains.

2. **Independent Diagnosis of `SCR_WORK` Recommended-Reps Bug + W2D Preview Audit**:
   - Trace the exact code path causing recommended reps (`추천횟수`) to move when the user changes reps in `SCR_WORK`.
   - Audit whether the W2D `onKeyPressed` preview / `DualAnchor` / `ViewModel` path has any other subtle state-display bugs across `SCR_PREP`, `SCR_WORK`, `SCR_REST`, warmup, and timed exercises.

3. **Concrete Quantitative Budgets for Wave 2 (Tracks 2A & 2B)**:
   - **Track 2B (Visual UI Design)**: Give concrete FR55 `t_dc` draw budget rules (max draw calls/fills/text ops per frame, Korean `FONT_XTINY`/`FONT_TINY` safety, and whether small-strip `BufferedBitmap` is safe or prohibited given real `run4` RAM peak).
   - **Track 2A (Phase 2 Core + Bytecode Compaction)**: Current `release = 82,555 B`, `profile = 85,635 B`, `test-b = 122,403 B` (vs FR55 128 KB hard ceiling). Identify the top concrete code-size & runtime-RAM compaction targets so Track 2A can safely fit Phase 2 (`Progression.mc`, 50~60 exercise catalog + swap graph + 2-step add, `.FIT` 6B/7B LAP + high-HR badge, 2 cardio modes) while staying safely under real FR55 RAM limits (`< 110 KB` peak).
