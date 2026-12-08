# BRIEF-W1F-SPEED-SURGERY-DIAG — 실기기 FR55 320~2,062ms 렉 근본 원인 부검 & Zero-Lag 대수술 설계

- **담당**: Claude Code (`opus`, `xhigh`) — `/diagnosing-bugs` + `/benchmark-checklist`
- **역할**: **읽기 전용 진단 + 설계 문서 작성 (`docs/12-FR55-LATENCY-SURGERY.md`만 작성)**. 아직 `source/` 코드 수정 금지!
- **실기기 원본 로그 (필독!)**:
  1. `/Users/seung/.gemini/antigravity/brain/962f5c0c-539e-49e2-abc5-10ddb1789396/scratch/FITPROBE_run1.TXT` (버튼 press/release 타이밍, SPI Flash 실측)
  2. `/Users/seung/.gemini/antigravity/brain/962f5c0c-539e-49e2-abc5-10ddb1789396/scratch/FITSOLO2_run1.TXT` (홈 화면 137ms vs 240~276ms)
  3. `/Users/seung/.gemini/antigravity/brain/962f5c0c-539e-49e2-abc5-10ddb1789396/scratch/FITSOLO2_run2.BAK` (운동 화면 305~2,062ms + CRC 250ms!)
  4. `/Users/seung/.gemini/antigravity/brain/962f5c0c-539e-49e2-abc5-10ddb1789396/scratch/FITSOLO2_run2.TXT` (U_STEP 268~1,517ms, A_ADJ_WEIGHT 303~1,292ms, CRC 247~261ms!)

---

## 실기기에서 방금 계측된 충격적 사실 5가지

1. **홈 화면 (`_classic`, 캐시 적중)**: `135 ~ 138 ms` (놀라울 정도로 일정, ±1ms). 캐시 미스 시 `201 ~ 276 ms` (`+65ms` per `fitTextToArea`).
2. **운동 화면 `U_STEP` (`action=133`, `BACK` 단위 전환 — `title/line1/line2` 문자열 불변!)**: **`268 ~ 271 ms`** (홈의 정확히 **2배**, 역시 ±1ms로 극도로 일정!!).
3. **운동 화면 `A_ADJ_WEIGHT` (`action=2`, `UP/DOWN` 무게 변경)**: **`303 ~ 326 ms`** (`U_STEP`보다 `+50ms` 더 느림).
4. **연타 시 화면 완전 정지**: `690 ms`, `792 ms`, `1,012 ms`, `1,110 ms`, `1,292 ms`, `1,487 ms`, `1,517 ms`, **`2,062 ms`**!
5. **디바운스 저장(`S`)마다 300ms CPU 프리징**: `S,62975484,2,1232,51,250` → **SPI Flash 51ms + `Bytes.crc16(1232B)` 순수 CPU 250ms**! (유휴 1.5초 뒤 매번 300ms 멈춤)
6. **버튼 Release 대기(`+145ms`)**: `FITPROBE_run1.TXT` 실측상 `UP/DOWN`은 `onPreviousPage/onNextPage`가 뗄 때 `+144ms`, `START/BACK`도 `RawHold`가 뗄 때 `+145ms` → 사용자 체감 지연은 `145 + 320 = 465ms` (연타 시 `2.2초`!).

---

## 반드시 규명하고 구체적 해법을 설계해야 할 5대 과제

### 과제 1: 왜 `U_STEP`(270ms)이 `HOME`(137ms)보다 정확히 2배 느린가?
- `Dispatcher.key` → `UiState.action` → `ViewModel.refresh` → `MainView.onUpdate` → `Wireframe._work` vs `Wireframe._classic`의 모든 실행 경로를 코드 줄 단위로 분해하라.
- 특히 아래 가설들을 정밀 분석하라:
  1. FR55 MIP 화면 갱신 주기가 ~135ms(또는 ~67ms/135ms)여서 `_work`의 CPU+드로우 시간이 1프레임 예산을 살짝 넘겨 2프레임(270ms)으로 밀리는가? 아니면 순수 드로우 시간(`fillRoundedRectangle`, 6~8개 `fillCircle/drawCircle`, `FONT_NUMBER_MEDIUM`, 9개 `drawText`, `TextCache.fit` 3회)이 133ms 더 걸리는가?
  2. `Perf.inputBegin()` ~ `Perf.frameEnd()` 측정 구간에 정확히 무엇이 포함되는가? `WatchUi.requestUpdate()` 스케줄링 + `onUpdate()` 실행이 어떻게 연타 시 `1,517ms ~ 2,062ms` 기아(starvation)를 만드는가?
  3. **`dc.setClip(x, y, w, h)` 부분 갱신** vs **드로우 호출 극소화(둥근 사각형·원 제거, 빈 문자열 `drawText` 스킵, `TextCache` 핫패스 완전 제거)**로 실기기 1클릭 지연을 어디까지 낮출 수 있는가? (FR55에서 `onUpdate` 부분 클리핑의 안전성·제약과 대안까지 검토)
  4. **실기기 10초짜리 마이크로 프로브(`DrawProbe` or `FITSOLO2P` 내 세부 타이밍 분해: `t_logic`, `t_vm`, `t_wait_draw`, `t_dc`)**가 필요하다면 최소 계측 포인트 설계.

### 과제 2: `Bytes.crc16` 250ms CPU 프리징을 `< 5ms`로 박살낼 방법
- FR55 (Connect IQ API 3.4.2)에서 **`Toybox.Cryptography.Hash`**(`HASH_MD5` / `HASH_SHA256`, 네이티브 C 구현)가 실제 `fr55` 타깃에서 컴파일·사용 가능한지 확인하라! (`sdk/bin/api.debug.xml` 및 `devices/fr55/compiler.json` 확인)
- 만약 네이티브 `Cryptography.Hash`가 FR55에서 지원된다면 예상 속도(`< 2ms`), 코어 순수성 유지 구조(어댑터 주입 또는 폴백), 기존 A/B 무결성 보장을 설계하라.
- 만약 지원되지 않거나 대안이 더 빠르다면: 1) 현재 실제 사용 바이트만 체크섬(빈 세트 40개×12B = 480B + 빈 prev 영역 스킵 → 활성 ~300B만 검사), 2) 더 가벼운 체크섬(예: 32-bit word FNV-1a / Adler-32 / XOR+rotate), 3) `DEBOUNCE_MS` 조정(1.5초 → 2.5~3.0초로 늘려 입력 도중 저장 충돌 최소화) 등을 정량 비교하라.

### 과제 3: `ViewModel._work` 핫패스 `fitTextToArea()` (+50ms) 완전 퇴출
- 왜 `"9회 추천"`, `"직전 13kg × 12회"` 같은 짧은 문자열에 `TextCache.fit()`을 매 클릭마다 돌리고 있는지 지적하고, **운동 중 `UP/DOWN/BACK` 핫패스에서 `Graphics.fitTextToArea()` 호출 횟수 = 정확히 0회**로 만드는 구조를 설계하라. (종목명만 슬롯 전환 시 1회 캐시!)

### 과제 4: 버튼 입력 지연(`+145ms`) 제거 — `onKeyPressed` 즉시 반응 설계
- `FITPROBE_run1.TXT` 근거: `UP`/`DOWN`/`START`/`BACK` 각각의 `onKeyPressed` vs `onPreviousPage/onNextPage/onSelect/onBack` 타이밍을 분석하라.
- `KEY_DOWN`(0ms 즉시 반응), `KEY_UP`(0ms 즉시 반응 + 622ms 뒤 `onMenu` 오면 1스텝 롤백), `KEY_ENTER`(0ms 즉시 반응 vs `HOLD START` 트레이드오프), `KEY_ESC`(`BACK` 3단 순환 vs `HOLD BACK` 종목 전환 트레이드오프)의 현실적 최적안을 제시하라.

### 과제 5: `1,000 ~ 2,062ms` 연타 기아(Starvation) & `Perf.drain()` I/O 간섭 점검
- `FITSOLO2_run2.BAK` `62923051 (2,062ms)`와 `FITSOLO2_run2.TXT` `63075973 (1,517ms)`가 왜 발생했는지 정확한 타임라인을 역산해 설명하고 재발 방지책을 제시하라.

---

## 출력 (`docs/12-FR55-LATENCY-SURGERY.md`, 한국어)
1. 실기기 4개 로그 기반 **정량 병목 표** (항목별 ms, 전체 비중)
2. **단계별 대수술 설계** (P0 즉시 적용 시 예상 체감 지연 ms)
3. **실기기 검증 지표** (`t_logic`, `t_vm`, `t_wait_draw`, `t_dc` 분해 로깅 포함)
4. PM/대표님용 **5줄 비개발자 요약** (무엇 때문에 느렸고, 고치면 얼마나 빨라지는지)
