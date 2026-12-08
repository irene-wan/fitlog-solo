# BRIEF-W1B-OPUS-HW-PATCH — FR55 실기기 측정 기반 3건 패치 (5~10분 컷)

- **담당**: Claude Code (`opus`, `high`) — `/diagnosing-bugs` + `/tdd` 스킬 활용
- **목표**: 실기기 `FITPROBE` 측정 결과(FR55 FW `11.03`, `kor`)에서 확인된 3건만 깔끔하게 패치한다.
- **절대 금지**:
  - **아래 허용 파일 외 수정 금지** (`source/core/`, `source/app/`, `source/seed/`, `data/`, `docs/01..docs/10`, `/Volumes/GARMIN` 절대 건드리지 말 것).
  - **`tools/run_tests.py` 실행 금지!** (Connect IQ 시뮬레이터 GUI 창을 띄우지 말 것. 컴파일 검증까지만 수행 — 시뮬레이터 테스트는 PM이 병렬 작업 종료 후 1회 통합 실행한다.)

---

## 허용 수정 파일 (Strict File Ownership)

1. `source/ui/InputAdapter.mc`
2. `test/InputKeymapTest.mc`
3. `source/ui/screens/Wireframe.mc`
4. `source/ui/ViewModel.mc`
5. `tools/install_device.py`

---

## 작업 1: 실기기 `HOLD BACK` / `HOLD START` 활성화 및 2.5초 먹통 버그 수정 (`/diagnosing-bugs` + `/tdd`)

### 실기기 근거 (`/Users/seung/.gemini/antigravity/brain/962f5c0c-539e-49e2-abc5-10ddb1789396/scratch/FITPROBE_run1.TXT` 반드시 먼저 읽을 것)
- **`HOLD START` (`KEY_ENTER = 4`)**: 1.4~2.4초 홀드해도 `onKeyPressed(4)` + `onKeyReleased(4)` 모두 100% 정상 수신. OS 가로채기 없음.
- **`HOLD BACK` (`KEY_ESC = 5`)**:
  - 짧은 탭 (`~451ms`까지 관찰됨, 예: `285526→285977`): `press(5) → onBack() → release(5)` 정상 수신.
  - 긴 홀드 (`~1초+`, 5회 중 5회): **`press(5)`만 오고 `onBack()`도, `onKeyReleased(5)`도 영구히 안 옴!** OS 가로채기/앱 종료는 없음.

### 현재 `source/ui/InputAdapter.mc` 결함
1. `RawHold.enabled = false` 상태로 비활성화되어 있어 실기기에서 `HOLD BACK` / `HOLD START`가 전혀 작동하지 않는다.
2. `BACK` 홀드 임계값이 `500ms`라 실기기 짧은 탭 최대치(`451ms`)와 여유가 49ms뿐이다.
3. **치명적 2.5초 먹통 버그**:
   - `RawHold.due()`가 `HOLD_BACK`을 발화(`fired = true`)한 뒤에도 `key = BACK`을 `STUCK_MS(3000ms)`까지 유지한다.
   - FR55 실기기는 `HOLD BACK` 후 `onKeyReleased(5)`를 절대 보내지 않으므로, 사용자가 `HOLD BACK`으로 종목 전환(`REORDER`)을 연 뒤 2.5초 안에 `BACK`을 짧게 눌러 닫으려 하면 `RawHold.blocks(BACK) == true`가 되어 **`BACK` 버튼이 2.5초간 완전히 먹통**이 된다!
   - 또한 `HOLD BACK` 후 `UP`/`DOWN`을 누르면 `RawHold.pressed(0)` → `other(0)` → `cancel()`이 `abandoned |= (1 << BACK)`을 세팅하고, `STUCK_MS` 만료 `cancel()`도 `abandoned`를 세팅한다.

### 수정 요구사항 (`source/ui/InputAdapter.mc` + `test/InputKeymapTest.mc`)
1. `RawHold.enabled = true`로 활성화하고 상단 주석을 실기기 FR55 FW 11.03 검증 완료로 갱신한다.
2. `BACK` 홀드 임계값을 **`550ms`**로 상향한다 (`START`는 `600ms` 유지).
3. `RawHold` 상태 기계를 실기기(FR55: `HOLD BACK` 뒤 `onKeyReleased` 미전달)와 시뮬레이터(`onKeyReleased` 정상 전달) **양쪽 모두**에서 완벽히 동작하도록 수정한다:
   - `due()`가 홀드를 발화(`fired = true`)한 뒤, **새로운 `onKeyPressed(k)`**가 도착하면 이전 홀드는 이미 끝난 것이므로 `abandoned`를 남기지 않고 깨끗이 리셋한 뒤 새 입력(`onBack()` 또는 새 `begin()`)이 즉시 통과해야 한다.
   - `fired == true` 상태에서 다른 키(`UP`/`DOWN`)가 눌리거나 `STUCK_MS`가 만료되어 정리될 때도, 이후 새 `BACK`/`START` 짧은 탭이 `abandoned`에 막히지 않아야 한다.
   - 반대로, 사용자가 손가락을 떼면서(새 press 없이) 시뮬레이터/기기에서 늦은 `onKeyReleased(k)`나 잔여 `onBack()`/`onSelect()`가 도착하는 경우는 중복 짧은 입력으로 오발화하지 않도록 막아야 한다.
4. `test/InputKeymapTest.mc`에 아래 시나리오 단위 테스트를 컴팩트하게 추가한다 (`test` 빌드 RAM 여유가 ~7KB이므로 헬퍼를 간결하게 작성):
   - FR55 `HOLD BACK` (`release(5)` 미전달) → 300ms 뒤 짧은 `BACK` 탭(`onKeyPressed(5)` + `onBack()`, `REORDER` 화면처럼 `HOLD_BACK == A_NONE`인 상황) 즉시 성공
   - FR55 `HOLD BACK` (`release(5)` 미전달) → `DOWN` 입력 → 짧은 `BACK` 탭 즉시 성공
   - FR55 `HOLD BACK` (`release(5)` 미전달) → `STUCK_MS` 경과 후 짧은 `BACK` 탭 즉시 성공
   - 시뮬레이터 `HOLD BACK` 후 늦은 `onKeyReleased(5)` 도착 시 중복 `BACK` 미발화
   - `450ms` 짧은 `BACK` 탭은 `HOLD_BACK`이 아니라 일반 `BACK`으로 처리 (`550ms` 임계 확인)
   - `HOLD START` (`600ms+`) 발화 후 늦은 `onKeyReleased(4)` 중복 미발화

---

## 작업 2: 실기기 한글 폰트 폭 반영 (`source/ui/screens/Wireframe.mc` + `source/ui/ViewModel.mc`)

### 실기기 근거 (FR55 `kor` 펌웨어 사진 실측)
- `FONT_SMALL`(22px)은 한글 11자(`"불가리안 스플릿 스쿼트"`)가 **`210 px`**에 달해 `138 px` 폭에서 겨우 4글자(`"불가리안..."`)만 나오고 잘린다.
- 원형 208×208 화면에서 `y=10` 현(chord) 폭은 약 `89px` (`TextCache.width(10) = 73px`)에 불과하다.

### 수정 요구사항
1. `Wireframe._work()` 상단 헤더 (`y=10`):
   - `headerPill == true`인 한글 라벨(`"중량 선택"`, `"웜업"`, `"시간 선택"`, `"일시정지"` 등)은 `Graphics.FONT_XTINY`로 그리고, 둥근 배경 박스도 `fillRoundedRectangle(56, 10, 96, 20, 5)` 수준으로 깔끔히 맞춘다.
   - `headerPill == false`라도 한글 텍스트(`"기록"`, `"웜업 기록"`, `"진행"`)는 `FONT_TINY` 또는 `FONT_XTINY`를 쓰고, 숫자 타이머(`02:30`, `+00:15`, `+15:00+`)만 `FONT_SMALL`(또는 `FONT_TINY`)로 표시해 원형 베젤과 겹치지 않게 한다. (가능하면 `ViewModel`에 불필요한 새 필드를 늘리지 않고 `headerPill` 또는 `header` 길이/조건으로 간결하게 처리하거나, `FONT_TINY`로 통일해도 0.0 KB 오버헤드라면 `headerPill`만 `FONT_XTINY`, 비-필은 `FONT_TINY` 권장!)
2. `Wireframe._classic()` (`y=34` 제목, `y=91` 중앙 목록):
   - `y=34` 제목을 `FONT_SMALL` → **`FONT_XTINY`**로 변경하고 `ViewModel.mc`의 `PIN` 제목 `TextCache.fit(..., Graphics.FONT_XTINY, 34)`와 일치시킨다 (긴 종목명이 4글자로 잘리는 현상 제거).
   - `y=91` 중앙 강조 행(`rowMid`)을 `FONT_SMALL` → **`FONT_TINY`**로 변경하고 `ViewModel.mc` `_list()`의 `TextCache.fit(..., Graphics.FONT_TINY, 91)`와 일치시킨다.
3. 기존 원칙 유지: `Wireframe.render()` 내 문자열 할당/포맷/폭 측정 0회 유지 (`lint.py` 0건).

---

## 작업 3: `tools/install_device.py` 실기기 안전 보강

1. `bin/release/FITSOLO2.prg`뿐 아니라 프로파일 빌드 **`bin/profile/FITSOLO2P.prg`**도 입력으로 허용하되, 워치 설치 파일명은 항상 `GARMIN/APPS/FITSOLO2.PRG`(로그는 `LOGS/FITSOLO2.TXT`)로 안전 설치한다. (`FITSOLO.PRG`나 그 외 알 수 없는 파일명은 기존처럼 엄격히 거부, `FITSOLO.PRG` SHA-256 전후 무결성 검증 유지.)
2. 설치 시 macOS AppleDouble 쓰레기 파일(`._FITSOLO2.PRG`, `._FITSOLO2.TXT`, `._FITPROBE.PRG`, `._FITPROBE.TXT`)이 있으면 자동 정리해 `CIQ_LOG.YML`의 `Signature check failed` 경고를 방지한다. (**절대 `FITSOLO.PRG` 및 관련 파일은 건드리지 말 것.**)
3. 선택 옵션 2개 추가:
   - `--remove-probe`: 요청 시에만 `APPS/FITPROBE.PRG` 및 `APPS/LOGS/FITPROBE.TXT` 삭제 (`FITSOLO.PRG` SHA-256 검증 유지).
   - `--eject`: 설치 및 무결성 검증 성공 후 macOS `diskutil eject <volume>` 실행.

---

## 검증 (시뮬레이터 띄우지 말 것!)

수정 완료 후 아래 4개 명령만 실행하고 결과를 간결하게 보고하라:
1. `python3 tools/lint.py`
2. `./tools/build.sh release`
3. `./tools/build.sh profile`
4. `./tools/build.sh test` (빌드 성공 및 메모리 잔여량 확인)
5. `python3 -m py_compile tools/install_device.py`
