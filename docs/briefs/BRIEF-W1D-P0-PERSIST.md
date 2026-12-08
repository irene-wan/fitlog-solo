# BRIEF-W1D-P0-PERSIST — 코덱스 감사 P0 저장·종료 복구 5분 컷 수정

- **담당**: Claude Code (`opus`, `high`) — `/diagnosing-bugs` + `/tdd`
- **근거 문서**: `docs/11-W1-CODEX-AUDIT.md`를 먼저 읽고 아래 할당 항목만 정확히 수정하라.
- **절대 금지**:
  - **아래 허용 파일 외 수정 금지** (`source/core/*`, `source/ui/*`, `test/Fixture.mc`, `test/DualAnchorTest.mc`, `test/SessionCoreTest.mc`는 병렬 탭 A가 수정 중이므로 절대 건드리지 말 것! `/Volumes/GARMIN` 및 `docs/`도 금지).
  - **`tools/run_tests.py` 실행 금지!** (시뮬레이터 GUI 띄우지 말 것.)
  - **중요 — 병렬 탭 A 연동 규칙**: 병렬 탭 A가 `SessionStore.LEN`을 `1144 → 1232`로 바꿀 예정이므로, `test/PersistenceCodecTest.mc`에서는 하드코딩된 `1144`/`1143`을 **`SessionStore.LEN`** / **`SessionStore.LEN - 1`**로 바꿔 양쪽 모두 호환되게 하라!
  - **메모리 주의**: `test` 빌드가 현재 125.3 KB / 131.0 KB (`~5.7 KB` 여유)이므로 신규 테스트는 간결하게 기존 테스트에 합치거나 짧은 헬퍼를 재사용하라.

---

## 허용 수정 파일 (Strict File Ownership)

1. `source/app/Lifecycle.mc`
2. `source/app/Persistence.mc`
3. `source/app/Preloader.mc`
4. `test/PersistenceCodecTest.mc`

---

## 수정 항목 (3건 — 모두 `docs/11-W1-CODEX-AUDIT.md` 근거)

### 1. [P0] 웜업만 완료한 세션을 운동 이력에 넣지 않도록 수정 (`Lifecycle.mc:30`)
- **문제**: W1 웜업만 완료하고 설정에서 "운동 종료"를 누르면 `SessionStore.seq() > 0` 조건을 통과해 L1·L2에 전 종목 생략 회차가 저장되어 기존 성공 기록이 밀려난다.
- **수정**:
  - `Lifecycle.mc`에서 완료된 **본세트 수**(`isMain(i) && stStatus(i) == ST_DONE`)를 직접 센다 (기존 `SessionStore.nSets()`, `SessionStore.isMain(i)`, `SessionStore.stStatus(i)`만 사용 — `SessionStore.mc` 수정 불필요!).
  - 완료 본세트가 0개(`mainDone == 0`)이면 L1/L2 기록 커밋을 타지 않고 **상위 세대 `EMPTY`로 세션을 닫는 폐기 경로**로 보내되, 이미 예약된 **프로필 변경(웜업 고정 / 휴식 고정)**은 유실되지 않고 별도로 보존되도록 처리한다.
  - 회귀 검증 목표: W1만 완료 후 종료해도 기존 모든 L1·L2 바이트가 100% 동일하게 보존되면서 고정한 프로필은 저장된다.

### 2. [P0] 프로필 미래 버전(`ERR_FUTURE`) 때문에 운동 종료가 영구 멈추지 않도록 수정 (`Persistence.mc:162`, `Preloader.mc:282`)
- **문제**: 키 3 또는 5에 미래 버전 프로필이 있으면 `selectProfile()`이 공유 `Persistence.error = ERR_FUTURE`를 남긴다. 이후 정상 세션을 완료·저장하려 하면 1단계 `FINISHING` 쓰기 후 공유 `error != ERR_NONE` 조건에 걸려 다음 단계(`L2 → L1 → EMPTY`)가 영원히 예약되지 않는다.
- **수정**:
  - `profileLocked` 상태(미래 프로필 보호로 인해 프로필 키만 쓰기 금지)와 **현재 커밋 작업의 일시/치명 오류**를 명확히 분리한다 (`Persistence.error`가 미래 프로필 경고 표시용이라면, `_finishPass()` / `step()`의 중단 조건이 `profileLocked` 때문에 세션·L2·L1·`EMPTY` 진행을 막지 않도록!).
  - 미래 프로필 키(3, 5)는 원본 바이트를 1비트도 건드리지 않으면서, 세션 `FINISHING → L2 → L1 → EMPTY` 커밋과 재부팅 후 `EMPTY` + 미래 프로필 원본 보존까지 완주하도록 한다.

### 3. [P1] `REST_PIN` 프로필 쓰기 실패가 저장 종료/폐기를 영구 차단하지 않도록 수정 (`Persistence.mc:176`)
- `docs/11-W1-CODEX-AUDIT.md`의 `[P1] 휴식 고정 재생 실패 때문에 저장 종료와 폐기가 밀리지 않도록 수정` 참조.
- 프로필 키 쓰기만 반복 실패하는 상황에서도, 사용자가 운동 저장 종료 또는 폐기를 요청했을 때 프로필 쓰기 재시도가 `_finishPass()` / `_saveSession(true)`를 영원히 가로막지 않도록 복구 경로를 분리한다 (프로필 쓰기가 성공 가능한 정상 상황에서는 기존과 똑같이 의도 세션을 먼저 봉인 → 프로필 다음 세대 저장 → 의도 해제 순서 유지!).

---

## 회귀 테스트 추가 (`test/PersistenceCodecTest.mc`, 컴팩트하게!)
1. 하드코딩 `1144` → `SessionStore.LEN`, `1143` → `SessionStore.LEN - 1` 정리.
2. W1만 완료 + 웜업 고정 후 종료 시 기존 L1·L2 바이트 100% 보존 + 세션 `EMPTY` + 프로필 고정 유지 검증.
3. 미래 버전 프로필(`SCHEMA + 1`) 존재 상태에서 정상 세션 완료→종료→재부팅 시 `EMPTY` 완료 및 미래 프로필 바이트 원본 보존 검증.
4. 프로필 키 쓰기 실패 주입 상태에서 `REST_PIN` 대기 중이어도 운동 종료/폐기가 데드락 없이 완료되는지 검증.

---

## 검증 (시뮬레이터 띄우지 말 것!)
1. `python3 tools/lint.py`
2. `./tools/build.sh release` (참고: 병렬 탭 A가 동시에 `source/core/`를 편집할 수 있으니 마지막에 한 번 더 확인)
3. `./tools/build.sh test`
