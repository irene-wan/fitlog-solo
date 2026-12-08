# BRIEF-W2D-ALL-IN-ZERO-LAG — 대표님 최종 지시: FR55 물리 한계까지 1회 끝장 속도 대수술

- **대표님 피드백**: *"UP/DOWN 시 화면에 숫자 반영되는 속도가 너무 느려, 20년 전 소프트웨어 같다. 왜 더 빠르게 할 수 있는 방법을 찔끔찔끔 나누고 처음부터 한 번에 다 안 했냐!"*
- **PM 원칙**: 더 이상 P0 → P1 → P2 쪼개지 않는다. **실기기 FR55 물리적 하한에 도달할 수 있는 모든 최적화를 이번 1회 패스에서 전부 끝장낸다.**
- **방금 회수한 실기기 3차 로그 (필독!)**:
  - `/Users/seung/.gemini/antigravity/brain/962f5c0c-539e-49e2-abc5-10ddb1789396/scratch/FITSOLO2_run3.TXT` (130줄, 방금 대수술 후 실측!)
  - `/Users/seung/.gemini/antigravity/brain/962f5c0c-539e-49e2-abc5-10ddb1789396/scratch/FITSOLO2_run3.BAK` (직전 회전본)
  - 참고 기존 부검: `docs/12-FR55-LATENCY-SURGERY.md`, `docs/12-CODEX-LATENCY-DIAG.md`

---

## 엔지니어링 미션 (ALL-IN — 전부 한 번에 해결)

### 1. 먼저 `FITSOLO2_run3.TXT` + `FITSOLO2_run3.BAK` 전수 해독 (2분)
- 방금 추가된 `I` 레코드의 **`total_ms` vs `t_dc` (마지막 2열: `dcMs, taps`)**를 전수 집계하라!
  - 주의: `MainView.onUpdate()`에서 `Perf.drawBegin()`이 `Dispatcher.prepareFrame()` **앞**인지 **뒤**인지 확인해서, 234ms가 `ViewModel.refresh` CPU 비용인지 순수 `Dc` 그리기(한글 폰트 SPI Flash 등) 비용인지 정확히 구분하라!
- SHA-256 `S` 레코드 실측 시간(`checksum_ms = 12ms` 등)도 확인하라 (MD5로 바꾸면 더 줄어드는지 확인).

### 2. 가능한 모든 속도 최적화 한 번에 전부 구현 (Zero Compromise)
1. **버튼 누름(`onKeyPressed`) 0ms 즉시 반응 — `UP`, `DOWN`, `BACK` 전부!**
   - `UP`, `DOWN`이 더 이상 손 뗄 때(`onPreviousPage`/`onNextPage`, +80~140ms)까지 기다리지 않도록 **`onKeyPressed`에서 즉시 실행**하고, 뒤따르는 `onPreviousPage`/`onNextPage` 중복을 억제하라!
   - `UP`을 길게 눌러 OS `onMenu()`가 622ms 뒤 도착하면, 누름 시점에 저장해 둔 **단일 4~8바이트 원자 스냅샷**(현재 대상 세트의 `flags/valKg/valReps` 또는 홈/오버레이 커서)으로 **완벽히 무손실 원복**한 뒤 설정을 열어라!
   - `BACK`도 `onKeyPressed`에서 즉시 UI 단위 순환(`U_STEP`) / 포커스 전환(`U_FIELD`)을 반영하고, 550ms `HOLD_BACK` 성립 시 원복 후 `종목 전환`을 열어라! (FR55 `HOLD BACK` release 미전달 규칙 100% 유지!)
   - `START`는 현재 15ms 즉각 반응 유지.
2. **핫패스 `O(1)` 평탄화 (`t_logic + t_vm` → `< 15ms`)**:
   - `UP`/`DOWN`/`BACK` 핫패스에서 다단 접근자 체인(`SessionCore.phase() → SessionStore...`), 매 클릭 `DualAnchor.derive()` / `WeightModel.step()` 반복 탐색, `String` 10개+ 할당을 **타깃 전환 시 1회 캐시(Warm)** + **핫 클릭 시 단순 정수 연산(`O(1)`)**으로 평탄화하라!
   - 매 클릭 `Timer.stop/start` 재무장 제거: `Persistence.markDirty()`는 이미 `S_FLUSH`가 활성 상태면 `Timer`를 재무장하지 않고 `_lastInputAt`만 갱신, 타이머가 깨어났을 때 유휴 시간이 부족하면 그때 한 번만 재무장!
   - `U_STEP` / `U_FIELD` 같은 순수 UI 플래그 변경은 1.2KB 플래시 저장을 유발하지 않도록 처리(실제 데이터 변경·숨김 때 함께 저장).
3. **순수 화면 그리기(`t_dc`) 극한 단축 (FR55 물리 하한까지!)**:
   - `FITSOLO2_run3.TXT` 분석 결과 순수 `Dc` 그리기가 병목의 핵심이라면:
     - **한국어 시스템 폰트 SPI Flash 읽기 최소화**: `UP`/`DOWN`으로 숫자만 바뀔 때 변하지 않는 정적 한글 띠(헤더·종목명·직전 기록 등)를 매번 다시 그리는 비용 vs **`BufferedBitmap` 캐시** (FR55 RAM 여유 확인: `FITSOLO2_run3.TXT` `used = 100,824 / 126,992 B` → 약 **26 KB 여유**, 4bpp 또는 1~2bpp `BufferedBitmap` 메모리 예산 반드시 계산! OOM 절대 금지!) vs **`dc.drawText` 호출·한글 글자수·폰트 크기 최적화** 중 **안전하고 확실히 측정 가능한 최대 단축책**을 구현하라!
     - **`Perf` 프로파일 로그**에 `t_vm`(prepareFrame)과 `t_dc`(순수 Wireframe.render)를 완전히 분리 기록해, 다음 실기기 측정에서 1ms 단위까지 투명하게 검증할 수 있게 하라!
4. **방금 시뮬레이터 눈 검증에서 잡힌 자잘한 UI 결함 3건도 함께 정리**:
   - 폰트 깨짐 기호 `±` → `+`/`-` 또는 `1kg`/`2kg`/`5kg`, `×` → `x`, `·` → `/` (FR55 한글 폰트·시뮬레이터 양쪽 100% 깔끔 표시!)
   - `SCR_WORK`(`기록`) 화면에서 `25 kg`(aux)이 큰 숫자(`FONT_NUMBER_MEDIUM`) 하단과 겹치지 않게 `y` 좌표 정리
   - 오른쪽 아래 `stepDot` 3번째 점이 원형 베젤에 잘리지 않게 좌측/안쪽으로 살짝 이동 (예: `x = 136 + j * 9, y = 186`)

---

## 제약 & 검증 (시뮬레이터 GUI 띄우지 말 것!)
- **절대 금지**: `/Volumes/GARMIN` 접근 금지, `tools/run_tests.py` 실행 금지 (컴파일·lint까지만 — 시뮬레이터 테스트와 시각 검증은 PM이 수행).
- **메모리 안전**: 실기기 `totalMemory = 126,992 B`, 현재 `profile` 피크 `100,824 B` (26 KB 여유). `BufferedBitmap` 등을 쓸 경우 피크 메모리가 **115 KB 미만**으로 안전하게 유지되는지 정확히 계산·검증할 것!
- **검증 명령**:
  1. `python3 tools/seedgen.py --check`
  2. `python3 tools/lint.py` (0 violations)
  3. `./tools/build.sh release`, `./tools/build.sh profile`, `./tools/build.sh test`, `./tools/build.sh test-b`, `./tools/build.sh canary` (전부 경고 0건, 각 테스트 빌드 `< 125 KB`)
- 완료 시 변경 요약 + `FITSOLO2_run3.TXT` 분석 결과 + 예상 단축 수치(ms)를 간결하게 보고하라.
