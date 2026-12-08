# BRIEF-W1C-CODEX-AUDIT — Phase 1 v2.4 동기화 독립 교차 검수 (Read-Only + 보고서)

- **담당**: OpenAI Codex (`gpt-6.2-sol`, `xhigh`) — `$review-agent` 관점으로 독립 적대적 감사 수행
- **목표**: v2.4 계약(`docs/10-V2-PHASE1-CONTRACT.md`)에 맞춰 동기화된 Phase 1 코드베이스가 **실기기 FR55 첫 설치(M3)**에 안전한지 교차 검증한다.
- **절대 금지**:
  - **오직 `docs/11-W1-CODEX-AUDIT.md` 1개 파일만 작성할 것.**
  - `source/`, `test/`, `tools/`, `data/`, `docs/01..docs/10`, `/Volumes/GARMIN` 일체 수정 금지.
  - `tools/run_tests.py` 실행 금지 (시뮬레이터 GUI 창 띄우지 말 것; 필요 시 읽기 전용 코드 분석만 수행).
- **병렬 작업 참고**: 현재 별도 탭에서 Claude가 `source/ui/InputAdapter.mc`, `source/ui/screens/Wireframe.mc`, `source/ui/ViewModel.mc`, `tools/install_device.py` 4개 파일에 FR55 실기기 패치를 진행 중이므로, **이 4개 파일은 이번 감사 대상에서 제외**하고 나머지 코어/앱/시드/키맵/상태/테스트 전체를 집중 감사하라.

---

## 필수 기준 문서

1. `docs/10-V2-PHASE1-CONTRACT.md` (단일 진실 원천)
2. `docs/03-RECOMMENDATION-POLICY.md` (추천/Epley/이상치 규칙)
3. `docs/04-FR55-PERFORMANCE-POSTMORTEM.md` (Zero-Lag 및 FR55 제약)

---

## 핵심 감사 대상 (우선순위 순)

### 1. 구현 에이전트가 자진 신고한 3대 위험 지점 심층 검증
1. **웜업 고정 중 프로필 저장 순서 (`source/app/Dispatcher.mc` `_effects`, `source/app/Persistence.mc`)**:
   - 휴식 시간 변경 의도(intent) 저장 전 프로필을 dirty로 표시하는 경로에서 A/B 슬롯 세대 순서(generation), 전원 차단/크래시 복구 순서, 의도·프로필 정합성이 깨질 여지가 있는지 검증.
2. **추천 횟수·중량 우선순위 (`source/core/DualAnchor.mc` `derive`, `source/core/Planner.mc`, `source/core/WeightModel.mc`)**:
   - 무게 직접 변경 시 Epley 추정 vs 이상치 보호 적용 순서가 `docs/03` & `docs/10`과 일치하는지.
   - 오늘 기록 기준 조건(`aReps >= max(3, min/2)`) 및 슬롯당 직전 무게 1개 저장 방식의 한계/엣지케이스(어시스트 풀업 역부호 `HINT_MORE_ASSIST`, `KG_UNSET`, 맨몸/시간 운동, `1..18` Epley 클램프).
3. **휴식 타이머 경계 & 데이터 호환성 (`source/core/SessionCore.mc`, `source/core/SessionStore.mc`, `source/core/ProfileStore.mc`)**:
   - 휴식 시간 변경 공식으로 `PH_REST_RUNNING` ↔ `PH_REST_OVERTIME` ↔ `PH_REST_OVERTIME_SLEEP`(900s) 경계를 넘나들 때 상태·타이머·진동 정합성.
   - 재시작 시 휴식 시각 복원 범위(`[-100,000s, +1,276s]`) 및 RTC 무효 시 `SLEEP` 처리.
   - 삽입·삭제 공통 로직 `_reindex`의 기준값(`>= th`) 정확성 (오프바이원/슬롯 경계 버그 여부).
   - 스토리지 레코드 크기 변경이 기존 워치의 구버전 앱(`FITSOLO.PRG`, 별도 App ID)에는 영향이 전혀 없는지, 그리고 신규 앱(`FITSOLO2`) 내 손상/구버전 데이터 처리(`ERR_FUTURE` vs 초기화)가 안전한지.

### 2. Zero-Lag 및 FR55 하드웨어 불변식 검증
- 핫 패스(버튼 입력 → `SessionCore` → `Dispatcher`)에 `Storage.setValue` / `Storage.getValue` / 동기 I/O가 절대 섞이지 않았는지 (`source/app/Persistence.mc` 1200ms 디바운스 유지 확인).
- `PREP`, `WORK`, `REST_OVERTIME_SLEEP` 상태에서 타이머가 0Hz(완전 정지)인지 (`source/app/Scheduler.mc`, `Dispatcher.mc`).
- `HOLD DOWN` 의존성 0건 확인 (`source/ui/Keymap.mc`, `source/ui/UiState.mc`).
- `source/core/` 순수성(UI/Storage/System 의존 0건), 메모리/바이트코드 상한 여유(`release` ~74.4 KB / 128 KB).

### 3. 계약(`docs/10`) 누락/불일치 및 테스트 맹점 점검
- `source/ui/Keymap.mc`, `source/ui/UiState.mc`, `source/app/Feedback.mc`, `source/seed/SeedMeta.mc`, `data/seed-v2.json`이 `docs/10`의 v2.4 계약(6종 기구 모델·3단계 단위 순환·고정 최소단위 `SCR_WORK` 무게 수정·`HOLD BACK` 종목 전환 + `★` 직전 종목 고정·`HOLD UP` 3~4항목 최소 설정·차분한 5회 진동·영구 휴식 잠금)을 누락 없이 구현했는지.
- 현재 36개 테스트(`test/*.mc`)가 놓치고 있는 치명적 회귀 시나리오가 있다면 구체적으로 나열.

---

## 출력 형식 (`docs/11-W1-CODEX-AUDIT.md`, 한국어)

1. **최종 판정**: `GO` / `CONDITIONAL GO` / `NO-GO` (M3 실기기 첫 설치 기준)
2. **P0 (실기기 설치 전 반드시 수정)** — 파일:라인, 재현 조건, 영향, 최소 수정안
3. **P1 (Phase 2 착수 전 또는 M3 직후 수정)** — 파일:라인, 요약
4. **P2 / 관찰 메모** — 설계 트레이드오프, 향후 Phase 2 개선점
5. **체크리스트 요약표**: 위 핵심 감사 항목별 PASS / WARN / FAIL
6. 마지막에 비개발자 PM도 한눈에 볼 수 있는 **5줄 한국어 핵심 요약** 포함.
