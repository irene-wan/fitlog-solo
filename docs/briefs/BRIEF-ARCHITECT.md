# PM 브리프 B — 수석 소프트웨어 아키텍트 (Software Architect)

> **발신**: FITLOG Solo v2 PM  
> **수신**: 수석 소프트웨어 아키텍트 (Rex / Claude Code Opus)  
> **단독 소유 산출물**: `docs/08-V2-ARCHITECTURE.md`  
> **작업 경계**: 이번 태스크는 **아키텍처 설계 전용**입니다. `source/` 구현 코드나 `docs/06`, `docs/07` 파일은 절대 수정하지 말고 오직 `docs/08-V2-ARCHITECTURE.md`만 작성하세요. (설계 리뷰 및 PM 승인 후 Phase 1 구현 착수)

---

## 1. 필독 문서 (반드시 전부 읽고 설계를 시작하세요)

1. `AGENTS.md` — 프로젝트 절대 원칙 및 금지 안티패턴
2. `docs/04-FR55-PERFORMANCE-POSTMORTEM.md` — **최우선 필독**: FR55 하드웨어 사양, v0.1 5대 렉 원인 부검, v2 4대 속도 아키텍처 원칙
3. `docs/06-V2-PRODUCT-DIRECTION.md` — 확정 PRD (비전, 기능 범위, 기구 모델, 대체 운동 그래프, Dual-Anchor, 조건부 1회 달성 과부하, FIT 6B LAP 파이프, Phase 1~3 로드맵)
4. `docs/03-RECOMMENDATION-POLICY.md` — 점진적 과부하 추천 정책 원본 & 엣지 케이스 체크리스트
5. `docs/05-BUILD-AND-ENV.md` — Mac Connect IQ SDK 9.3.0 / JDK 21 빌드 환경, `MonkeyDoDeux` exit code 1 버그(SHA-256 검증), 시뮬레이터 hang 우회, 별도 App ID(`FITSOLO2.PRG`) 안전 설치 원칙
6. `data/seed-readable.json` — 사용자의 실제 6개 루틴 · 22개 종목 시드 구조 참고
7. `~/Library/Application Support/Garmin/ConnectIQ/Devices/fr55/compiler.json` 및 `simulator.json` — 실제 타겟 스펙 직접 검증

---

## 2. 아키텍처 핵심 미션 & 절대 제약

### 최우선 목표: 실기기 FR55에서 "Zero-Lag" 달성
- 타겟: **Garmin Forerunner 55 (`fr55`)**, Monkey C (Connect IQ API 3.4.2), **Watch-App RAM 상한 131,072 bytes (128 KB)**, 208×208 4bpp 8색 MIP, 저전력 SPI Flash.
- **절대 금지 (v0.1 안티패턴 영구 추방)**:
  1. 버튼 입력 핸들러 내 `Application.Storage.setValue()`, `getValue()`, `Application.loadResource()` 호출 절대 금지 (**Zero-I/O Input Path**).
  2. 50ms(20Hz) 상시 폴링 타이머 절대 금지 (**0Hz 유휴 / 카운트다운 시에만 1Hz Smart Timer**).
  3. 1칸짜리 텍스트 폭 캐시 및 `onUpdate()` 내 `toCharArray()`/`getTextWidthInPixels()` 반복 호출 절대 금지 (**Multi-slot Pre-truncated Render Cache**, `dc.clear()` 프레임당 1회).
  4. 구 프로토콜 v3용 21컬럼 배열, 매 조작 행 복제/삽입정렬/undo diff 배열, 4행 분할 3슬롯 CoW 페이징 절대 금지.
  5. `HOLD DOWN` / `LIGHT` 버튼 의존 절대 금지 (`fr55` OS 독점).

### 병렬 협업 제약 (UX 디자이너와 충돌 0% 설계)
- 현재 별도 세션에서 전담 UX 디자이너가 `docs/07-V2-UX-INTERACTION-SPEC.md`를 병렬 설계 중입니다.
- 따라서 **UI/Input 레이어와 Core Domain Engine을 엄격한 `State / Action` 인터페이스**로 분리하여, UX 세부 버튼 매핑이나 화면 배치(예: 큰 중량 이동 방식, 0초 완료 후 연장 트리거)가 확정되더라도 **코어 엔진 재작성 없이 InputAdapter/View만 매핑**되도록 설계하세요.

---

## 3. `docs/08-V2-ARCHITECTURE.md` 필수 포함 내용 (한국어로 작성)

### 1) 전체 시스템 아키텍처 & Phase 1~3 모듈 경계
- 단방향 데이터 흐름 다이어그램 (Mermaid): `InputDelegate` → `Action Dispatcher` → `Session/Domain Engine` → `Derived ViewModel` → `View Renderer` + `Debounced Persistence` + `Smart Timer` + `Hardware Feedback`.
- **Phase 1 / Phase 2 / Phase 3 모듈 격리 전략**: Phase 2 기능(`FitContributor` 6B LAP 모듈, 조건부 과부하 추천, 유연 편집/대체 그래프, 고심박 경고, 유산소 2종)이 Phase 1 Zero-Lag 코어에 결합도·메모리 누수 없이 플러그인처럼 붙는 인터페이스 설계.

### 2) 128 KB 친화적 데이터 모델 & 정량적 RAM 예산표 (목표 피크 `< 50 KB`)
- Monkey C에서 `Dictionary`와 중첩 `Array`의 객체 헤더 오버헤드를 고려한 **Flat parallel arrays / packed integer** 메모리 레이아웃 상세 설계.
- 아래 도메인 요구사항의 최소 RAM 인코딩:
  - **50~60종 내장 카탈로그** + 근육군(6종) + **대체 운동 그래프(종목당 유사 ID 3~4개)** + **5대 기구 프리셋** + 종목별 `step`/범위 오버라이드 + **비균등 무게표**(예: `12→13→15→17.5kg`) — 코드/리소스 상주 vs 온디맨드 로드 트레이드오프 분석 포함!
  - **1회 세션 최대 60세트 / 종목당 본세트 최대 20세트** 메모리 구조.
  - **종목당 최근 2~3회 로컬 히스토리** 저장 및 세션 시작 시 프리로드 전략(운동 중 종목 전환 디스크 읽기 **0회**).
- **컴포넌트별 정량적 RAM 예산표** (Code/VM 기본 오버헤드, 카탈로그, 활성 세션 60세트, 프리로드 히스토리, 렌더 캐시, 영속 버퍼, 피크 헤드룸 → 총합 `< 50 KB` 증명).

### 3) Zero-I/O 영속성 · 장애 복구 · 영구 설정 오버레이 설계
- **입력 → 메모리(O(1)) → `dirty=true` → `WatchUi.requestUpdate()`** 3단계 보장.
- **디바운스/병합 flush 정책**: 마지막 입력 후 유휴 시간(예: 1.5~2.0초) 경과 시 단 1회 flush + `onHide()`/`onStop()` 시 `dirty` 잔여분 즉시 안전 flush.
- **더블 버퍼 A/B Flat 저장 포맷**: 1회 flush당 `Storage.setValue` 호출 횟수 상한(1~2회 이하), 버전/무결성 체크, 쓰기 중단 시 직전 정상 슬롯 자동 복구, 중단 후 이어하기 100% 복원.
- **종목별 영구 휴식 시간 고정** 및 **「오늘 구성으로 기본 루틴 업데이트」** 저장 구조: 내장 시드를 덮어쓰지 않고 최소 크기의 **델타 오버레이(Override Storage)**로 관리하는 스키마 설계(시드 버전 업그레이드 시 사용자 커스텀 보존 전략 포함).

### 4) Pure O(1) Dual-Anchor 엔진 & 조건부 과부하 정책 모듈
- **`deriveDisplayTarget(plan[i], prevCompleted, exMeta)` 순수 함수 상세 의사코드 및 상태 불변식**:
  - `planReps`(불변) vs `prefillReps`(파생) 분리로 **Undo(직전 완료 취소) 시 diff 메모리 0바이트** 원복 보장.
  - 중량 변경 상·하향 양방향 전파, 동일 중량 미달 캡핑, `+2회↑` 호조 시 `prevActual - 1` 소폭 상향, 하한 추락(`<5` 또는 `<= minReps - 2`) 감량 힌트(수동 감량 시 `minReps` 복원), 수동 편집 보호(`manualEdited`), 1~2회 비정상 중단 이상치 보호, 보조 중량(`assisted`) 방향 반전, 시간 종목(`초`) 예외.
  - 전략 플래그로 `Dual-Anchor` / `초경량 보수형` / `끄기` 전환 가능.
- **세션 간 점진적 과부하 엔진 (`docs/03` + PRD 4-3 반영)**:
  - 기본: 전 세트 `maxReps` **1회 달성 시 즉시 증량** + `minReps` 리셋, 단 **`step / 유효부하 > 5%`**(어시스트는 `bodyKg - assistedKg` 기준)만 **2회 연속 확인**.
  - `docs/03`의 모든 안전 규칙(최근 전체 생략 보호, `>10%` 급변 방지, 0kg/혼합/시간/step 불일치 유지 등) 계승.
  - 전략 플래그로 `조건부 1회 달성` / `무조건 2회 연속(v0.1)` / `총 반복 목표제` 전환 가능.

### 5) 렌더링 · 타이머 · 하드웨어 버튼 · `.FIT` · 실기기 계측 설계
- **Event-Driven Rendering & Multi-Slot Pre-Truncated Cache**: 한글(`apac_kor`, `FNT_NANUM_GOTHIC_BOLD_KOR_*`) 폭 측정 비용을 종목/화면 전환 시 1회로 제한, `onUpdate()` 할당 0 + `dc.clear()` 1회 보장.
- **Smart Timer & 진동**: 정적 화면 0Hz 완전 정지, 카운트다운(휴식/시간 운동) 중 1Hz + 시스템 시계(`System.getTimer()`) 기반 드리프트 보정, 0초 강한 진동 5회(`Attention.vibrate` VibeProfile 시퀀스) & `+15초` 연장 상태 전이.
- **`HOLD START` / `HOLD BACK` 실기기 검증 하네스**: 50ms 상시 폴링 없이 눌림 시 1회성 원샷 타이머(예: 500ms) 사용 + OS 인터럽트로 `onKeyReleased`가 유실될 때의 안전 해제 가드 + 미지원 시 무중단 폴백.
- **Phase 2 `.FIT` 6B LAP 모듈 격리 설계 (`ActivityRecording` + `FitContributor`)**:
  - `MESG_TYPE_LAP` 커스텀 필드(`ex_id` UINT16, `set_num` UINT8, `weight_x10` UINT16, `reps` UINT8 = 6B) 정의 및 `fit_contributions.xml` 리소스 설계.
  - Connect IQ 알려진 함정인 **`onTimerLap()` 시점 지연 버그 회피**(세트 완료 직전 `setData()` 선반영 → `addLap()` 순서 보장), 앱 강제 종료/재개 시 FIT 분할 처리, 실내 HR 센서와 고심박 경고(165bpm)의 단일 리스너 공유(중복 `requestUpdate()` 방지).
- **실기기 계측 프레임워크 (`APPS/LOGS/FITSOLO2.TXT`)**: 컴파일 타임 플래그(`(:debug)` / 빌드 분기)로 릴리즈 오버헤드 없이 `input_to_draw_ms`, `save_ms`, `usedMemory`, `peakMemory` 측정.

### 6) 빌드 · 시드 파이프라인 · 단위 테스트 · Phase 1 실행 청사진
- `monkey.jungle`, `manifest.xml` (새 UUID App ID `FITSOLO2.PRG`, 표시명 `FITLOG v2`), 소스 디렉터리 트리.
- `data/seed-readable.json` → Monkey C 컴팩트 시드 코드 자동 생성 파이프라인(원클릭 빌드 스크립트 설계 + 22개 기존 종목 데이터 정제 포인트 목록).
- 단위 테스트 스위트 아키텍처 + `docs/05`의 SDK 9.3.0 `MonkeyDoDeux` exit code 1 버그(SHA-256 검증 조건부 파싱) 및 시뮬레이터 hang 자동 복구 러너 설계.
- **Phase 1 구현 순서 & 실기기 통과 게이트(Acceptance Criteria)**.

---

## 4. 완료 보고 형식

`docs/08-V2-ARCHITECTURE.md` 저장을 마친 뒤, 터미널 최종 출력에 아래 4가지를 짧게 요약해 주세요:
1. 핵심 아키텍처 결정 3~5줄
2. 예상 피크 RAM 요약 (목표 `< 50KB` 대비)
3. UX 디자이너(`docs/07`)와 합쳐야 할 인터페이스 포인트 / 주의사항
4. Phase 1 첫 착수 마일스톤
