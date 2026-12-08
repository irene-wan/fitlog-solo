# PM Brief W3-SILENT: Urgent Fix for Loud FR55 Beeps & Harsh Vibration (Gym-Silent Mode)

- **Owner**: OpenAI Codex (`gpt-6.2-sol`, `xhigh`)
- **Urgency**: User is heading to the gym shortly and has Garmin FR55 plugged in. Fix **ONLY** the sound + harsh vibration issue (#1, #2-1, #6 from `docs/19-PRE-GYM-FEEDBACK-BACKLOG.md`). **Do NOT touch #2-2, #3, #4, or #5!**
- **Constraints**:
  - Do NOT launch Connect IQ Simulator or run `tools/run_tests.py` (PM runs simulator tests centrally!).
  - Do NOT touch `/Volumes/GARMIN` or run `git commit`.
  - Preserve ALL hard gates: `release <= 85,000 B`, `profile <= 88,000 B`, all 6 test PRGs `<= 115,000 B`, `canary` PASS, `lint.py` 0 violations, `seedgen --check` PASS, 0 compiler warnings, `test_fit_report.py` 14/14 PASS!

## Exact Real-FR55 Symptoms Reported by User (Just Now on `157b49e`!)

1. **Entering workout logging session (`SCR_WORK`, or right after first frame of workout)**: Loud sharp beep (**"삐리릭"**) + very loud/harsh vibration — **NEVER requested by UX!**
2. **Phone notification (KakaoTalk) arriving during workout**: Also makes a loud sharp beep (**"삐리릭"**) — **NEVER happened in legacy v0.1 `FITSOLO.PRG`!**
3. **Save & finish workout (`저장 후 종료`)**: Makes double loud sharp beep (**"삐리릭 삐리릭"**) — completely unacceptable in a quiet gym!
4. **Vibration strength**: User says **"소리는 전부 안나게 그리고 진동도 너무 강함"** ("NO sound at all anywhere, AND vibration is also too strong!").

## Required Root-Cause Analysis & Complete Fix

1. **Investigate Garmin FR55 `ActivityRecording` System Tones + Alert Profile Behavior**:
   - Check our codebase (`source/plugins/FitSink.mc`, `source/app/Feedback.mc`, `source/app/Dispatcher.mc`, `manifest.xml`) AND verify official Garmin Connect IQ API 3.4.2 / FR55 behavior:
     - `ActivityRecording.Session.start()` -> triggers FR55's built-in **Activity Start sharp beep + harsh vibration**! (Happens right after first frame / entering `SCR_WORK`!)
     - While an `ActivityRecording` session is active on FR55, FR55 OS switches system notifications (KakaoTalk) into the **Activity alert tone profile** (causing sharp beeps that NEVER occurred in v0.1 `FITSOLO.PRG`, which had no `ActivityRecording`!).
     - `ActivityRecording.Session.addLap()` / `stop()` / `save()` -> triggers FR55's built-in **Lap / Stop / Save beeps ("삐리릭 삐리릭")**!
   - Confirm whether Connect IQ API 3.4.2 provides ANY API to silence FR55 OS `ActivityRecording` tones (spoiler: verify officially — Garmin historically does NOT allow apps to suppress OS ActivityRecording tones/vibes; only the watch system `Alert Tones` setting or NOT starting an `ActivityRecording` session avoids them!).
   - Also check `Attention.playTone` across the entire repo (must be 0 occurrences!).

2. **Implement Guaranteed 100% Gym-Silent Fix**:
   - **Audio / `ActivityRecording` Silence**:
     - If Garmin Connect IQ 3.4.2 has NO programmatic way to mute FR55's `ActivityRecording` start/lap/stop/save/notification system beeps:
       - Make `FitSink` / `ActivityRecording` **OFF by default** (controlled by a clean opt-in flag/setting, default `false` — e.g. `FitSink.enabled = false` by default, or persisted profile bit defaulting to OFF so **ZERO `ActivityRecording.createSession` / `start` / `addLap` / `stop` / `save` calls ever execute unless the user explicitly opts in!**).
       - Keep all `FitSink` code & tests cleanly working (tests can enable `FitSink.enabled = true` or test both default-OFF silence AND opt-in recording!) so nothing is lost if the user later mutes watch system tones and wants `.FIT` export!
       - Verify that with default settings: starting a workout, entering `SCR_WORK`, completing sets, receiving KakaoTalk notifications, and saving/finishing make **ZERO system beeps and ZERO unwanted start/save vibrations** — 100% matching v0.1 `FITSOLO.PRG`'s silent gym behavior!
   - **Soften Intentional `Feedback.mc` Vibration (FR55 Fixed 100% Motor Duty)**:
     - Remember on FR55, `VibeProfile(dutyCycle, length)` ignores `dutyCycle` (motor runs at fixed 100% intensity), so perceived harshness/noise on a wrist comes from **pulse duration (`onMs`)**!
     - Check all patterns in `source/app/Feedback.mc` (currently `REST_DUE`: 5× `600ms / 1100ms`, `TIMED_DONE`: 2× `500ms / 900ms`, `INTERVAL_SWITCH`: 2× `250ms / 430ms`, etc.).
     - Soften them to **gentle, quiet, unmistakable short taps** suitable for a quiet gym:
       - `EV_REST_DUE` (rest 0s done): **3 short gentle taps** (`160 ms ON / 550 ms period`, i.e., 160ms ON + 390ms OFF × 3) instead of booming `600ms × 5`!
       - `EV_TIMED_DONE` (plank/hang 0s done): **2 gentle taps** (`180 ms ON / 550 ms period`) instead of `500ms × 2`!
       - `EV_INTERVAL_START` / `EV_INTERVAL_WARN` / `EV_INTERVAL_SWITCH`: gentle short pulses (`80ms`, `60ms`, `2 × 140ms / 360ms`).
       - `EV_HIGH_HR` (if any): gentle `2 × 120ms / 350ms`.
       - Verify **ZERO vibration on `ENTER_SET` (`SCR_PREP -> SCR_WORK`), `COMPLETE_SET` (last or non-last), and `FINISH_SESSION`**!
     - Update any vibration duration unit test assertions (`SessionCoreTest.vibrationAndSilentLastSet`, `CardioTest`, `FitHrTest`) cleanly AND add a regression test proving **default boot has ZERO `ActivityRecording` start/lap/save calls (gym-silent by default)** while opt-in FIT recording still passes 100% of existing FIT tests!

## Verification Gates (NO Simulator)

1. `python3 tools/seedgen.py --check` -> **PASS**
2. `python3 tools/lint.py` -> **0 violations**
3. `python3 -m unittest discover -s tools -p test_fit_report.py` -> **14 / 14 PASS**
4. `./tools/build.sh release` (`<= 85,000 B`), `./tools/build.sh profile` (`<= 88,000 B`), `./tools/build.sh test`..`test-f` (`<= 115,000 B`), `./tools/build.sh canary` -> **ALL PASS with 0 warnings!**
5. Concise summary explaining the exact root cause of all 3 beep symptoms (`start()`, KakaoTalk activity alert mode, `save()`) + new gentle vibration timings + build sizes.
