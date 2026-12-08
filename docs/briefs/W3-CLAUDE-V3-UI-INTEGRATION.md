# PM Brief W3-UI: Apply `docs/15-V2-UI-VISUAL-SPEC.md` Collision-Free v3 Layout to Watch Code

- **Owner**: Claude Code (`opus`, `high`)
- **Context**: User reviewed `reference/v2-ui-design-v3.html` and approved installing it as the clean, overlap-free functional build for real-gym Phase 2 testing (a separate aesthetic redesign from Claude Design will replace styling later).
- **Files to Update**: Primarily `source/ui/screens/Wireframe.mc`, `source/ui/ViewModel.mc`, `source/ui/TextCache.mc` (and `test/` only if any ViewModel string assertion needs updating to match v3 clean ASCII/layout strings — verify all 75 tests stay meaningful and intact!).
- **Constraints**:
  - Do NOT launch Connect IQ Simulator or run `tools/run_tests.py` (PM will run simulator visual inspection via `cua-driver` + all 75 unit tests centrally!).
  - Do NOT touch `/Volumes/GARMIN` or run `git commit`.
  - **HARD SIZE GATES MUST STAY GREEN**:
    - `./tools/build.sh release` **`<= 85,000 B`** (currently `84,645 B` — removing `dotsN` 20-rect loop, `stepDot` 3-rect loop, and `aux` branch in `Wireframe.mc` should keep it equal or SMALLER!)
    - `./tools/build.sh profile` **`<= 88,000 B`** (currently `87,529 B`)
    - All 6 test targets (`test..test-f`) **`<= 115,000 B`**, `canary` PASS.
  - **HARD ZERO-LAG & DRAW BUDGET GATES**:
    - `python3 tools/lint.py` -> **0 violations** (strictly preserve L1–L11 — NO `Lang.format`, NO string `+`, NO array literals inside `source/ui/screens/Wireframe.mc`!).
    - Follow `docs/15-V2-UI-VISUAL-SPEC.md` exact `Dc` caps: Active screens `<= 24` total Dc calls / `<= 16` pixel draws (`clear` 1x, `drawText <= 7`, `fillRectangle <= 3`, `drawArc/drawCircle <= 1`); List/Home/Summary `<= 18` Dc / `<= 11` draws (`drawText <= 6`, `fillRectangle <= 2`, arcs 0).
    - ZERO `BufferedBitmap`, ZERO `FONT_SMALL`+ for Korean, ZERO banned glyphs (`±`, `×`, `·`, `…`, `★`, `♥`, `↕`, `▶`, `▲`, `▼`).

## Exact `docs/15-V2-UI-VISUAL-SPEC.md` Implementation Checklist

Read `docs/15-V2-UI-VISUAL-SPEC.md` completely and implement the exact layout, typography, colors, and coordinate bands:

1. **Typography & Unbroken Glyphs**:
   - Only 3 fonts app-wide: `FONT_XTINY` (Korean default, max 4 Kor/frame), `FONT_TINY` (max 1/frame: short header pill / rest timer / selected list row / `미설정`), `FONT_NUMBER_MEDIUM` (hero numeric only, digits/`.`:`+`-`/`/` `, NEVER letters/`kg`/`회`).
   - Replace `…` fallback in `TextCache.mc` with `".."` (FR55 `16B/18B.cft` lacks `…`!). Keep ASCII `x`, `/`, `+`, `-`, `* `, `>`, `HR 172`, `2.5kg`, `1kg`, `1칸`, `5초`.
   - Zero `HOLD START` hints anywhere.

2. **6-Band Safe-Zone Geometry & Zero-Collision Hero (`Wireframe.mc` + `ViewModel.mc`)**:
   - **Unified circular safe bands (`R=104`, `>= 8px` bezel pad, `>= 4px` arc pad)**:
     - `B1` (`y=17..37`, pill `w<=90`), `B2` (`y=41..60`, `maxW=142/148`), `B4` hero (`cy=92`, `TEXT_JUSTIFY_VCENTER`, visible ink `70..114`), `B5` (`y=121..140`), `B6` (`y=144..163`, `maxW=142`), `B7` bottom `BACK` pill (`y=169..188`, `w<=88`).
   - **O(1) `splitX` Hero Number + Unit (zero overlap even on `300.5 kg`!)**:
     - Compute `splitX` in `ViewModel` (`O(1)` integer arithmetic, 0 allocations/measurements): `dots = (s.find(".") != null) ? 1 : 0; nw = (s.length() - dots) * 35 + dots * 18; uw = unit.equals("kg") ? 17 : 14; splitX = nw >= 145 ? 174 : (104 + (nw - uw - 3) / 2);`.
     - Draw hero number at `(splitX, 92)` with `TEXT_JUSTIFY_RIGHT | TEXT_JUSTIFY_VCENTER`, unit at `(splitX + 3, 95)` with `TEXT_JUSTIFY_LEFT` in `FONT_XTINY`.
     - For `미설정` (on `SCR_PREP`, `SCR_REST`, AND `SCR_WORK` weight-edit mode!), draw centered in `FONT_TINY` (`CYAN` on dark, `BLUE` on white).
   - **O(1) Set Progress & Color-Coded Step Pill (eliminate `dotsN` & `stepDot` loops!)**:
     - Remove `dotsN` loop and `stepDot` loop completely!
     - Put set progress directly in header/subtitle (`중량 2/4`, `기록 2/4`, `2/4 인클라인..`, `W1 웜업`, `웜업 기록`) so 1..20 sets cost O(1) draw calls!
     - Bottom centered `B7` (`y=169..188`) `BACK` pill:
       - On `SCR_PREP` / `SCR_REST` / `TIMED_PREP`: step tier color-coded (`stepIdx 0` -> `BLUE` pill + `WHITE` text, `stepIdx 1` -> `CYAN` pill + `BLACK` text, `stepIdx 2` -> `YELLOW` pill + `BLACK` text; text `5kg` / `10kg` / `2.5kg` / `1칸` / `5초` etc.).
       - On `SCR_WORK` reps mode: folds current weight (`40kg` or `미설정`) into bottom `BLUE` pill (`WHITE` text) — completely removing the old colliding `aux` row and bringing `SCR_WORK` to `<= 7` `drawText` calls!
       - On `SCR_WORK` weight-edit mode: bottom `YELLOW` pill (`BLACK` text) showing e.g. `11회 복귀` (return to reps), top header showing `무게 2.5kg` (or min-step label), hero number in `BLUE`!

3. **MIP High-Contrast Color Rules & High-HR (`HR 172`) Non-Collision**:
   - `SCR_WORK` white-inverted (`#FFFFFF` bg): `GREEN` 3px outer ring (reps mode) / `BLUE` ring (weight edit) / `MAGENTA` ring (warmup) / `RED` ring (High-HR active). NEVER draw `YELLOW`/`CYAN`/`GREEN`/`MAGENTA` text directly on `#FFFFFF` (always wrap in solid pill with `BLACK` text!).
   - Deload warning pill (`직전 N회 / 감량 권장` or `보조 증가 권장`): ALWAYS `RED` fill + **`WHITE` text** (both dark & white modes!).
   - High-HR warning (`HrSource.alert` `>= 165 bpm`): hidden `0px` when false; when true, `B1` (`y=17..37`) becomes `RED` pill with `WHITE` `"HR " + bpm`, while `SCR_REST` prepends live timer into `B2` and `SCR_WORK` prepends set/min-step into `B2` — zero collision, zero extra `drawText`!

4. **All 10 Screen Families Covered Cleanly**:
   - `SCR_HOME` (3-row list + 1-line yellow preview for selected routine + cardio entries at bottom, `BLUE` 2px header divider, `CYAN` highlight bar)
   - `SCR_RESUME_GATE`, `SCR_PREP`, `SCR_WORK`, `SCR_REST` (with 3px outer arc + overtime `+00:20` / sleep `+15:00+` pill + next-exercise `GREEN` banner), `SCR_TIMED` (`PREP`/`RUN`/`PAUSE`/`DONE`), `HOLD UP` Settings + editors, `HOLD BACK` Exercise Switch (`* ` pinned top item) + Swap + 2-Step Muscle Group Add, `SCR_CARDIO` (Interval Running + Incline Walking), `SCR_SUMMARY` (with upper wide option for `기본 루틴 업데이트`).

## Verification Gates (NO Simulator)

1. `python3 tools/seedgen.py --check` -> **PASS**
2. `python3 tools/lint.py` -> **0 violations** (L1–L11 untouched!)
3. `python3 -m unittest discover -s tools -p test_fit_report.py -v` -> **14 / 14 PASS**
4. `./tools/build.sh release` (`<= 85,000 B`), `./tools/build.sh profile` (`<= 88,000 B`), `./tools/build.sh test`..`test-f` (`<= 115,000 B`), `./tools/build.sh canary` -> **ALL PASS with 0 warnings!**
5. Report exact Before vs After Foreground Code / Data / Total sizes and confirm zero hot-path regressions.
