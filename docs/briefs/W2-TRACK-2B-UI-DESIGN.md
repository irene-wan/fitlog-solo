# PM Brief W2-2B: FR55 208×208 8-Color MIP Visual UI Spec & Interactive Prototype

- **Owner**: Antigravity UI Designer Subagent (`FR55 8-Color MIP UI Designer`)
- **Scope (File Ownership — ZERO overlap with Track 2A/2C)**:
  - Create `docs/15-V2-UI-VISUAL-SPEC.md`
  - Create `reference/v2-ui-design-v3.html`
  - Do NOT edit `source/`, `test/`, `data/`, `tools/`, or `docs/10..14`.

## Context & Non-Negotiable Hardware Constraints

User tested Phase 1 wireframe on real Garmin Forerunner 55 and approved the speed & UX flow, noting:
> "글씨가 겹치거나 ui가 구리거나 하는 문제는 ui에서 확인하면 될 것 같고"

Read these exact ground-truth docs first:
1. `docs/14-RUN4-M3-SIGNOFF-AUDIT.md` (§3 Track 2B Visual Design Budget — HARD LIMITS!)
2. `docs/07-V2-UX-INTERACTION-SPEC.md` (v2.4 frozen UX model & 3-session identity)
3. `source/ui/Pal.mc`, `source/ui/TextCache.mc`, `source/ui/screens/Wireframe.mc`, `source/ui/ViewModel.mc` (read-only: see what currently overlaps & how `Wireframe` draws)
4. `reference/v2-ux-prototype.html` (read-only reference of earlier UX prototype)

### Hard FR55 Hardware & Performance Rules (From `docs/14` §3)
1. **Canvas**: **208×208 px circular non-touch MIP display**, 8 hardware colors ONLY (`#000000` BLACK, `#FFFFFF` WHITE, `#FF0000` RED, `#00FF00` GREEN, `#0000FF` BLUE, `#FFFF00` YELLOW, `#00FFFF` CYAN, `#FF00FF` MAGENTA). **NO gray shades (`DK_GRAY`/`LT_GRAY`), NO alpha/opacity, NO anti-aliased gradients!** Use crisp high-contrast color blocking, 1–2px accent dividers, and solid pills for hierarchy.
2. **NO `BufferedBitmap`** (RAM ceiling forbids it). Every frame is drawn directly from scratch after 1 `dc.clear()`.
3. **Per-Frame `Dc` Call Budget (STRICTLY PROVEN PER SCREEN)**:
   - Active workout screens (`SCR_PREP`, `SCR_WORK`, `SCR_REST`, `SCR_TIMED`, `SCR_CARDIO`):
     - Total `Dc` calls (including `setColor`, `setPenWidth`, `clear`, draws) **`<= 24`**
     - Pixel draw ops (`clear` + draws) **`<= 16`**: `clear` = 1, `drawText <= 7`, `fillRectangle <= 3`, `drawArc/drawCircle <= 1`.
     - **Set indicator rule**: When `setTotal <= 8`, tiny crisp rectangular pips or dots (count carefully inside draw cap — e.g., consider compact horizontal segmented bar or max 6 pips, OR even better: crisp `S2/4` or `● ● ○` when `<= 6` and `3/12` text when `> 6` so draw calls NEVER exceed cap even at 20 sets!). Wait: verify exact `fillRectangle` cap (`<= 3`)! If `fillRectangle <= 3` is a hard cap, do NOT use 8 separate `fillRectangle` pips — instead use 1 background bar + 1 filled progress bar (`2 fillRectangles` total!) OR a crisp set badge `2 / 4` (1 `drawText`!) so you stay strictly within `fillRectangle <= 3` and `Dc <= 24`!
   - List / Home / Overlay / Summary screens (`SCR_HOME`, `SCR_RESUME_GATE`, `HOLD UP` Settings, `HOLD BACK` Exercise Switch/Swap/Add, `SCR_SUMMARY`):
     - Total `Dc` calls **`<= 18`**, Pixel draws **`<= 11`**: `drawText <= 6`, `fillRectangle <= 2`, `arc/circle = 0`.
4. **Real FR55 `apac_kor` Typography & Safe Bezel Math**:
   - `FONT_XTINY` = Nanum Gothic Bold **16px** (default for Korean; max 4 calls/frame)
   - `FONT_TINY` = Nanum Gothic Bold **18px** (max 1 call/frame: short header OR highlighted list row)
   - `FONT_NUMBER_MEDIUM` = Roboto numeric (~**34–38px** tall, 1 call/frame for hero number; digits, `.`, `:`, `+`, `-`, space ONLY — NO letters or `kg`/`회` inside `FONT_NUMBER_MEDIUM`!)
   - **NO `FONT_SMALL`+ for Korean** on active screens!
   - **NO broken Unicode glyphs** (`±`, `×`, `·` are BANNED — verified broken on FR55/Sim! Use clean ASCII `x`, `/`, `+`, `-`, `1kg`, `2.5kg`, `1칸`, and simple 2px geometric indicators if needed).
   - **Circular chord safety**: For EVERY text element at `(y, h)`, check BOTH `y` (top) and `y + h` (bottom) against circle chord `2 * sqrt(104^2 - (y' - 104)^2)` and guarantee **`>= 8px` left & right padding** inside the narrower chord! Zero bezel clipping! Zero vertical overlap between ANY two elements!
5. **Reflective MIP Contrast & 0.2s Session Recognition**:
   - `SCR_PREP` & `SCR_REST`: **Dark theme (`#000000` bg)** with vivid `YELLOW` / `CYAN` / `GREEN` accents — unmistakable "setting weight / resting" state.
   - `SCR_WORK`: **White inverted (`#FFFFFF` bg)** with crisp `BLACK` hero reps, `BLUE` weight tag, `GREEN` header accent — unmistakable 0.2-second recognition of "logging reps right now"! (Also ensure `BLUE` or `BLACK` on `WHITE` has razor-sharp contrast on sunlight-reflective MIP — remember `YELLOW` or `CYAN` text on `WHITE` is unreadable on MIP! Use `BLACK`, `BLUE`, `RED`, `MAGENTA`, or dark-filled pill with `WHITE` text on `SCR_WORK`!)
   - **High-HR Warning (`>= 165 bpm`, Phase 2)**: Completely hidden (0px) when normal; when `>= 165 bpm`, crisp compact `RED` pill (`HR 172` in `WHITE` on `RED`) at top edge without colliding with header or timer!
   - **`HOLD START` is REMOVED**: Do NOT show any `HOLD START` hint anywhere! Only `START` (2시), `BACK` (4시), `HOLD BACK` (4시 길게 = 종목 전환), `UP`/`DOWN` (9/8시), `HOLD UP` (9시 길게 = 설정).

## Deliverables

### 1. `docs/15-V2-UI-VISUAL-SPEC.md`
A complete, developer-ready pixel specification that Track 3 (`source/ui/screens/`) can implement 1:1 with zero guesswork:
- **Global Design System**: 8-color semantic token table (Dark mode vs White-inverted mode, strictly banning unreadable color pairs like yellow-on-white), font hierarchy (`XTINY 16px`, `TINY 18px`, `NUMBER_MEDIUM 36px`), circular safe-zone coordinate chart (`y` vs safe chord width with `>= 8px` margin).
- **Exact Screen-by-Screen Pixel Layout Tables** (every element's `x`, `y`, `w`, `h`, `font`, `fg`, `bg`, `justify`, `maxWidth`, plus exact `Dc` call count breakdown proving compliance with `docs/14` §3!) for ALL 10 screen families:
  1. `SCR_HOME` (3-row routine list + 1-line exercise preview + Cardio entries at bottom)
  2. `SCR_RESUME_GATE` (safe non-destructive continue vs discard choice)
  3. `SCR_PREP` (Normal weight prep, Warmup `W1` magenta pill, Timed prep, `미설정` unset weight)
  4. `SCR_WORK` (White-inverted reps mode, Weight-edit mode via `BACK` showing min-step badge, Warmup logging, High-HR `172` alert active)
  5. `SCR_REST` (Countdown + outer progress arc, Overtime `+00:20` yellow/red pill, Sleep `+15:00+`, Next-exercise transition banner, Deload red pill `직전 6회 / 감량 권장`)
  6. `SCR_TIMED` (`TIMED_PREP`, `TIMED_RUNNING`, `TIMED_PAUSED`, `TIMED_DONE`)
  7. `HOLD UP` Settings Overlay (3–4 compact items, context-aware `#1` action)
  8. `HOLD BACK` Exercise Switch Suite (Reorder with pinned top item `*`, Swap Top 3–4 alternatives, 2-Step Muscle Group Add)
  9. `SCR_CARDIO` (Interval Running run/rest phase + Incline Walking time/HR)
  10. `SCR_SUMMARY` (workout summary + 1-click "기본 루틴 업데이트" option)
- **Stress-Test Verification Table**: Exact pixel clearance proof for worst-case Korean/numeric strings (`불가리안 스플릿 스쿼트`, `인클라인 벤치프레스`, `300.5 kg`, `99 회`, `20세트`, `+15:00+`, `직전 100kg x 12회`, `직전 6회 / 감량 권장`, `HR 172`).

### 2. `reference/v2-ui-design-v3.html`
A clean, self-contained HTML5/Canvas interactive review tool that renders EVERY screen above using **pixel-accurate 208×208 circular MIP simulation** (strictly restricted to the 8 hardware colors, exact Nanum Gothic / Roboto metrics, outer FR55 watch bezel with the 5 physical button labels `LIGHT`, `UP / HOLD=설정`, `DOWN`, `START`, `BACK / HOLD=종목`):
- Side-by-side **1:1 actual watch size (~208px)** + **2× inspection view (416px)** with optional safe-chord grid overlay toggle (`Safe Zone` checkbox).
- Tab/pill switcher for all 10 screens + sub-states (e.g. Normal / Warmup / High-HR / Deload / Unset / 20-Sets Stress / Long Korean Name Stress).
- Live **`Dc` Budget Meter** per screen showing exact `Dc calls / 24`, `Draws / 16`, `Text / 7`, `Rects / 3`, `Arc / 1` — green PASS badge on every single screen!
- Overview Grid view showing all core screens together at a glance so the user can sign off quickly.
