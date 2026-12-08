# PM 브리프 E — Phase 1 완성 · 빌드 검증 · 회귀 테스트 구현 (Codex `gpt-6.2-sol`, `xhigh`)

> **발신**: FITLOG Solo v2 PM  
> **수신**: 수석 구현 & 검증 엔지니어 (OpenAI Codex `gpt-6.2-sol`, `xhigh` reasoning)  
> **배경**: Claude Opus (`xhigh`)가 M0 기반(`manifest.xml`, `*.jungle`, `tools/seedgen.py`, `tools/build.sh`, `resources/`, `source-perf/*`), M1 순수 코어 전체(`source/core/*` 11개 파일), `source/app/Clocks.mc`, `source/app/Scheduler.mc`까지 완성한 직후 5시간 사용 한도에 도달했습니다. 이제 당신이 바통을 이어받아 **Phase 1 전체(M0+M1+M2+M4+회귀 테스트+프로브 앱)를 완성하고 0 경고/0 오류 빌드 + lint 0 위반까지 마감**해 주세요.

---

## 1. 필독 기준선

1. **`docs/10-V2-PHASE1-CONTRACT.md`** — **단일 최종 기준선** (모든 P0 수정과 UX↔아키텍처 조정이 동결됨)
2. `AGENTS.md`, `docs/05-BUILD-AND-ENV.md`, `docs/07-V2-UX-INTERACTION-SPEC.md`, `docs/08-V2-ARCHITECTURE.md`, `docs/09-V2-ARCH-REVIEW.md`
3. 이미 구현된 파일 전수 검토:
   - `manifest.xml`, `monkey.jungle`, `profile.jungle`, `release.jungle`, `test.jungle`, `canary.jungle`
   - `source/core/*` (11개 파일), `source/app/{Clocks,Scheduler}.mc`, `source-perf/{debug,profile,release}/Perf.mc`, `source/App.mc`
   - `tools/{seedgen,make_icon}.py`, `tools/build.sh`, `test/BytesTest.mc`

---

## 2. 절대 준수 규칙

1. **`/Volumes/GARMIN` 절대 접근 금지** (`install_device.py`는 스크립트 작성·구문 검증만, 실행 금지).
2. **`signing/developer_key.der` 절대 커밋/출력 금지**.
3. **`docs/01`~`docs/10` 및 `data/seed-readable.json` 수정 금지**.
4. **SDK 3.4.2 (`fr55`) 준수**:
   - `Math.min/max/abs` 금지 (로컬 `MathUtil` 사용).
   - `source/app/Scheduler.mc` 110행 `var has` 예약어 컴파일 오류 즉시 수정.
   - 기존 `source/core/*` 코드도 `docs/10-V2-PHASE1-CONTRACT.md`의 모든 P0 계약(992B 헤더, CRC-16, `s16`, `REST_RUNNING`/`REST_DONE`/`REST_EXTENDED`, `TIMED_DONE`, `KG_UNSET`, Coarse 물리 단위, W1 60% 반올림, 오프그리드 41.3→40.0 전파, 이상치/힌트 분리, compact `seq`, L1 9B/L2 u16 등)과 100% 일치하는지 교차 점검하고 어긋난 곳이 있으면 바로 수정하라.
5. **Zero-Lag 정적 규칙**: `tools/lint.py`(L1~L11)가 모든 `source/` 및 `source-perf/`에 대해 **위반 0건**이어야 한다.
6. **코드 크기 관리**: FR55 128KB 힙 안에 코드+데이터가 들어가므로, 중복 렌더러/거대 문자열 리터럴/불필요한 객체 생성을 피하고 공용 렌더러 헬퍼로 깔끔하게 구성하라. (`--build-stats 0` 수치를 최종 보고에 포함!)

---

## 3. 반드시 완성해야 할 산출물

### A. `source/app/` (Zero-I/O 오케스트레이션 완성)
- `Scheduler.mc` (`var has` 예약어 수정 + 스냅샷/단일 출구 재무장/0Hz 정지/32비트 모듈러 비교 확인)
- `TaskQueue.mc` (고정 링 버퍼, 시분할 Cold/Warm 작업, 세션/슬롯 revision 가드)
- `EventBus.mc` (고정 링 버퍼, overflow 정책 명확화)
- `Feedback.mc` (`Attention.vibrate` `VibeProfile` 1개 재사용 + `Scheduler` 간격 호출: 기본 휴식 5회 / 연장 완료 3회 / 시간 완료 2회; 단순 중량 조절로 끊지 않고 세트 진입/화면 이탈 시에만 취소)
- `Persistence.mc` (유일한 `Storage.setValue` 사용처: Zero-I/O `markDirty`, `DEBOUNCE_MS=1500` / `MAX_DIRTY_MS=8000`, 세션 A/B 키 `1`/`2` + 프로필 A/B 키 `3`/`5`, CRC-16·magic·schema·gen-parity 검증, **`FINISHING` A/B → 종목별 L2 멱등 upsert → L1 재구성 → `EMPTY` A/B** 복구 순서, `DISCARD` 시 상위 gen `EMPTY` 저장, `REST_PIN` 의도 재생, `onHide`/`onStop` 안전 flush, `StorageFullException` 처리)
- `Preloader.mc` (유일한 `Storage.getValue` / `Application.loadResource` 사용처: 부팅 시 시드·L1·프로필·A/B 로드 및 최초 시드 히스토리 1회 복사, 세션 시작 시 1종목씩 L2 로드→계획 계산→즉시 해제, 근육군별 이름 청크 로드)
- `Lifecycle.mc` (START_SESSION / RESUME_SESSION(30분 게이트 `0<=delta<1800` vs `>=1800`/시계역행) / FINISH_SESSION / DISCARD_SESSION)
- `Dispatcher.mc` (유일한 상태 진입점, due 전이 정규화 후 키 액션 라우팅, `Perf` 계측 훅)
- `source/App.mc` (`FitApp`: `onStart` I/O 0, `getInitialView` 단일 `[MainView, InputAdapter]`, `onStop` flush)

### B. `source/ui/` (단일 View · 0할당 드로잉 · Phase 1 기능적 와이어프레임)
- `Pal.mc` (8색 시맨틱 상수 — 어두운 파랑 `#0000FF` 텍스트 금지)
- `TextCache.mc` (24슬롯 평행 배열 LRU, `Graphics.fitTextToArea` nullable 처리, 실제 px 폭/높이/폰트 키, 원형 현 폭 공식 `2*sqrt(R^2-(y-R)^2)-16` 기준 `y=34 → 138px`)
- `UiState.mc` (Phase 파생 화면 + 오버레이 스택 깊이 ≤ 3, `Fine`/`Coarse`, `0kg(KG_UNSET)` 자동 Coarse 1회 진입, 10초 스마트 Undo 부스팅 커서 고정, 스마트 슈퍼세트 핀, 피커 열 때 `restOwnerSlot` 종목 고정)
- `ViewModel.mc` (상태 변경/무효화 시점에만 문자열 포맷·캐시 → `onUpdate` 내 할당 0!)
- `Keymap.mc` (`docs/07` & `docs/10` Phase 1 매핑: `HOLD DOWN`/`LIGHT` 0바인딩, `REST_DONE`/`REST_EXTENDED`에서 `BACK=+15초` 최우선 및 연타 안전, `TIMED_READY`/`RUNNING`/`PAUSED`/`DONE`, `HOME→START` 1클릭 첫 세트 직행, Phase 2 메뉴 항목 숨김)
- `InputAdapter.mc` (Behavior 모드 기본 + Raw HOLD START/BACK 가드 3종 격리 — 기본 OFF)
- `MainView.mc` (유일한 `WatchUi.View`, 유일한 `dc.clear()`, `onShow`/`onHide` 훅)
- `screens/` 공용 와이어프레임 렌더러 (홈, 이어하기 게이트, 로딩 프레임, 운동 횟수/중량/Coarse, 시간 4상태, 휴식 진행/Coarse/완료/연장, 컨텍스트 메뉴, 순서 변경(스마트 교대 핀), 휴식 고정 피커, 종료 확인, 요약)

### C. `harness/probe/` (`FITPROBE` 독립 프로브 앱)
- `harness/probe/manifest.xml` (별도 새 UUID — `FITSOLO` 및 `FITSOLO2`와 다름, 표시명 `FITPROBE`, `minApiLevel="3.2.0"`), `harness/probe/monkey.jungle`, `harness/probe/resources/`, `harness/probe/source/` (KeyProbe, FlashProbe, MemProbe, VibeProbe, TextProbe, ResProbe, LogProbe 메뉴 전환 실행 가능). `./tools/build.sh probe` 경고·오류 0 통과!

### D. `tools/` 완성
- `tools/lint.py`: `docs/08` §6-6의 L1~L11 전체 정적 검사 (경로 예외 정확히 적용, 위반 0건 통과)
- `tools/run_tests.py`: SDK 9.3.0 `monkeybrains.jar` SHA-256 검증 조건부 exit 1 허용, 기대 `(:test)` 개수·이름 일치 확인, `--canary` 모드(의도된 실패를 반드시 감지해 exit 0으로 자가검증 통과 보고), 시뮬레이터 hang 타임아웃(180s) & 재시작 복구.
- `tools/install_device.py`: `FITSOLO2.PRG` 전용 안전 설치기 (`FITSOLO.PRG` SHA-256 전후 불변 검증, 백업, `fsync`+`os.replace`, `APPS/LOGS/FITSOLO2.TXT` 생성, 대화형 확인 — **야간 실행 금지, `py_compile` 검증만**).
- `tools/perflog.py`: CSV 로그(`B/I/S/L/M/W/E`) p50/p95/max·메모리 피크·wakeups/min 리포트 생성기.

### E. `test/` 전체 Phase 1 회귀 단위 테스트 스위트
`docs/09` §6의 필수 회귀 시험 벡터를 모두 `(:test)`로 구현:
- `BytesTest.mc` (기존 확장: `00/7F/80/FF`, `s16`, `u32`, CRC-16 표준 벡터 + `00↔FF` 반전 탐지)
- `WeightModelTest.mc` (균등·비균등·보조·Coarse 물리 단위·`KG_UNSET`·`41.3→40.0` 격자 밖)
- `DualAnchorTest.mc` (18+ 결정표 벡터 × 전략 3종, 오프그리드 직접 상속, 이상치+힌트 분리, W1 60% 반올림 & 앵커/L1·L2 격리)
- `SessionCoreTest.mc` (1클릭 첫 세트, `REST_RUNNING`/`REST_DONE`/`REST_EXTENDED` `BACK×3` 연타 안전, `TIMED_READY/RUNNING/PAUSED/DONE` 32초 조기 종료 및 300→305초 보정, `UNDO_LAST` 300회 반복 + 500스텝 난수 불변식 I1~I6, `MOVE_NEXT`+교대 핀+휴식 소유자 유지, `REST_PIN` +30초 동기화, 60세트/16슬롯 한도, 30분 이어하기 게이트 `1799s`/`1800s`/역행, 10초 Undo 부스팅 경계)
- `PersistenceCodecTest.mc` (992B 왕복, CRC/길이/parity/미래 schema 검증, A/B 손상 주입, L1 9B + L2 254/255/256/300초 왕복, `FINISHING→L2→L1→EMPTY` 단계별 전원 장애 재개, `DISCARD` 상위 gen `EMPTY`, 프로필 A/B + `REST_PIN` 의도 재생)
- `SchedulerMathTest.mc` (`onFire` 중 `set/clear` 스냅샷·단일 출구 재무장, `_active==0` 정지, 32비트 `getTimer` 랩어라운드 `0x7FFFFFF0→0x80000010`/`0xFFFFFFF0→0x00000010`, 지연 틱 1회 스킵)
- `InputKeymapTest.mc` (`HOLD DOWN`/`LIGHT` 0바인딩, 모든 HOLD 보너스의 비-HOLD 경로 존재, Raw HOLD 가드 3종 및 중복 실행 차단)
- `CanaryTest.mc` (`(:canary)` 의도적 실패 1건 — `test.jungle`에서는 제외, `canary.jungle`에서만 포함)

---

## 4. 완료 전 직접 실행 & 검증 명령 (반드시 전부 PASS 확인)

```bash
python3 tools/seedgen.py --check
python3 tools/lint.py
python3 -m py_compile tools/seedgen.py tools/lint.py tools/run_tests.py tools/install_device.py tools/perflog.py
./tools/build.sh debug
./tools/build.sh profile
./tools/build.sh release
./tools/build.sh test
./tools/build.sh canary
./tools/build.sh probe
```
*(참고: 시뮬레이터 테스트 실행 `python3 tools/run_tests.py`는 샌드박스에서 GUI/소켓이 막힐 수 있으므로 시도해 보고 막히면 PM이 호스트 셸에서 직접 실행할 수 있게 명시해 주세요. 컴파일 6종 + lint + seedgen은 샌드박스 안에서 100% 통과시켜야 합니다!)*

완료 후 빌드 6종의 `--build-stats 0` 섹션 크기, lint/seedgen 결과, 구현 중 기존 `source/core/`에서 발견·수정한 버그가 있다면 함께 간결히 보고해 주세요.
