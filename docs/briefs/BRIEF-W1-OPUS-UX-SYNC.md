# PM 브리프 F — Wave 1 Track 1A: UX v2.4 코드 동기화 & 빌드·테스트 마감 (Claude Opus `xhigh`)

> **발신**: FITLOG Solo v2 PM  
> **수신**: 수석 구현 리드 (새 Claude Code Opus 5.5, `xhigh` effort — Rex 새 탭)  
> **단일 최종 기준선**: **`docs/10-V2-PHASE1-CONTRACT.md` (v2.4 PM 최종 통합본)**  
> **단독 소유 영역**: `data/seed-v2.json`, `data/exid.lock.json`, `resources/`, `source/`, `source-perf/`, `test/`, `tools/`, `harness/probe/`  
> **수정 금지**: `docs/01`~`docs/10`, `data/seed-readable.json`, `reference/`, `/Volumes/GARMIN` 절대 접근 금지!

---

## 1. 작업 배경 (5초 브리핑)
어젯밤 Phase 1 코드베이스(`source/`, `test/`, `tools/`, `harness/probe/`)가 v1.0 기준으로 이미 빌드·29/29 테스트 통과 상태까지 완성되어 있습니다. 오늘 대표님이 인터랙티브 목업을 체험하며 **UX v2.4**를 최종 확정했고, PM이 UX v2.4와 Codex P0 안전 계약을 **`docs/10-V2-PHASE1-CONTRACT.md`** 한 파일에 완벽히 통합했습니다.

당신의 미션은 **기존 Phase 1 코드베이스를 `docs/10-V2-PHASE1-CONTRACT.md` (v2.4)에 100% 동기화**하고, **6종 `fr55` 0경고 빌드 · `lint` 0위반 · 전체 회귀 테스트 + 카나리 100% 통과**까지 끝내는 것입니다!

---

## 2. 필수 구현 · 변경 체크리스트 (v1.0 → v2.4)

1. **시드 & 6대 기구 모델 (`data/seed-v2.json`, `tools/seedgen.py`, `source/core/Catalog.mc`, `WeightModel.mc`)**:
   - `plate_heavy` (`equip = 6`, `±10 → ±5 → ±2.5kg`, 기본 `±10`, 기록 고정 `±2.5kg`, 범위 0~500kg) 추가. `레그프레스`(6)·`핵스쿼트`(14)를 `plate_heavy`로 갱신.
   - `barbell` (`±2.5/5/10`), `pin` (`±1/5/10`), `dumbbell` (`1/2/3칸`, `kr-dumbbell` 랙 표), `assisted` (`±2.5/5/10`), `timed` (`5초/10초/1초`) 3단 단위 순환표 구현.
   - `WeightModel.warmupSpec(ex, mainKgX10)` 현실 웜업 처방 구현(`barbell <=45kg` 빈봉 `20kg×12`, `>45kg` 50% 5kg 반올림×10, `plate_heavy` 50% 10kg 반올림×12, `pin` 50% 5kg 반올림×12, `dumbbell` 55% 최근접×12, `assisted` +10kg×10).
   - `python3 tools/seedgen.py --write && python3 tools/seedgen.py --check` 통과.

2. **세션 버퍼 & 프로필 (`source/core/SessionStore.mc`, `ProfileStore.mc`, `Ids.mc`)**:
   - `SessionStore.buf`: **1,144B 고정 ByteArray** (`schema = 2`, 64B 헤더에 `restTotal5` 반영 + `SlotPrevKg[16×2B]` + `SetPrevReps[60×2B]` 추가해 세션 시작 시 L2/L1에서 1회 채움 → 운동 중 I/O 0회). CRC-16/CCITT-FALSE 유지!
   - `ProfileStore`: `warmupPins` (`(exId, kgX10, reps)` × ≤16 = 64B) 추가, 프로필 A/B(키 3/5) + CRC-16 유지.
   - `PIN_WARMUP` (`0x29`): 현재 `W1` 영구 고정 + 다음 세션 해당 종목 시작 시 자동 `W1` 삽입.

3. **Dual-Anchor + Epley 1RM (`source/core/DualAnchor.mc`)**:
   - 순수 정수 Epley 환산(`1~18회` 클램프, Float 0, `MathUtil.iClamp` 사용, 보조 중량 `effLoad = bodyKg - weight`).
   - Draft 패킹: `kgX10`(0..15) | `repsSec`(16..27, 12b 3600초 보존!) | `hint`(28..29) | `isEpley`(bit 30) — bit 31 = 0 유지!
   - 신선 상태(직전 세션 `prevKg`/`prevReps`) vs 오늘 미달 시(오늘 직전 완료 본세트) 기준 앵커 자동 전환 + `SCR_PREP` 1세트 중량 변경 시 즉시 Epley 환산.
   - 오프그리드(`41.3→40.0`) 동일 `planKg` 직접 상속 & 이상치 보호 & 웜업 본세트 전파 완전 격리 유지!

4. **상태 머신 & 휴식 · 진동 (`source/core/SessionCore.mc`, `source/app/Feedback.mc`, `Persistence.mc`, `Preloader.mc`, `Dispatcher.mc`)**:
   - 3세션 루프: `HOME → START → PREPARING → PH_PREP` (1세트 준비, 시간 종목은 `PH_TIMED_PREP`) → `START` → `PH_IN_SET` → `START` → `PH_REST_RUNNING` (마지막 세트 수동 완료 시 `PH_ALL_DONE` **무진동**!).
   - `+15초` `PH_REST_EXTENDED` 폐기 → **`PH_REST_OVERTIME` (1Hz, `+00:01`…) → 900초(15분) 도달 시 `PH_REST_OVERTIME_SLEEP` (0Hz, `+15:00+`)**.
   - `REST_PIN(newSec)`: 현재 휴식의 **실제 경과 `elapsedSec` 기준 즉시 차감/초과 재계산** + 프로필 A/B 저장.
   - `Feedback.mc`: 여유 5회 진동(`600ms ON / 1100ms 주기 × 5`), 시간 완료(`500ms / 900ms × 2`), 마지막 세트 수동 완료 무진동.
   - `TIMED_PREP → TIMED_RUNNING ↔ TIMED_PAUSED → TIMED_DONE` 4상태 유지.

5. **UI & 2원화 메뉴 와이어프레임 (`source/ui/*`)**:
   - **UX 중심 와이어프레임**(Phase 3 디자인 폴리싱 전 단계):
     - `SCR_HOME`: 루틴명 + 대표 종목 1줄 미리보기(`인클라인 · 랫풀 외 4`).
     - `SCR_PREP` & `SCR_REST`: 다크(`#000000`), 상단 **`중량 선택`**(웜업: **`웜업`**) / 타이머(`02:18`, `+00:20`, `+15:00+`), 중앙 초대형 중량, 하단 2줄 **`직전 40kg × 10회` / `11회 추천`**(감량 권장 시 `직전 6회 · 감량 권장`), 4시 3단 단위 + 3점(`±2.5 ●○○`).
     - `SCR_WORK`: **화이트 반전(`#FFFFFF` 배경 + 검정 텍스트)** + 상단 **`기록`**(웜업: `웜업 기록`), 4시 `[무게]`↔`[↕회]`, 무게 수정 시 **`ARG_MIN_STEP` 최소단위 강제 고정**!
     - `HOLD UP` = 초간결 **`설정`**(3~4개, 종목 전환 중복 0%, 완료 10초 내 `방금 완료 되돌리기` #1 부스팅, `HOLD BACK` OFF 시 하단 `다른 종목 선택` 1줄 폴백).
     - `HOLD BACK` (Raw 모드 시) = **`종목 전환`**(미완료 종목 리스트 + 직전 미완료 종목 ★ 1번 핀).
   - Zero-Allocation `onUpdate()` + `dc.clear()` 1회 + `TextCache` 138px 현 폭 유지!

6. **`harness/probe/` (`FITPROBE`) 보강 & 코드 크기 점검**:
   - `VibeProbe`에 v2.4 확정 5회 여유 진동(`600/1100`) 포함, `KeyProbe`에 `HOLD BACK`/`HOLD START` 검증 포함.
   - **보너스 목표(시간 허용 시)**: 불필요한 래퍼 중복을 줄여 `Release` Code+Data 크기를 최대한 슬림하게 유지(`--build-stats 0` 수치 반드시 보고).

7. **회귀 테스트 갱신 & 전량 검증 실행**:
   - `test/` 스위트를 v2.4 계약(`SCR_PREP`, `plate_heavy` 3단 순환, `SCR_WORK` 최소단위 고정, Epley `1~18회` & 미달 앵커, `W1` 처방·격리·`PIN_WARMUP`, `REST_OVERTIME` + 15분 `SLEEP`, `REST_PIN` 경과 차감, 마지막 세트 무진동, `HOLD BACK` 폴백, 1144B 코덱/CRC/A-B 복구)에 맞춰 갱신·확장하고 `tools/run_tests.py`의 `EXPECTED` 목록도 일치시켜라.
   - **아래 검증 전부 직접 실행 & PASS 확인**:
     1. `python3 tools/seedgen.py --check`
     2. `python3 tools/lint.py` (0 위반)
     3. `./tools/build.sh debug && ./tools/build.sh profile && ./tools/build.sh release && ./tools/build.sh probe` (0 경고/오류)
     4. `python3 tools/run_tests.py` (100% PASS)
     5. `python3 tools/run_tests.py --canary` (의도된 실패 탐지 PASS)

완료 후 터미널에 ① 변경 파일 요약 ② 6종 `--build-stats 0` 크기표 ③ 테스트/카나리 결과 ④ Codex 교차 감사관이 중점 체크할 3가지를 짧게 보고해 주세요!
