# BRIEF-W1E-WATCHDOG-AND-UPDOWN — 실기기 FR55 `IQ!` 워치독 크래시 & 목록 UP/DOWN 반전 수정

- **담당**: Claude Code (`opus`, `high`) — `/diagnosing-bugs` + `/tdd`
- **배경**: 실기기 FR55 (`006-B4033-00`, FW `11.03`, `kor`, `totalMemory = 126,992 B`) 첫 실행에서 2건의 즉각 재현 결함이 발생했다.
- **실기기 로그 보관 경로**: `/Users/seung/.gemini/antigravity/brain/962f5c0c-539e-49e2-abc5-10ddb1789396/scratch/FITSOLO2_run1.TXT`
- **절대 금지**:
  - **`tools/run_tests.py` 실행 금지!** (시뮬레이터 GUI 창을 띄우지 말 것. `lint.py` + `build.sh` 컴파일 검증까지만 수행. 통합 시뮬레이터 실행은 PM이 1회만 수행한다.)
  - **`/Volumes/GARMIN` 절대 건드리지 말 것.**
  - **`docs/01..docs/11` 및 `data/` 수정 금지.**

---

## 결함 1 (치명 · `IQ!` 크래시): `Bytes.crc16` 실기기 FR55 Watchdog Tripped Error

### 실기기 `CIQ_LOG.YML` + `FITSOLO2P.prg.debug.xml` 디코딩 스택 (2회 연속 100% 동일 재현)
```
Error: 'Watchdog Tripped Error - Code Executed Too Long'
Details: 'Failed invoking <symbol>'
ConnectIQ-Version: 6.0.4 (FR55 FW 11.03)
Stack:
  0x1000d0e0 -> source/core/Bytes.mc:69          Bytes.crc16
  0x10003ca8 -> source/core/SessionStore.mc:588  SessionStore.crcOf
  0x1000444b -> source/core/SessionStore.mc:592  SessionStore.seal
  0x10002653 -> source/app/Persistence.mc:127    Persistence._saveSession
  0x10001e93 -> source/app/Persistence.mc:229    Persistence._step
  0x1000228c -> source/app/Persistence.mc:179    Persistence._pass
  0x1000237d -> source/app/Persistence.mc:166    Persistence.step
  0x1000aaa7 -> source/app/Dispatcher.mc:154     Dispatcher.onSlot
  0x1000988a -> source/app/Scheduler.mc:96       Scheduler.onFire
```

### 원인 분석 (반드시 검증하고 근본 해결할 것)
1. 첫 부팅 때 키 1·2·3·5가 비어 있어 `validate()`가 `V_TYPE`으로 일찍 반환 → `Bytes.crcInit()`이 한 번도 실행되지 않음.
2. 사용자가 루틴 진입(`START`) → `planStep` 6개 종목 완료 → 첫 세션 저장(`Persistence._saveSession` → `SessionStore.seal()`) 시점에 **`Bytes.crcInit()` (256 × 8 = 2,048중첩 루프) + `Bytes.crc16(1,232B)`**가 **단일 타이머 콜백 안에서 한꺼번에 실행**되어 FR55 Monkey C VM Watchdog 명령어 한도를 초과함!
3. **주의**: `crcInit()`만 분리하는 것으로는 불충분할 수 있다! 현재 `Bytes.crc16` 루프 자체가 바이트마다 `if (i < skipFrom || i >= skipTo)`, `b[i] & 0xFF`, `t[x*2] & 0xFF`, `t[x*2+1] & 0xFF`, `<< 8`, `^`, `& 0xFFFF` 등 ~15개 VM 연산을 **1,232회** 반복하므로(게다가 `seal()` 뒤 `Storage.setValue` 직전/직후, 향후 재부팅 시 `validate()` 2회 연속 호출 등), **단일 `crc16(1232B)` 호출 자체의 VM 명령어 수를 대폭 줄여야** 한다!

### 수정 요구사항 (`source/core/Bytes.mc` + 필요 시 `source/app/Preloader.mc` / `source/core/SessionStore.mc`)
1. **CRC-16/CCITT-FALSE 출력값 호환 유지 (`BytesTest.crcVector` 통과!)**하면서 실기기 FR55 Watchdog 여유를 **최소 5~10배 이상** 확보하라:
   - **`crcInit()`을 런타임에 절대 핫/저장 콜백에서 돌리지 말 것**:
     - 방법 A (권장): 256-entry `Array<Number>` 상수(또는 16-entry nibble 테이블 — 16개 상수면 RAM/코드 극소, 단 루프당 2회 룩업) vs 256-entry `ByteArray` 리소스 / 콜드 `Preloader.bootStep` 별도 stage에서 1회 초기화.
     - **단, `source/core/Bytes.mc` 순수성(`Toybox.Lang`만 import) 유지!**
     - 가장 빠른 Monkey C 순수 구현을 직접 비교 선택하라:
       - `Array<Number>` 256개 테이블(`_crcTbl[x]` 단일 룩업, 바이트 조합/시프트 제거)을 `Preloader.bootStep`의 **독립 stage**에서 미리 초기화하거나 상수 배열로 두고,
       - **`crc16` 루프에서 `if (i < skipFrom || i >= skipTo)` 분기를 완전 제거**하라 (`[from, skipFrom)` 루프 + `[skipTo, to)` 루프로 2분할!),
       - **루프 언롤링(예: 4바이트 또는 8바이트 단위)**으로 루프 카운터 증가·비교·분기 VM 명령어를 75~87% 제거하라!
       - (체크: Monkey C에서 `ByteArray[i]`는 이미 `0..255` unsigned `Number`를 반환하는지 확인! Connect IQ `ByteArray` 인덱싱은 항상 `0..255` unsigned이므로 `& 0xFF` 불필요 — 단, 테스트 `BytesTest.crcVector` + `SessionStore`로 100% 검증할 것!)
     - **추가 점검**: 부팅 시 `selectSession(1)` + `selectSession(2)`는 이미 `bootStep`의 **별도 stage(stage 3, stage 4)**로 분리돼 있는지 확인 (이미 분리돼 있어 OK). 혹시 한 타이머 콜백 안에서 `crc16`이 2회 이상 연속 호출되는 경로(`Persistence.mc`, `Preloader.mc`, `SessionStore.mc`)가 있는지 전수 점검하라!
2. **메모리 주의**: 실기기 FR55 `totalMemory = 126,992 B` 확인됨(현재 `profile` 피크 `94,768 B`, 여유 `32 KB`로 충분). 단 `test` 빌드가 현재 `128,611 B / 131,072 B`이므로 바이트코드 증가는 최소화하라(상수 256개 배열 리터럴이 바이트코드를 키우면 `bootStep` 분리 초기화 + 4x 언롤링이 코드 크기에 훨씬 유리할 수 있음 — `build.sh test`와 `build.sh release` 크기를 반드시 비교 확인!).

---

## 결함 2 (UX 치명): 목록 화면 전체 `UP` / `DOWN` 방향 반전

### 현상
- 홈 루틴 선택 화면에서 `UP`을 누르면 목록이 아래로 내려가고, `DOWN`을 누르면 위로 올라감.

### 원인 (`source/ui/Keymap.mc:73-87`, `source/ui/UiState.mc:183-190, 243-254`)
- `Keymap.argument()`가 `var dir = key == DOWN ? -1 : 1;`을 숫자 조절(`A_ADJ_WEIGHT`, `A_ADJ_REPS`)과 목록 이동(`U_HOME_MOVE`, `U_GATE_MOVE`, `U_MOVE`)에 공용으로 사용함.

### 수정 요구사항
- **목록 이동 방향(가민 표준)**:
  - `UP` = 이전 항목(위, 인덱스 **`-1`**)
  - `DOWN` = 다음 항목(아래, 인덱스 **`+1`**)
  - 적용 화면: 홈 루틴 선택(`U_HOME_MOVE`), 이전 운동 이어하기 게이트(`U_GATE_MOVE`), 설정(`MENU`), 종목 전환(`REORDER`), 세트 추천 설정(`SETTINGS`), 종료 확인(`CONFIRM`)
- **숫자 조절 방향(직관 유지)**:
  - `UP` = 증가(**`+1`**), `DOWN` = 감소(**`-1`**)
  - 적용 화면: 무게 조절(`A_ADJ_WEIGHT`), 횟수/시간 조절(`A_ADJ_REPS`), 휴식 시간 변경 피커(`UiState.PIN`, `±15초`)
- **주의**: `UiState._move(dir)`에서 `PIN`은 숫자(`+15초`/`-15초`)이고 나머지 오버레이는 목록이다! `Keymap.argument` 또는 `UiState`에서 부호 규칙이 헷갈리지 않도록 명확히 분리하고, 기존 테스트(`test/InputKeymapTest.mc`, `test/SessionCoreTest.mc` 등)도 올바른 가민 방향(`DOWN → +1`, `UP → -1` on lists; `UP → +1`, `DOWN → -1` on `PIN`/weight/reps)으로 업데이트하라!

---

## 결함 3 (검증 구멍 보강): 루틴 진입 → 저장(CRC) → 화면 갱신 E2E 스모크 테스트 추가

- 기존 40개 테스트 중 어느 것도 실제 루틴 진입 → `Persistence.step()`(첫 `SessionStore.seal()` + `Bytes.crc16`) → `ViewModel.refresh()` 흐름과 목록 `UP/DOWN` 방향을 끝까지 밟지 않았다.
- 기존 테스트 파일(`test/SessionCoreTest.mc` 또는 `test/InputKeymapTest.mc`)에 컴팩트하게 추가(신규 `(:test)` 함수를 추가할 경우 `tools/run_tests.py`의 `EXPECTED`에도 등록하되, `test` 빌드 `130 KB` 이하를 유지하기 위해 기존 테스트 확장 권장):
  1. `PH_IDLE` 홈 목록에서 `Keymap.DOWN` → `UiState.home`이 `0 → 1` 증가, `Keymap.UP` → `1 → 0` 감소 검증 (`GATE`, `MENU`, `REORDER` 목록도 동일 방향; `PIN`은 `UP → +15초`, `DOWN → -15초` 검증!).
  2. 루틴 진입 → `SessionCore.ready()` → `ViewModel.refresh(CM_ALL)` → `Persistence.step()` (`SessionStore.seal()` + `crc16` 실행) → `PH_PREP → PH_IN_SET → PH_REST_RUNNING` 전환 시 `ViewModel.refresh()` 전부 정상 동작 검증.

---

## 검증 (시뮬레이터 띄우지 말 것!)
1. `python3 tools/lint.py` (0 violations)
2. `./tools/build.sh release` (크기 확인)
3. `./tools/build.sh profile` (크기 확인)
4. `./tools/build.sh test` (`< 130 KB` 확인)
5. 수정한 파일 목록, `Bytes.crc16`의 예상 VM 명령어 절감 비율, `crc16`이 한 콜백에서 2회 이상 불리는 경로 유무 점검 결과를 간결하게 보고하라.
