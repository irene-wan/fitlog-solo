# PM 브리프 C — 독립 소프트웨어 아키텍처 & FR55 엣지케이스 감사관 (Codex)

> **발신**: FITLOG Solo v2 PM  
> **수신**: 독립 아키텍처 감사관 (OpenAI Codex / `gpt-6.2-sol`, `xhigh` reasoning)  
> **단독 소유 산출물**: `docs/09-V2-ARCH-REVIEW.md` (한국어로 작성)  
> **작업 경계**: 오직 `docs/09-V2-ARCH-REVIEW.md`만 생성/수정하세요. `docs/06`, `docs/07`, `docs/08`이나 `source/`는 수정하지 마세요.

---

## 1. 필독 자료 & 검증 대상

1. `docs/04-FR55-PERFORMANCE-POSTMORTEM.md` (FR55 하드웨어 제약 & v0.1 5대 렉 원인)
2. `docs/06-V2-PRODUCT-DIRECTION.md` (확정 PRD)
3. `docs/07-V2-UX-INTERACTION-SPEC.md` (전담 UX 디자이너 완성본 — 특히 섹션 3, 4, 5)
4. `docs/08-V2-ARCHITECTURE.md` (수석 아키텍트 완성본 — 주 감사 대상!)
5. `docs/05-BUILD-AND-ENV.md` (Mac SDK 9.3.0 환경 & 알려진 버그)
6. **실제 로컬 SDK 9.3.0 문서 직접 교차 검증 필수**:
   - `SDK="$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"`
   - `$SDK/doc/` 내 `Graphics.html` (`fitTextToArea`), `StringUtil.html` (`convertEncodedString`), `Application/Storage.html` (`setValue`/`getValue` 키·값 타입), `Attention.html` (`vibrate`), `ActivityRecording/Session.html` & `FitContributor/Field.html`, `Timer/Timer.html`, `WatchUi/InputDelegate.html` 및 `Devices/fr55/compiler.json`, `simulator.json`.

---

## 2. 감사 미션 (타협 없는 레드팀 리뷰)

당신의 역할은 칭찬이 아니라 **Phase 1 코드 작성 전에 실제 컴파일 오류·런타임 크래시·메모리 초과·데이터 손상·UX↔아키텍처 불일치를 전부 잡아내는 것**입니다.

### 중점 감사 항목 4대 영역

#### 영역 1: Monkey C (API 3.4.2 / SDK 9.3.0 / `fr55`) 기술 정확성 & 런타임 함정
- `docs/08`의 모든 플랫폼 주장과 의사코드를 로컬 SDK 9.3.0 문서와 직접 대조 검증하라:
  1. `ByteArray` 인덱싱(`b[o]`)의 부호/범위, `u16`/`u32`/`put16`/`put32`의 32비트 부호 있는 정수(signed 32-bit `Number`) 시프트·오버플로우·부호 확장(`badgeDelta` 같은 signed 16-bit 복원 누락 여부!), `System.getTimer()` 32비트 랩어라운드 비교 `(a - b) < 0` 안전성.
  2. `Graphics.fitTextToArea()`의 정확한 시그니처, `fr55` API 3.4.2 지원 여부, 반환값(`null` 반환 조건 및 처리 누락 여부).
  3. `StringUtil.convertEncodedString()`의 정확한 옵션 딕셔너리 키/상수명 및 API 3.4.2 지원 여부, 대용량 Base64 변환 시 일시 힙 스파이크.
  4. `Application.Storage.setValue(NumberKey, ByteArray)`의 정확한 지원 여부 및 키 타입 제약.
  5. `monkey.jungle`의 `excludeAnnotations` 및 `-r` 플래그와 `(:debug)`/`(:release)`/`(:profile)`/`(:test)` 조합 동작.
  6. `SessionStore`(960B) 및 L1/L2 바이너리 포맷의 비트폭·경계값 버그(예: 시간 종목 255초 초과 시 L2 `reps u8` 잘림, `restSec`/`rest5` 범위, Fletcher-16 체크섬 경계, 60세트/16슬롯 경계, `memmove` 중 `firstSet`/`curSet`/`lastDone` 인덱스 갱신 누락 위험).
  7. `DualAnchor.deriveDraft()` 의사코드의 엣지 케이스(예: 패킹 정수 32비트 부호 비트 충돌 여부 — bit 28..29는 안전하지만 bit 31 주의! — 0kg에서 `stepsBetween`·`offset` 동작, `manualKg` 후 `ADJ_WEIGHT` 반복 시 `planKg` vs `valKg` 기준, 웜업 세트 삽입 시 `slot.nSets` 및 `lastDone` 영향).

#### 영역 2: UX(`docs/07`) ↔ 아키텍처(`docs/08`) 정합성 & 충돌 감사
두 문서를 항목별로 1:1 대조해 빠지거나 충돌하는 계약을 전부 적출하라. 특히 아래 7개 접합점을 반드시 평가하고 최적안을 권고하라:
1. **`.FIT` Undo 전략**: `docs/07`의 **휴식 종료/다음 세트 진입 시 지연 커밋**(유령 랩 0, Garmin Connect Laps 표 오염 0) vs `docs/08`의 **즉시 커밋 + `reps=255` tombstone 랩**. 어느 쪽이(또는 혼합이) 더 안전한가?
2. **시간 운동 `TIMED_DONE` 상태**: `docs/07`은 0초 도달 시 `TIMED_DONE`(0Hz, ±5초 보정 후 `START` 확정)을 요구하지만 `docs/08`은 `RESTING`으로 직행함.
3. **30분 이어하기 게이트 (`SCR_RESUME_GATE`)**: `docs/07`은 마지막 조작 기준 `< 30분` 0클릭 자동 복귀 / `>= 30분` 게이트를 요구하지만 `docs/08`의 32B 헤더에 `lastMutEpoch`가 빠져 있음.
4. **10초 스마트 Undo 부스팅 & 스마트 슈퍼세트 핀**: `docs/07`이 요구하는 `lastCompletedAtMs` 및 `lastSwitchedFromExSlot`의 저장/복원 위치.
5. **Coarse 큰 단위 & `0kg` 자동 Coarse & 웜업 `W1` 60% 삽입**: `docs/07`의 기구별 Coarse 배율(`barbell ±10`, `pin ±5`, `dumbbell ±6/3칸`, `assisted ±10`, `timed ±15s`)이 `docs/08`의 `WeightModel.offset`과 비균등 무게표에서 깨지지 않는지, 그리고 **Phase 1 승격 대상**(`INSERT_SET(KIND_WARMUP)`, `UNDO_LAST` UI 노출)의 코드/RAM 영향.
6. **휴식 `00:00` → `REST_DONE` → `REST_EXTENDED` (`BACK` 연타 안전)**: `docs/07`은 연장 중(`REST_EXTENDED`)에도 `BACK`=`+15초` 유지를 요구하는데, `docs/08`은 `REST_DUE`와 `RESTING`을 하나로 합쳐 연장 중 `BACK`이 `순서 변경`으로 튈 위험이 있는지! (**치명적 UX 충돌 여부 확인!**)
7. **`PREP` vs `WORK` 첫 세트 진입**: `docs/07`은 루틴 선택 → `START` 직후 바로 `WORK_REPS`(1세트 운동 화면)로 진입하지만, `docs/08`은 `PREPARING → PREP`(준비 화면)을 한 단계 더 거침. 클릭 1회 증가 여부 확인!

#### 영역 3: 128KB RAM 예산 · 코드 크기 · Zero-Lag 현실성 감사
- `docs/08`의 Phase 1 코드 예산 20KB / 피크 35.8KB가 Monkey C `-O 3z`에서 현실적인지, 코드 크기가 폭증할 위험 지점(예: 15개 화면 렌더러, 메뉴/리스트 처리, 단위 테스트와 릴리즈 분리)과 예방책을 제시하라.
- `Scheduler` 단일 Timer 멀티플렉싱에서 `onFire()` 중 재진입, `Timer.stop()` 후 `start()` 순서, `d < 50` 클램프 시 `1Hz` 틱 폭주 가능성을 점검하라.

#### 영역 4: Phase 1 실행 전략 & `docs/08` 보완 패치 목록
- 모든 발견 사항을 **`P0 (구현 전 필수 수정)` / `P1 (Phase 1 중 반영)` / `P2 (Phase 2~3 개선)`**로 분류하라.
- Phase 1 구현 착수(Claude Opus `xhigh`) 시 **시뮬레이터에서 먼저 검증하고 완성할 수 있는 범위(M0 툴체인/코어/M1/M2/M4 와이어프레임 + 단위 테스트 100%)**와 **실기기 USB 연결 후 수행할 항목(M0 실기기 프로브/M3)**을 명확히 분리해 권고하라.

---

## 3. 산출물 형식 (`docs/09-V2-ARCH-REVIEW.md`)

1. **총평 & 판정 (GO / CONDITIONAL GO / NO-GO)**
2. **P0 필수 수정 사항** (근거 + 정확한 수정 명세)
3. **UX(`docs/07`) ↔ 아키텍처(`docs/08`) 통합 조정표** (위 7대 접합점 포함, PM 확정 권고안)
4. **SDK 9.3.0 / Monkey C API 3.4.2 검증 결과표** (직접 확인한 API별 사실/주의사항)
5. **P1/P2 개선 권고 & RAM/Zero-Lag 리스크 체크리스트**
6. **Phase 1 야간 구현(시뮬레이터 검증 가능 범위) 최종 착수 명세**
