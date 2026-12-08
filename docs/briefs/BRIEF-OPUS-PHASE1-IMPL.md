# PM 브리프 D — Phase 1 Zero-Lag 코어 & 툴체인 구현 (Claude Opus xhigh)

> **발신**: FITLOG Solo v2 PM  
> **수신**: 수석 구현 리드 (Claude Code Opus 5.5, `xhigh` effort)  
> **단일 최종 기준선**: **`docs/10-V2-PHASE1-CONTRACT.md`** (모든 P0 수정과 UX↔아키텍처 조정이 동결됨)  
> **참고 문서**: `AGENTS.md`, `docs/05-BUILD-AND-ENV.md`, `docs/07-V2-UX-INTERACTION-SPEC.md`, `docs/08-V2-ARCHITECTURE.md`, `docs/09-V2-ARCH-REVIEW.md`, `data/seed-readable.json`

---

## 1. 구현 미션 (야간 USB-Free 완전 검증 목표)

`docs/10-V2-PHASE1-CONTRACT.md`의 모든 P0 계약을 100% 준수하여 **FITLOG Solo v2 Phase 1 (M0 + M1 + M2 + M4 와이어프레임)**를 구현하고, 이 Mac의 Connect IQ SDK 9.3.0 (`fr55`)에서 **컴파일 · 정적 린트 · 시드 검증 · 단위 테스트 100% · 카나리 실패 탐지**까지 전부 실측 통과시켜라.

### 절대 준수 규칙
1. **실기기 워치(`/Volumes/GARMIN`) 절대 건드리지 말라** — `install_device.py` 스크립트는 작성·문법 검증만 하고 실행 금지.
2. **서명 키(`signing/developer_key.der`) 절대 커밋·출력 금지** (`git status` 청결 유지).
3. **`docs/01`~`docs/10` 기존 기획/감사 문서는 수정하지 말라** (구현 산출물과 `data/` 시드 파일, `tools/`, `source/`, `source-perf/`, `resources/`, `test/`, `harness/probe/`, `manifest.xml`, `*.jungle`만 생성/수정).
4. **시뮬레이터 통과를 실기기 속도 합격으로 과장 금지** — 실제 측정한 빌드 크기(`--build-stats 0`), 단위 테스트 결과, 시뮬레이터 메모리/로직 검증 결과만 정직하게 보고하라.
5. **SDK 3.4.2 (`fr55`) 준수**:
   - `Math.min`/`Math.max`/`Math.abs` 절대 사용 금지 (API 6.0.3) → `core/MathUtil.mc` 로컬 정수 함수 사용.
   - `manifest.xml` `minApiLevel="3.2.0"`, 새 UUID App ID (`b1e9d97831ec49d79635affec1236222`와 다름), 표시명 `FITLOG v2`.
   - `source-perf/{debug,profile,release}/Perf.mc` 상호배타적 디렉터리로 빌드별 `Perf` 심볼 충돌 0 보장.
   - `tools/lint.py` Zero-Lag 정적 가드 L1~L11 100% 통과.

---

## 2. 구현 체크리스트

1. **M0 툴체인 & 시드 파이프라인**:
   - `data/seed-v2.json` (기존 `data/seed-readable.json`은 원형 보존, `seedgen.py`가 v2 시드 검증·인코딩해 `data/exid.lock.json`, `resources/seed/seed.xml`, `source/seed/SeedMeta.mc` 결정적 생성; `--check` 지원). 기존 22종·6루틴 데이터 보존 + 모호한 항목(매달리기 중복/어시스트 의미/시티드로우 12~12)은 임의 훼손 없이 보수 보존 + `KG_UNSET` 구분.
   - `manifest.xml`, `monkey.jungle`, `profile.jungle`, `release.jungle`, `test.jungle`, `resources/strings/strings.xml`, `resources/drawables/` (런처 아이콘 `reference/launcher-icon.svg` 기반 35×35 PNG 생성 또는 호환 드로어블).
   - `tools/lint.py`, `tools/build.sh`, `tools/run_tests.py` (SDK 9.3.0 `monkeybrains.jar` SHA-256 조건부 exit 1 처리 + 기대 테스트 수/이름 일치 + `--canary` 실패 검증 + 시뮬레이터 hang 복구), `tools/install_device.py`, `tools/perflog.py`.
   - `harness/probe/` (`FITPROBE` 별도 UUID 프로브 앱 — Key/Flash/Mem/Vibe/Text/Res/Log 프로브 포함, `fr55` 컴파일 통과).
2. **M1 순수 코어 + 복구 코덱 (`source/core/`)**:
   - `Ids.mc`, `MathUtil.mc`, `Bytes.mc` (`CRC-16/CCITT-FALSE`, `u16`, `s16`, `u32`, `put16`, `put32`), `Catalog.mc` (`exId → denseIndex` 255B 역인덱스), `WeightModel.mc` (균등/비균등/보조/Coarse 물리 단위/`KG_UNSET`), `SessionStore.mc` (992B 고정 ByteArray, 64B 헤더, `memmove` 인덱스 재매핑, W1 삽입, 60세트/16슬롯 한도), `DualAnchor.mc` (Pure O(1), 오프그리드 `41.3→40.0kg` 직접 상속, 이상치/힌트 분리, 전략 3종), `SessionCore.mc` (1클릭 첫 세트, `REST_RUNNING`/`REST_DONE`/`REST_EXTENDED`, `TIMED_READY`/`RUNNING`/`PAUSED`/`DONE`, `UNDO_LAST` compact `seq`, `MOVE_NEXT`+교대 핀, `REST_PIN` 소유자 고정), `Planner.mc` (P1 스텁), `HistoryCodec.mc` (L1 9B, L2 15B+7B `u16` reps).
3. **M2 + M4 앱 연결 & Phase 1 기능적 와이어프레임 UI (`source/App.mc`, `source/app/`, `source/ui/`, `source-perf/`)**:
   - `Scheduler.mc` (단일 Timer, 스냅샷 후 단일 출구 재무장, `_active==0` 정지), `TaskQueue.mc`, `EventBus.mc`, `Clocks.mc`, `Feedback.mc` (`VibeProfile` 1개 재사용 5/3/2회), `Persistence.mc` (Zero-I/O `markDirty`, A/B 세션 + A/B 프로필 + `REST_PIN` 의도 재생, `FINISHING→L2→L1→EMPTY` 장애 복구 순서), `Preloader.mc`, `Lifecycle.mc`, `Dispatcher.mc`.
   - `MainView.mc` (유일한 View, 유일한 `dc.clear()`, 0할당 draw), `ViewModel.mc` (변경 시점 문자열 캐시, 원형 현 폭 공식 `y=34 → 138px` 준수), `TextCache.mc` (`fitTextToArea` nullable 처리, 24슬롯 LRU), `Pal.mc` (8색 시맨틱 상수), `UiState.mc`, `InputAdapter.mc` (Behavior 모드 기본, `HOLD DOWN`/`LIGHT` 0바인딩), `Keymap.mc`, 공용 렌더러(`screens/` — 홈, 이어하기 게이트, 운동 횟수/중량/Coarse, 시간 4상태, 휴식 진행/Coarse/완료/연장, 컨텍스트 메뉴(10초 Undo 부스팅·큰단위·W1·휴식고정·종료), 순서 변경(교대 핀), 휴식 고정 피커, 종료 확인, 요약).
4. **단위 테스트 스위트 (`test/`) & 전체 검증 실행**:
   - `docs/09` §6의 필수 회귀 시험 벡터 전량 구현(코덱/CRC/시드, WeightModel/DualAnchor/W1/Undo 300x/난수 불변식, 상태/휴식 `BACK×3`/시간 4상태/30분 게이트/교대 핀/키맵, Scheduler/Persistence A·B 손상 및 `FINISHING` 전원 장애 복구) + `test/CanaryTest.mc` (`(:canary)`).
   - 아래 명령 전부 직접 실행해 통과 증거를 확보하라:
     1. `python3 tools/seedgen.py --check`
     2. `python3 tools/lint.py`
     3. `./tools/build.sh debug && ./tools/build.sh profile && ./tools/build.sh release && ./tools/build.sh probe`
     4. `python3 tools/run_tests.py` (100% PASS)
     5. `python3 tools/run_tests.py --canary` (의도된 실패 정상 탐지 확인)

---

## 3. 완료 보고 형식

최종 출력에 아래를 정직하고 간결하게 보고하라:
1. 생성된 주요 파일 목록 및 아키텍처 준수 요약
2. 빌드 모드별(`debug`, `profile`, `release`, `probe`) 컴파일 결과 및 `--build-stats 0` 섹션 크기 수치
3. `lint.py`, `seedgen.py --check`, `run_tests.py`(총 테스트 수 및 통과 수), `--canary` 실측 결과
4. 남은 제약 또는 Codex 코드 감사관이 중점 확인해야 할 부분
