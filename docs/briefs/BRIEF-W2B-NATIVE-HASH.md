# BRIEF-W2B-NATIVE-HASH — FR55 속도 대수술 B: 세션 봉인 250ms → <5ms (네이티브 SHA-256)

- **담당**: Claude Code (`opus`, `high`) — `/diagnosing-bugs` + `/tdd`
- **근거 문서**: `docs/12-CODEX-LATENCY-DIAG.md` §3 필독!
- **절대 금지**:
  - **아래 허용 파일 외 수정 금지** (`Dispatcher.mc`, `MainView.mc`, `ViewModel.mc`, `Wireframe.mc`, `InputAdapter.mc`, `Keymap.mc`, `UiState.mc`, `Catalog.mc`, `WeightModel.mc`, `data/`, `test/InputKeymapTest.mc`, `test/SessionCoreTest.mc`, `test/WeightModelTest.mc`, `test/DualAnchorTest.mc`, `test/Fixture.mc`는 병렬 탭 A/C가 수정 중이므로 절대 건드리지 말 것! `/Volumes/GARMIN`도 금지).
  - **`tools/run_tests.py` 실행 금지!** (시뮬레이터 GUI 띄우지 말 것.)
  - **기존 외부 메서드 시그니처 유지**: `Persistence.step()`, `Persistence.pending()`, `Persistence.markDirty(...)`, `Persistence.flushBeforeHide()`, `SessionStore.seal()`, `SessionStore.validate(...)`의 호출자 호환성 100% 유지!
  - **코어 순수성 유지**: `source/core/SessionStore.mc`는 `Toybox.Lang`만 import (절대 `Toybox.Cryptography`를 `source/core/`에 넣지 말 것!). `Toybox.Cryptography`는 `source/app/Persistence.mc` / `Preloader.mc` 경계에서만 사용!

---

## 허용 수정 파일 (Strict File Ownership)

1. `source/core/SessionStore.mc`
2. `source/app/Persistence.mc`
3. `source/app/Preloader.mc`
4. `test/PersistenceCodecTest.mc`

---

## 대수술 목표: 세션 봉인 `250ms` → `< 5ms` (50배 이상 단축)

### 실기기 문제
- `FITSOLO2_run2.TXT` 실측: 세션 저장 21건 중앙값 = **CRC 248ms (83.4%) + Flash 49ms = 297ms**!
- 코덱스가 FR55 SDK (`Devices/fr55/fr55.api.debug.xml`, `fr55.bin`)에서 네이티브 **`Toybox.Cryptography.Hash` (`HASH_SHA256`, API 3.0.0+, FR55 API 3.4.2)** 지원을 확인함.

### 설계 (Zero-Copy Schema 3 + Schema 2 하위 호환 폴백)
1. **세션 Schema 3 (`LEN = 1240 B` = 기존 `1232 B` 본문 + `8 B` SHA-256 태그)**:
   - `SessionStore.mc`:
     - `const LEN = 1240;` (`TAG_OFF = 1232`, `TAG_LEN = 8`, `SCHEMA = 3`, `SCHEMA_CRC = 2`, `LEN_CRC = 1232`)
     - 기존 오프셋(`0..1231`, `PREVKG_OFF = 992`, `PREVREPS_OFF = 1112`)은 **1바이트도 변경하지 않는다!**
     - **`var sealer as Method? = null;` (또는 `tagFn` / `Persistence` 경계 호출)**:
       - 더 깔끔한 Zero-Copy 방식:
         - **봉인 시**: `SessionStore.prepareSeal(schema, len)`가 매직·스키마·총길이(`1240`)·`H_CRC = 0`을 채우고 `buf[1232..1239]`를 0으로 지운다.
         - `Persistence`의 네이티브 `Hash` 어댑터(`_hash`)가 **`buf` 전체(1,240B)를 `slice`/복사 0회로 `hash.update(buf)` → `var d = hash.digest()` → `buf[1232..1239] = d[0..7]`**로 기록한다!
         - **검증 시 (`Preloader.selectSession` / `SessionStore.validate`)**:
           - `b.size() == 1240 && b[H_SCHEMA] == 3`: 8바이트 태그를 임시 로컬 변수(8B 복사)로 보관 → `b[1232..1239]` 0화 → `hash.update(b)` → `digest[0..7]` 비교 → `b[1232..1239]` 원복! 불일치 시 `V_CRC`, 일치 시 기존 필드/홀짝/범위 검증(`validateBody`) 실행!
           - `b.size() == 1232 && b[H_SCHEMA] == 2`: 기존 CRC-16 검증 경로 그대로 통과 (하위 호환 + 네이티브 해시 미지원 시 자동 폴백!).
           - `b[H_SCHEMA] > 3`: `V_FUTURE` 유지!
     - **주의 (부팅 초기화 & 안전장치)**:
       - `Preloader.bootStep` stage 13 (`Bytes.crcInit()` 자리)에서 `new Cryptography.Hash({:algorithm => Cryptography.HASH_SHA256})` 1회 생성 + 알려진 테스트 벡터(`"abc"` 등 3바이트) 자가검증 통과 시 `useNativeHash = true`로 활성화 (예외/미지원 시 안전하게 schema 2 CRC-16 폴백!).
       - 만약 이미 스토리지에 schema 3 레코드가 있는데 네이티브 해시 초기화에 실패하면 `sessionLocked = true; ERR_IO`로 잠그고 덮어쓰기 금지.
       - **단위 테스트 호환**: `SessionStore.seal()` 및 `SessionStore.validate(b, parity)`를 테스트가 직접 호출할 때도 동작해야 한다! (`SessionStore`에 optional `hasher` 훅이 설정돼 있으면 schema 3, 미설정이면 schema 2 CRC-16, 또는 `Persistence.initHash()` 호출 시 훅 등록 → 테스트에서도 네이티브 SHA-256 경로와 CRC-16 경로 둘 다 100% 검증 가능!)
2. **디바운스 상향 (`Persistence.mc`)**:
   - `DEBOUNCE_MS`: `1500` → **`2500`** ms (사용자가 무게를 고르는 1~2초 사이에 불필요한 저장이 끼어들지 않게!). `MAX_DELAY_MS = 8000` 유지.
3. **`test/PersistenceCodecTest.mc` 업데이트 (컴팩트하게 — `test` 빌드 130 KB 이하 유지!)**:
   - Schema 3 (네이티브 SHA-256 1,240B) 봉인 → `validate == V_OK` + 첫 바이트/중간 바이트/끝 태그 바이트(1239) 변조 시 `V_CRC` 거절 검증.
   - Schema 2 (1,232B CRC-16) 기존 레코드와 Schema 3 레코드 혼재 시 최신 세대 선택 및 마이그레이션 검증.
   - 기존 모든 테스트(`abDamageAndDiscard`, `warmupOnlyFinishKeepsHistory`, `finishSurvivesProfileFaults` 등) 통과 유지!

---

## 검증 (시뮬레이터 띄우지 말 것!)
1. `python3 tools/lint.py` (0 violations)
2. `./tools/build.sh release` & `./tools/build.sh profile` & `./tools/build.sh test` (바이트코드 크기 및 경고 0건 확인)
