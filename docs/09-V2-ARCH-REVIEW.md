# 09. FITLOG Solo v2 아키텍처 교차 감사

## 1. 총평과 판정

**CONDITIONAL GO.** FR55용 빌드 하네스와 독립 프로브를 준비하는 M0는 착수 가능하다. 세션 코어의 M1 구현은 §2의 P0 계약을 반영한 뒤 착수한다. 문서 08 그대로 구현하면 휴식 연장 중 두 번째 `BACK`이 순서 변경으로 빠질 수 있고, 시간 운동이 보정 기회 없이 저장되며, 종료 중 전원이 끊기면 히스토리만 앞서 커밋될 수 있다. 세 오류는 키맵이나 렌더러 교체로 해결할 수 없다. [PRD §3·6](06-V2-PRODUCT-DIRECTION.md) · [UX §3–5](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §1-4·3-6·5-5](08-V2-ARCHITECTURE.md)

단일 View, 입력 콜백에서 I/O 제거, 고정 크기 세션 버퍼, 파생 draft, deadline 기반 단일 Timer는 유지할 만하다. **같은 VM에서 실행되는 저장·리소스 로드는 콜백을 옮겨도 입력을 지연시킨다.** 20 KB 코드와 35.8 KB 피크는 예산 가설이다. FR55에서 저장과 입력이 겹치는 구간을 포함해 M3와 헬스장 실사용 M5가 통과해야 Zero-Lag로 판정한다. [성능 부검 §2–3](04-FR55-PERFORMANCE-POSTMORTEM.md) · [아키텍처 §1-3·2-7·6-8](08-V2-ARCHITECTURE.md)

검증 범위는 저장소 명세와 시드, UX 목업의 관련 흐름, 설치된 SDK 9.3.0 HTML·FR55 프로필·컴파일러 도움말이다. 컴파일러 버전과 JAR 해시를 직접 확인했다. 아래 재현 예는 명세와 의사코드에 대한 검증 벡터다. 이 감사에서는 앱 컴파일, 시뮬레이터 실행, 워치 설치·계측은 수행하지 않았다. `P0`는 구현 전에 동결할 계약, `P1`은 Phase 1 구현·계측에서 닫을 항목, `P2`는 Phase 2~3 모듈의 착수 조건이다. [감사 브리프](briefs/BRIEF-CODEX-ARCH-AUDIT.md) · [빌드 환경](05-BUILD-AND-ENV.md) · [실사용 피드백](01-USER-FEEDBACK-AND-GOALS.md) · [UX 목업](../reference/v2-ux-prototype.html)

## 2. P0 — 구현 전 필수 수정

### P0-1. 화면 ID에 앞서 실제 상태 전이와 입력 우선순위를 동결

- **첫 세트와 재개.** `HOME → START → PREPARING → SYS_READY → IN_SET/TIMED_READY`로 연결한다. 로딩 프레임은 입력을 소비하고 진행 상태를 보여준다. 로딩 중 연타가 첫 세트 완료로 재생되면 안 된다. `PREP`을 첫 세트의 사용자 화면에서 제거한다. 재개는 저장된 phase와 현재 세트를 직접 복원한다. 세션 부팅 시 `FINISHING`/폐기 복구를 먼저 분기하고 활성 세션에서만 이어하기 게이트를 평가한다. [UX §3-1·4-2](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §1-4·3-3](08-V2-ARCHITECTURE.md)
- **휴식.** 도메인에 `REST_RUNNING`, `REST_DONE`, `REST_EXTENDED`를 둔다. 편집 배율은 별도 값이다. 기본 카운트다운에서 Fine인 경우 `BACK=순서`, Coarse인 경우 `BACK=Fine`이다. 기본 카운트다운 만료 시 Fine으로 돌아가고, 완료·연장에서는 `BACK=+15초`를 최우선으로 고정한다. 이 두 상태에서는 Coarse 토글 진입을 감춘다. 첫 연장은 `now+15초`, 연장 중 추가는 `max(now, deadline)+15초`이며 누적 연장과 남은 시간을 따로 표시한다. 완료 시 영속 deadline은 경과 표시용으로 남기고 틱을 해제한다. 유효한 모든 휴식 상태에서 `START`는 다음 세트 종류에 맞춰 한 번에 진입한다. 메뉴 위에서 만료해도 복귀 화면을 이전 스냅샷으로 덮지 않는다. `0초 → BACK×3 → 00:45`와 연장→재만료→재연장을 검증한다. [UX §2 영역 2·3-2·4-5·5-1](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §1-4·5-5](08-V2-ARCHITECTURE.md)
- **시간 세트.** `TIMED_READY → RUNNING ↔ PAUSED`, 만료는 `RUNNING → DONE`이며 만료 시 완료 레코드나 휴식을 만들지 않는다. `DONE`에서 `UP/DOWN=기록 ±5초`, `START=확정`, `BACK=무동작`. `PAUSED`에서 `UP/DOWN=기록 보정`, `START=재개`, `BACK=조기 확정`. 보정값은 실제 경과·남은 시간과 별도로 유지해 재개 시 카운트다운이 뛰지 않게 한다. 진행 중 `BACK`은 소비하고 `HOLD UP`은 일시정지 후 메뉴를 연다. 리셋은 동일 미완료 세트를 READY로 되돌린다. 마지막 세트라면 확정 후 요약으로 직행한다. 재실행은 저장된 진행 체크포인트에서 일시정지로 열어 앱이 꺼진 시간을 수행시간으로 합산하지 않는 안을 권고한다. [UX §2 영역 4·3-2·4-4·5-2](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §1-4·2-5·5-4](08-V2-ARCHITECTURE.md)
- **종료와 Undo.** 한 세트를 완료하면 요약 또는 휴식으로 이동하되 직전 세트는 다음 `ENTER_SET` 또는 명시적 저장 종료까지 취소 가능하다. 10초는 메뉴 정렬 기준이다. 최종 세트 요약에도 확정 전 Undo 경로를 둔다. 취소 때 후속 세트의 수동 편집과 현행 `slotOrder`를 보존한다. 시간 세트는 확정 전 기록값을 보정 가능한 `TIMED_DONE`에 복원하고, 횟수 세트는 기록 화면으로 복원한다. 0완료 종료는 히스토리 대신 세션 폐기 표식을 저장한다. 일부 완료 후 명시적 조기 종료는 남은 본세트를 `skipped`로 기록해 예정 수와 완료 수를 보존한다. [UX §2 영역 4–5·4-7·5-2](07-V2-UX-INTERACTION-SPEC.md) · [전신 §1 C](02-PREDECESSOR-SPEC.md) · [아키텍처 §1-4·3-6·4-4](08-V2-ARCHITECTURE.md)
- **행동 라우팅.** `REST_EXTEND`는 DONE/EXTENDED에서만 reducer가 승인한다. `ACT_TIMED_START_PAUSE`/조기완료는 위 상태별 가드를 공유한다. `ACT_RESUME_SESSION(mode)`는 `CONTINUE/SAVE_END/DISCARD`를 명시적으로 분기한다. `REST_PIN`의 인자는 포커스된 다음 종목이 아닌 **피커를 열 때 고정한 종목 ID와 초**를 담거나 피커 문맥으로 고정한다. `FINISH_SESSION`은 운동·시간 운동·휴식·요약에서 종료 확인을 거쳐야 하며, 서브 화면 `BACK`은 오버레이만 닫는다. 화면 힌트와 실제 액션은 같은 계산 결과를 읽는다. [UX §4–5](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §1-4·7-1](08-V2-ARCHITECTURE.md)

### P0-2. 이진 포맷을 값의 범위와 복원 요구에 맞춰 다시 정의

`960 = 32 + 16 + 16×12 + 60×12` 계산은 맞다. 32B 헤더로 30분 게이트, 시간운동, 완료시각, 교대 핀, 휴식 소유자까지 복원한다는 주장이 틀렸다. **64B 헤더, 992B 고정 레코드**를 권고한다. 순서표는 64–79, Slot은 80–271, Set은 272–991에 둔다. 오프셋의 단일 정의로 코덱·검증기·테스트를 생성하거나 공유한다. 다음은 구현용 패치안이다. [UX §2 영역 3–5·5](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §2-5·3-3](08-V2-ARCHITECTURE.md)

| 헤더 위치 | 패치안 |
|---|---|
| 0–31 | 기존 기반 유지. 20–23은 `phaseDueEpochSec`으로 명확화하고 27은 `restOwnerSlot`으로 사용한다. 끝난 휴식은 만료 시각을 보존한다. `seq`는 아래의 활성 완료 순번으로 정의한다. |
| 32–43 | `lastMutEpoch` 4B, `lastCompletedEpoch` 4B, 별도 `sessionUid` 4B. 새 세션 UID를 최초 세션 스냅샷 세대에 묶고 EMPTY 표식에서도 세대를 이어간다. 가져온 히스토리는 시드 표시로 구분한다. |
| 44–51 | `timedElapsedMs`, `timedRemainingMs` 각각 4B. 쓰기 직전의 시간 세트 체크포인트다. 세트의 plan과 보정값을 덮어쓰지 않는다. |
| 52–59 | 52 `lastSwitchedFromSlot`(없음 `0xFF`), 53 입력 포커스·배율, 54–55 `extendCount u16`, 56–57 deadline의 초 미만 부분, 58–59 `timedCorrectionSec s16`. |
| 60–63 | 완료 취소 가능 여부·종료 복구에 필요한 플래그와 예약 바이트. 메뉴 포커스·선택 중 임시 편집은 세션 복원 대상에서 제외한다. |

- **시각 계약.** 실행 중에는 `System.getTimer()`의 차, 저장에는 UTC 초를 사용한다. 휴식 deadline은 살아 있는 동안 벽시계 변경으로 재설정하지 않는다. 재시작 때 벽시계와 deadline의 유효 범위를 검사해 남은 시간을 복구한다. `lastMutEpoch`는 수락한 사용자 조작에서만 갱신한다. 틱·저장·부팅은 30분 유예를 연장하지 않는다. 정상 시계는 `0 ≤ delta < 1800`에서 자동, `delta ≥ 1800`에서 게이트다. 시계 역행·유효하지 않은 RTC는 게이트로 보낸다. `lastCompletedAtMs`는 RAM에 두고 재개 시 `lastCompletedEpoch`로 보수적으로 환산한다. 재시작 직후 초 단위 경계에 걸리면 일반 메뉴 위치를 사용한다. `10000ms`까지 부스팅하고 메뉴를 열 때 순서를 고정한다. 5분 경과 문구는 `onShow`나 사용자 입력 시만 갱신한다. [UX §2 영역 4–5·5-1·5-5](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §2-2·2-5·3-3](08-V2-ARCHITECTURE.md)
- **정수 코덱.** 읽은 바이트마다 `b[o] & 0xFF`로 정규화하고 `u16`은 하위·상위 바이트를 합친다. `s16`은 `n >= 0x8000 ? n - 65536 : n`으로 복원한다. `badgeDelta=-25`의 바이트 `E7 FF`를 `u16`으로 읽으면 65511이다. `u32`는 `Number`의 32비트 **패턴**을 반환하도록 이름과 타입 계약을 정한다. `FF FF FF FF`는 `-1`이며 양의 4294967295가 필요할 때는 Cold 코덱에서 `Long` 또는 상·하위 워드를 사용한다. `put16/32`의 마스크는 직렬화용이다. 도메인 범위 검사는 호출 전에 수행한다. 세대 비교는 반 범위 이내의 모듈러 비교를 사용한다. epoch 산술과 `Time.now().value()`의 signed 경계를 따로 정해 2038년 표현 한계를 문서화한다. [아키텍처 §2-2·2-5·3-3](08-V2-ARCHITECTURE.md) · SDK 근거 §4의 `Lang/Number`, `Lang/ByteArray`, `Time/Moment`
- **순번과 이동.** 완료 세트를 삭제하지 않고 최신 완료만 Undo한다면 동시에 존재하는 완료 순번을 항상 `1..완료개수`로 유지할 수 있다. 완료마다 더하고 Undo에서 감소시켜 `u8`이 한 세션 동안 255회 재완료로 넘치는 경로를 제거한다. `seq=0`은 미완료·생략이다. Warm 구조 변경은 용량과 대상 범위를 선검사한 다음 오른쪽 삽입은 뒤에서 앞으로, 왼쪽 삭제는 앞에서 뒤로 이동한다. 살아 있는 `firstSet`, `curSet`, `lastDone`, 완료·이벤트 참조를 일괄 재매핑한다. 순서표는 Slot ID의 순열이다. `MOVE_NEXT`는 순서표뿐 아니라 다음 Slot/Set 포인터, UI 캐시와 교대 핀을 갱신하고 휴식 소유자와 deadline을 유지한다. 59→60 성공, 60→61 거절, 15→16 성공, 16→17 거절, 삭제·이동·Undo 후 인덱스를 함께 검증한다. [아키텍처 §1-4·2-5·4-1·4-4](08-V2-ARCHITECTURE.md)
- **히스토리와 범위.** `reps u8`의 256초는 0으로 잘린다. `planReps`, `minReps/maxReps`, L1 `topReps`에도 같은 단위를 적용한다. 횟수는 UX의 0–99, 시간은 목표 5–3600초와 기록 0–3600초를 Phase 1 범위로 제안한다. L1은 종목당 9B(60종이면 540B), L2는 `[schema,n]` + 회차당 15B 헤더(`sessionUid u32, cfgFlags u8, plannedMain u8, min/max u16, restSec u16, stepX10 u16, nSets u8`) + 세트당 7B(`kg, actual, plan` 각 `u16`, `status u8`)를 제안한다. 3회 × 20세트 상한은 467B다. Phase 1에는 같은 종목의 복수 Slot을 막고, Phase 2 대체·재추가 시 같은 `exId`의 본세트를 어떤 순서로 병합할지 먼저 정의한다. `lastDay=0`은 2024-01-01과 충돌하므로 날짜 미상을 별도 값으로 둔다. 시드·기존 기록의 정확한 초는 보존한다. UI에서 고정하는 휴식은 15–300초, 15초 단위다. `rest5`를 쓰는 입력은 정확히 5의 배수이며 최대 1275초인지 생성기에서 검증한다. 연장은 `u16` 횟수에 UI 상한을 먼저 검사하고, 예를 들어 총 3600초까지 허용한다. [UX §4-3·4-6](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §2-3·2-5·2-6·6-3](08-V2-ARCHITECTURE.md)
- **카탈로그 주소와 변경.** 60행 직접 인덱싱과 `exId=0..254`를 함께 허용하면 tombstone 누적이나 희소 ID에서 범위를 넘는다. 활성 행 수를 분리하고 `exId → denseIndex` 255B 역인덱스(`0xFF` 미등록)를 부팅 때 구축하거나 고정 주소 전체를 예산에 잡는다. L1을 같은 방식으로 해석하며 저장 L1에는 ID/버전을 확인한다. `wtBin` 최악은 `1+8×(1+32×2)=521B`다. 무게표 길이 0, ID 충돌, 바이트당 범위, `stepX10` 1–255·0 센티널, 이름 인덱스, `startKg=null`의 직렬화, 시드 교체 시 진행 세션의 기구 모델을 검사한다. 이전 종목의 의미나 스텝이 사라졌으면 오늘 진행을 다른 모델로 재해석하지 않고 기록 보존 경로를 제공한다. [시드](../data/seed-readable.json) · [아키텍처 §2-3·3-7·6-3](08-V2-ARCHITECTURE.md)

### P0-3. A/B와 세션 종료의 실제 복구 순서를 보장

| 결함과 재현 | 구현 전 고칠 계약 |
|---|---|
| Fletcher-16은 `0x00 ↔ 0xFF` 하나를 뒤집어도 같은 체크섬을 낼 수 있다. 현재 문서의 임의 바이트 뒤집기 탐지와 “손상 0” 주장이 성립하지 않는다. | `CRC-16/CCITT-FALSE`(초깃값 `0xFFFF`, 다항식 `0x1021`, 테스트 문자열 `123456789 → 0x29B1`)를 권고한다. 체크섬 필드 제외 전 바이트를 검사하고, 계산 비용은 M0에서 재측정한다. 체크섬은 손상 검출 수단 중 하나다. |
| 두 키가 각각 읽혔더라도 타입, 길이, schema, 슬롯 parity, 인덱스가 유효하다는 보장이 없다. 미래 버전의 최신 레코드를 구버전으로 덮을 수 있다. | `ByteArray` 타입과 실제 길이부터 확인한다. 버전별 길이와 magic·CRC, `gen` parity, slot/order/set 연속성·경계·phase·단위를 검증하고 나서 선택한다. 지원하는 구형 schema만 단계적으로 변환한다. 미래 schema는 보존하고 복구 오류를 표기한다. 실패에는 정해진 backoff, 성공에는 해당 스냅샷 세대만 커밋한다. |
| `FINISHING`은 RAM에만 있고 L2 작업이 먼저 실행될 수 있다. `L2 성공 → 전원 차단 → 이전 활성 스냅샷 복원`이면 이미 기록된 운동을 다시 수정하거나 새 완료로 남길 수 있다. | **먼저 `FINISHING` A/B 성공**, 이후 종목별 L2 upsert(`sessionUid`로 검색·교체), 그 다음 L1을 L2에서 결정론적으로 재생성해 저장하고, 마지막에 `EMPTY` A/B 성공을 확인한다. 작업은 틱당 한 키로 제한한다. `histMask`는 L2 쓰기 성공 뒤에만 올리는 재시도 최적화다. 손상된 L1은 L2에서 재구성한다. 이전 스냅샷으로의 후퇴 때문에 역사에만 기록된 경우도 복구 테스트에 포함한다. |
| `DISCARD` 후 RAM만 홈으로 보내면 이전 A/B 세션이 재등장한다. `onHide`와 `onStop`은 갑작스러운 전원 차단에서 보장되지 않는다. | 폐기는 더 높은 세대의 `EMPTY` 스냅샷이 성공해야 완료된다. 정상 저장 실패·미저장 상태를 구분해 표시한다. 강제중단 후에는 **마지막 검증된 스냅샷**이 손실 기준이다. 1.5초/8초는 저장 시도 목표이며 키 고착·VM 점유·실패·백오프 동안의 복구 보장으로 쓰지 않는다. |
| 한 키 프로필과 세션을 연속 쓰면 `REST_PIN` 반쪽 상태가 남는다. 프로필 단독 변경의 deadline과 실패 상태도 의사코드에 빠졌다. | 프로필도 버전·CRC와 A/B를 갖는다. 휴식 고정은 해당 Slot의 재생 가능한 의도와 값을 세션 A/B에 먼저 기록한다. 다음 작업에서 프로필을 upsert하고 적용한 세션 UID/세대를 남긴다. 재개 시 남은 의도를 멱등 재생한다. 의도가 유실될 수 있는 삭제·교체·종료 확정은 반영 확인 뒤 처리한다. 세션·프로필 dirty와 최초/최종 변경, 재시도와 성공 세대는 각각 추적한다. `onHide/onStop`에는 최선 노력의 제한된 저장만 두고, 정상 동작에서 사전 체크포인트를 우선한다. |

`onHide/onStop`이 정상 경로에 실제 호출돼도 저장 실패는 가능하다. 시뮬레이터 손상 주입은 앱 복구 로직을 검증한다. 실기기 전체 Object Store의 원자성, 훅 호출 시점, 전원 장애의 공통 실패 범위는 별도의 실측 대상이다. [아키텍처 §3-2–3-8·6-8](08-V2-ARCHITECTURE.md) · [성능 부검 §3](04-FR55-PERFORMANCE-POSTMORTEM.md) · SDK 근거 §4의 `Storage`, 생명주기

### P0-4. Dual-Anchor와 중량 조절의 기준값을 고정

- **조절의 시작점은 표시 중인 draft다.** 첫 입력은 계산된 현재값, 다음 입력은 `manualKg`의 `valKg`에서 출발한다. `planKg`는 불변이다. 예를 들어 계획 70kg, 파생 72.5kg인 세트에서 `UP×2`는 75→77.5kg이다. 횟수도 현재 표시값에서 조정한다. 상하한에서 값이 바뀌지 않는 입력은 새 수동 플래그와 쓰기를 만들지 않는다. 0kg 미설정은 명시적 센티널/플래그로 표시하고, 수치 0과 구분한다. 양의 최소값이나 0 없는 표에서는 첫 `UP`가 첫 유효 중량으로 가야 하며 `DOWN`을 눌렀다고 중량이 증가하면 안 된다. Fine 복귀 후 같은 진입에서 Coarse를 자동 재활성화하지 않는다. [UX §2 영역 1·5-5](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §2-3·4-2](08-V2-ARCHITECTURE.md)
- **Coarse의 단위를 보장한다.** 균등 프리셋의 목표 변화량은 바벨·보조 ±100, 핀 ±50, 덤벨 ±60(`kg×10`)이다. 기본 스텝에서는 각각 4/4/5/3칸이다. 커스텀 간격에서 해당 kg가 격자에 없으면 의도한 방향의 합법 후보로 스냅하고 표시값·배지는 실제 변화량을 쓴다. 비균등 덤벨은 ±3칸, 다른 비균등 표는 kg 목표를 방향에 맞게 스냅하는 안을 권고한다. `12→13→15→17.5`에서 `UP Coarse`는 17.5kg이며 18kg 표기는 틀리다. `idxFloor/idxCeil`은 유효 후보 없음과 범위 클램프의 순서를 정의한다. 보조 중량의 `UP/DOWN`은 화면 숫자 방향을 유지한다. 시간은 ±5/15초이며 `WeightModel.offset()`을 호출하지 않는다. 무가중 맨몸 중량 조절은 비활성화한다. [UX §2 영역 1·4-3–4-5](07-V2-UX-INTERACTION-SPEC.md) · [PRD §5-1](06-V2-PRODUCT-DIRECTION.md) · [아키텍처 §2-3·7-2](08-V2-ARCHITECTURE.md)
- **앵커 편차의 기준.** `stepsBetween=floor(actual)-floor(plan)`은 격자 밖 41.3→40.0kg에서 편차를 0으로 만든다. `offset(plan,0)`이 41.3을 그대로 남겨 감량 피드백이 깨진다. 동일한 계획 중량의 후속 본세트는 직전 실제 중량을 그대로 사용한다. 서로 다른 계획 중량은 실제 조작 방향과 일치하는 격자 단계 차를 적용해 피라미드 계획을 유지한다. 바뀌지 않은 입력의 편차는 0으로 두고 0kg 미설정에서는 최초 합법 설정값을 전파한다. 시간·웜업·드롭은 본세트 앵커를 적용하지 않는다. 계획 램프 때문에 다음 중량이 직전 실제값과 달라지면 횟수는 계획으로 돌아가며, 사용자가 미달 후 직접 쉬운 쪽으로 바꾼 경우에만 `minReps`로 시작한다. 수동 수정한 필드가 최우선이다. 계획이 상한보다 높게 저장되어 수동 보호와 충돌하지 않게 검증한다. [PRD §4-2](06-V2-PRODUCT-DIRECTION.md) · [아키텍처 §4-1–4-5](08-V2-ARCHITECTURE.md)
- **이상치와 힌트.** 70kg×2에서 UX는 감량 힌트, 08은 힌트 없음이다. 권고는 이상치에서 횟수·중량 자동 전파를 억제하고, 저수행 힌트는 별도로 노출하며 자동 감량은 하지 않는 것이다. 2회 직후 `planReps` 유지와 감량 힌트가 동시에 가능하다. 큰 호조 기준은 현재 의사코드처럼 직전 세트의 `planReps+2`로 고정하고, 계획이 다른 램프·수동 횟수·경계 `minReps/2`를 테스트한다. OFF는 횟수 적응만 해제한다는 명칭을 UI에 맞춘다. 순수 draft는 세션별 전략과 무게 모델을 고정해야 Undo 전 상태 재현이 성립한다. [UX §2 영역 4](07-V2-UX-INTERACTION-SPEC.md) · [PRD §4-2](06-V2-PRODUCT-DIRECTION.md) · [아키텍처 §4-2–4-7](08-V2-ARCHITECTURE.md)
- **패킹과 W1.** draft는 `kgX10 & 0xFFFF`, `repsSec & 0xFFF`를 16비트 이동, `hint & 3`을 28비트 이동해 OR한다. 최대 `0x3FFFFFFF`로 bit30–31은 0이다. bit31을 사용하면 음수 `Number`와 부호 확장 경로가 생기므로 플래그를 추가할 때 계약을 갱신한다. W1은 첫 본세트 미수행 시 한 번, 표시 중인 유효 본세트 중량의 60%를 합법 격자에서 최근접으로 선택한다(90kg 바벨 → 54 → 55kg, 동률이면 낮은 값). 목표가 미설정이거나 보조·시간·무가중 맨몸이면 이 자동 항목을 숨긴다. 보조의 60%는 표시 보조량으로 계산하면 오히려 난도가 오를 수 있다. W1은 총 세트 수에만 더하고 휴식은 별도 60초, `lastDone`·본세트 번호·L1/L2에서 제외한다. 메뉴 확정으로 W1 화면에 진입하고 이어지는 `START`는 한 번만 완료를 기록한다. [UX §2 영역 1·3-1·5-2](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §2-5·4-1–4-4](08-V2-ARCHITECTURE.md)

### P0-5. 단일 Timer가 입력과 드로우를 밀어내는 경로를 차단

1. **스케줄 변경과 재무장을 분리한다.** `onFire()` 진입 시 만료 슬롯·세대의 스냅샷을 만든다. 콜백 중 `set/clear`는 deadline과 세대만 변경한다. 이미 취소되거나 갱신된 스냅샷 항목을 건너뛰고, 콜백이 새로 만든 due 작업은 다음 pass로 넘긴다. 문서 구현은 `_armed=false` 직후 `_run()`의 `set()`이 Timer를 다시 시작하고 꼬리에서 한 번 더 시작한다. `clear()`만 있을 때는 빈 발화도 남는다. 종료 지점에서 최신 시각으로 최소 deadline을 한 번 산출해 변경 필요 시에만 정지→시작한다. 슬롯이 비면 실제 타이머도 정지한다. 큐에 남은 전 콜백은 활성 상태·deadline·작업 세대로 무해화한다.
2. **틱과 I/O를 분리한다.** 같은 pass에 due라면 상태 전이·햅틱·렌더 요청을 먼저 처리하고, 저장을 그 자리에서 시작하지 않는다. `requestUpdate()`는 화면 그리기 예약이다. 보이는 변경은 `onUpdate` 완료 시의 revision으로 확인하고, 후처리는 별도 Timer pass에 한 작업씩 수행한다. 보이는 변경이 없으면 프레임 대기를 건너뛰고, 화면이 숨겨지면 대기 중인 프레임 조건을 해제한 뒤 생명주기 저장 정책을 적용한다. 부팅 로드나 종료 커밋도 한 번에 한 저장 키·리소스 청크를 처리한다. 오래 걸리는 네이티브 호출은 콜백을 나누어도 선점할 수 없다. 유휴 정책의 8초는 첫 시도 목표이며, 만료 때 다음 작업 우선순위와 사용자에게 보일 저장 상태를 명시한다.
3. **시각 계산의 전제와 50ms 하한을 분리한다.** `(a-b)<0`은 32비트 모듈러 차가 보존되고 서로 비교하는 시각 차가 절댓값 `2^31ms` 미만일 때 유효하다. `0x7FFFFFF0→0x80000010`, `0xFFFFFFF0→0x00000010`, 반 범위 모호값을 VM에서 시험한다. epoch 경계 비교에 이 함수를 그대로 쓰지 않는다. 틱 실행 시 최신 `now`에서 `left=deadline-now`를 구해 `left<=0`이면 종료 전이를 한 번 발행한다. 양수면 정수 `rem=(left+999)/1000`과 다음 미래 초 경계를 계산한다. 지연된 틱은 따라잡기 루프 없이 건너뛴다. `d<50` 클램프 자체가 1Hz를 폭주시킨다는 근거는 없다. 오래된 `now`/지난 deadline을 반복 등록하면 50ms마다 다시 깨는 경로가 생긴다.
4. **같은 시각의 경계 입력을 결정론적으로 처리한다.** 메인 루프 키 해석 전 due 전이를 현재 시각으로 정규화한다. 예를 들어 휴식 deadline과 같은 ms에 들어온 `BACK`은 연장이다. `START`가 시간 세트 만료와 동시라면 만료 상태로 반영하고, 기존 화면에서 누른 일시정지를 완료 확정으로 재해석하지 않는다. 정상 앱 이탈·키 릴리즈 유실 후 낡은 HOLD·진동·작업이 새 세션에 적용되지 않게 한다. 흐르는 1Hz, 디바운스·진동의 유한한 원샷, 작업 대기열 깨움을 각각 세어 검증한다.

[성능 부검 §3](04-FR55-PERFORMANCE-POSTMORTEM.md) · [아키텍처 §1-3·3-2·5-3–5-6](08-V2-ARCHITECTURE.md) · SDK 근거 §4의 `Timer`, `System`, `WatchUi`

### P0-6. SDK 의사코드와 FIT 계약의 나중 변경 비용을 제거

- `Math.min/max/abs`는 **6.0.3**이다. 의사코드의 미정의 전역 `min/max/abs`는 FR55에서 쓸 수 있는 로컬 정수 함수 또는 비교식으로 명시한다. `Activity.SUB_SPORT_INDOOR_WALKING`은 **4.1.6**이다. Phase 2 선택 FIT에는 `SPORT_WALKING/SUB_SPORT_GENERIC`를 후보로 두고 운동 종류의 표시를 디코더·기기에서 확인한다. 이 `Activity` 상수를 쓸 때 manifest 최소 API는 3.2.0 이상으로 맞춘다. 4.2.3의 `AppBase.onActive/onInactive`를 FR55 생명주기 경로로 채택하지 않는다. [아키텍처 §4-2·4-6·5-8](08-V2-ARCHITECTURE.md) · SDK 근거 §4의 `Math`, `Activity`, `AppBase`
- **FIT 네이티브 쓰기는 Phase 2다.** 지금 동결할 부분은 안정적인 `sessionUid`, 세트의 안정적 식별자, Undo 가능 구간과 확정 이후 이벤트다. 취소 가능한 동안 로컬 완료값을 보관하고, 다음 세트 진입이나 명시적 세션 저장으로 닫힐 때만 FIT에 내보낸다. 휴식 0초나 10초 경과가 Undo를 닫지 않는다면 이 둘은 FIT 쓰기 경계가 될 수 없다. 마지막 세트는 요약의 명시적 저장에서 내보낸다. `reps=255`는 FIT `uint8`의 무효값이고 tombstone도 물리 랩을 남긴다. 보정 데이터가 디코더에서 누락될 수 있고 Garmin Connect의 랩 표에 이미 추가된 랩을 제거할 API가 없다. [UX §5-5](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §5-9](08-V2-ARCHITECTURE.md) · [Garmin FIT Protocol, Table 7](https://developer.garmin.com/fit/protocol/)
- **6B와 무손실을 함께 원하면 와이어 계약을 개정한다.** 기존 필드 의미를 유지하고 실제값 필드를 `UINT16`으로 넓힌 7B LAP을 권고한다. 6B가 필수라면 버전이 명시된 `ex_id u8 + set_num u8 + weight_x10 u16 + value u16`을 검토한다. 현재 ID 범위 0–254에 맞지만 PRD의 `ex_id u16` 계약 개정이 필요하다. `0xFFFF`는 FIT 무효값이므로 유효 중량·초로 내보내지 않는다. 끝 시간이 지연 커밋 시각으로 밀리는 문제는 실제 완료시각이 필요한지 별도로 결정한다. `addLap()`에는 완료시각 인자가 없다. [PRD §5-4](06-V2-PRODUCT-DIRECTION.md) · [아키텍처 §5-9](08-V2-ARCHITECTURE.md) · [Garmin FIT Protocol, Table 7](https://developer.garmin.com/fit/protocol/)

## 3. UX와 아키텍처 통합 조정표

아래 표는 PM 채택 권고안이다. 진입 횟수, Undo의 유효 기간, 진동과 휴식의 소유자처럼 세션 의미를 바꾸는 결정은 `Keymap`과 reducer가 함께 따라야 한다.

| 접합점 | 문서 간 불일치 | 확정 권고와 합격 사례 |
|---|---|---|
| **1. FIT Undo** | 07 §5-5는 유예·지연 커밋 또는 보정을 제안한다. 08 §5-9는 완료 즉시 LAP, 취소 시 두 번째 LAP이다. | **P0 계약 / P2 구현.** 다음 세트 진입·명시적 종료 시 확정 후 지연 쓰기. 로컬 `완료→Undo→재완료`가 FIT에 유효 랩 1개로 보인다. 10초와 휴식 만료는 Undo 잠금 조건에서 제외한다. |
| **2. `TIMED_DONE`** | 07 §3-2·4-4는 완주 뒤 보정·확정을 요구한다. 08 §1-4는 `SYS_TIMED_DONE→RESTING` 직행이다. | **P0.** `DONE` 0Hz에서 보정하고 `START`로 확정. 300초 완주 후 +5초로 확정하면 L2에도 305초다. 일시정지 32초 후 `BACK`은 32초 조기 완료다. |
| **3. `SCR_RESUME_GATE`** | 07 §2 영역 5의 마지막 조작 기준이 08 §2-5 헤더에 없다. 08 §1-4는 재개를 `PREP`로 통일한다. | **P0.** `lastMutEpoch`와 phase 저장. 1799초는 복귀 0클릭, 1800초는 게이트다. 이어하기·여기까지 저장·폐기를 구분한다. 복원 중 이미 끝난 휴식 알림은 재생하지 않는다. |
| **4. Undo 부스팅과 스마트 교대 핀** | 07 §4-6·5-5에는 완료 시각과 직전 전환 Slot이 있고 08 §2-5·4-4에는 없다. | **P0 계약 / P1 노출.** RAM `lastCompletedAtMs` + 저장 epoch, 안정적인 `lastSwitchedFromSlot`(1B). 순서 변경 시 빠져나온 후보가 여전히 미완료이고 현재 대상과 다를 때 목록 첫 행과 커서를 고정한다. `A→B→A`에서 각 교대가 `BACK→START`이며 회복 중 타이머는 유지된다. 완료/삭제된 후보는 핀에서 빠진다. |
| **5. Coarse·0kg·W1** | 07 §2 영역 1은 물리 증감량과 W1을 정의한다. 08 §2-3에는 단계 이동만 있고 §1-4의 `INSERT_SET`은 Phase 2 후보다. | **P0 단위 / P1 구현.** 메뉴 기반 Coarse, 미설정 0kg 자동 진입, W1과 Undo UI, `MOVE_NEXT`를 Phase 1로 승격한다. 바벨 90→60kg은 Coarse `DOWN×3`, 비균등 덤벨은 표 3칸이다. W1 1개는 고정 버퍼 12B를 사용하고 상주 버퍼 증설 없이 최대 708B의 레코드 이동이 발생한다. Undo 자체는 배열 복사 없이 기존 `val`·플래그를 재사용한다. |
| **6. 휴식 0초와 `BACK` 연타** | 07 §3-2·4-5는 연장 중 `BACK=+15`를 유지한다. 08 §5-5는 연장을 `RESTING`으로 돌려 순서 변경과 구분하지 못한다. | **P0, 치명적.** 기본·완료·연장 상태를 분리한다. 완료·연장에서는 4시 힌트와 키가 함께 `+15`다. `BACK×3`로 순서 화면이 열리는 경우는 0건이어야 한다. `START`는 세 상태 모두 다음 세트로 간다. |
| **7. 첫 세트 진입** | 07 §3-1·4-2는 홈 `START` 1클릭, 08 §1-4는 `PREPARING→PREP→ENTER_SET`이라 1클릭을 더 요구한다. | **P0.** 후속 콜백의 프리로드 완료가 자동으로 첫 `WORK_REPS`/시간 `READY`에 진입시킨다. `START`를 한 번만 눌러야 하며 로딩 중 추가 입력이 첫 세트를 로그에 남기면 실패다. |

[UX §2–5](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §1-4·2-3·2-5·4-4·5-5·5-9](08-V2-ARCHITECTURE.md)

| 추가 접점 | 조정안 |
|---|---|
| **영구 휴식과 피커 대상** | **P0.** 휴식은 완료한 세트의 Slot이 소유한다. 순서를 바꿔도 소유자와 deadline이 유지된다. 피커는 저장 대상 종목명을 보여준다. 흐르는 휴식 중 `2:30→3:00`은 현재 남은 시간에 +30초를 적용하며 0초 하한을 둔다. 연장 기록은 일회성이다. 이미 완료된 휴식에서는 고정을 이후 세트에 적용한다. W1의 고정 60초는 본세트 기본값을 덮지 않는다. `+0:30`을 기본값으로 제안할 때는 최대 5분으로 제한하고 사용자가 확정해야 적용한다. |
| **시간·맨몸이 다음일 때 `UP/DOWN`** | **P0.** 무게가 없는 다음 시간 세트는 휴식 화면에서도 초를 주 편집값으로 노출한다. 시간 운동의 Coarse는 ±15초, Fine은 ±5초다. 가중 시간 운동은 별도 데이터 모델이 정의된 뒤 허용한다. 무가중 맨몸은 비활성 어포던스를 표시한다. 07 §3-2가 빠뜨린 `REST_EXTENDED→TIMED_READY`도 포함한다. |
| **전환 표시와 메뉴 마스크** | **P1.** `isNextExerciseTransition`은 휴식 소유자와 다음 Slot 비교로 계산한다. 휴식 종료·연장·세트 수·순서·저장 오류·Undo 목록 변경에 적합한 `ChangeMask`를 내보낸다. `extendTotalStr`은 `EXTENDED→EXTENDED`에서도 갱신한다. Undo 부스팅과 휴식 고정 제안이 겹치면 Undo가 우선이다. 메뉴를 연 뒤에는 커서를 고정한다. |
| **오버레이와 0Hz** | **P1.** 일반 피커에서는 실제 휴식 deadline이 계속 진행한다. 타이머 표시가 가려지면 초별 리드로우 대신 종료 원샷을 쓸 수 있다. 07의 `CONFIRM_END` 0Hz는 주기 렌더를 중단하고, 취소 시 절대 만료 시각을 재평가하는 안을 권고한다. 확인창을 닫으면서 중복 햅틱을 발생시키지 않는다. |
| **요약·기본 루틴 반영** | **P1/P2.** Phase 1은 완료/예정 세트 수와 경과 시간, 저장 상태를 제시한다. 변경 여부는 구조 델타로 계산하고 재개 후에도 보존한다. Phase 2에서 루틴 저장은 완료 기록이나 W1/드롭, 일회성 연장을 복제하지 않는다. 요약에서 `저장됨`은 프로필 적용 성공 뒤 표시한다. 07의 MET 참고 열량은 정의된 입력·범위가 마련될 때 표시한다. |
| **대체·추가·제외·드롭** | **P2.** 대체 전 완료를 원종목에, 미완료를 새 Slot에 유지한다. L2 지연 보정은 아직 진입·수동 수정·완료되지 않은 같은 세션/Slot revision에만 적용하고 표시된 중량을 조용히 바꾸지 않는다. 추가 목록의 6–10행과 “최대 4–5클릭”은 선형 이동 최악값에서 동시에 성립하지 않는다. 오늘 부위/직전 사용 순서를 적용한 대표 경로와 최악 경로를 따로 계측한다. 드롭 세트는 종류·현재 대상·마지막 세트 요약과의 경계를 명시한다. |
| **햅틱·보너스 키·심박** | **P1/P2.** 07의 3+2 분할은 FR55 duty-0 무음 공백을 보장하지 않는다. 단발 진동 호출을 간격으로 분리해 기본 휴식 5회, 연장 3회, 시간 완료 2회를 구별한다. (P1) 운동을 시작하거나 화면을 떠날 때 남은 펄스를 취소한다. 단순 중량 조절까지 패턴을 끊으면 5회 수신 요구가 깨진다. HOLD 보너스는 기본 OFF다. (P2) 배지에 숫자를 표시하려면 Boolean 외에 유효 BPM과 갱신 정책이 필요하다. 동작 없는 운동 기록 화면에서 휴식·입력 폴링만으로 실시간 임계 경고를 약속할 수 없다. |

[UX §2·4–6](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §1-4·2-6·3-7·5-5–5-8](08-V2-ARCHITECTURE.md)

## 4. SDK 9.3.0 및 FR55 직접 검증표

`CIQ`는 `~/Library/Application Support/Garmin/ConnectIQ`이다. `CIQ/current-sdk.cfg`에서 `Sdks/connectiq-sdk-mac-9.3.0-2026-10-20-95888f262/`를 읽었다. 아래 `Toybox/…`, `docs/…`는 그 SDK의 `doc/` 하위 경로다. 물리 타이밍·성능과 펌웨어 동작은 §6에서 닫는다.

| 항목 | 로컬 SDK에서 확인한 사실과 적용 |
|---|---|
| **FR55 프로필** | `CIQ/Devices/fr55/compiler.json`의 `appTypes.watchApp.memoryLimit=131072`, round 208×208 MIP, 4bpp·8색, AA와 alpha blending 미지원. `006-B3869-00/006-B4033-00`은 3.4.2, `006-B4838-00`은 3.4.6. 후자의 존재로 3.4.2 기준을 올릴 수 없다. `simulator.json`은 비터치, APAC 한국 폰트 16/18/22/26px와 Roboto 숫자 20/44/50px, `appStorageCapacity=131072`, `watchdogCount=120000`을 기술한다. 저장 용량·watchdog·메모리 계측치는 각각 다른 자원이다. |
| **`ByteArray`, `Number`** | `Toybox/Lang/ByteArray.html`은 API 3.0.0, 숫자 인덱스와 입력 범위 −128…255를 기술하고 음수 바이트 추가는 대응 무부호값으로 해석한다. 첨자 대입·회수의 `-1, -128, 128, 255` 왕복은 FR55 타깃 VM 테스트로 고정한다. `Number.html`은 signed 32비트다. `decodeNumber(format, options)`, `encodeNumber(value, format, options)`는 3.1.0, `:offset`·`:endianness` 및 기본 little-endian을 지원한다. 옵션을 미리 만들 수 있어 호출마다 할당된다는 08의 주장은 과장이다. |
| **`System.getTimer()`와 epoch** | `Toybox/System.html#getTimer-instance_function`은 ms `Number`, 부팅 후 보통 0, 약 25일 뒤 부호 경계와 이후 약 50일 주기를 기술한다. 절대 수치 비교에 쓰지 않는다. `Toybox/Time/Moment.html#value-instance_function`은 UNIX UTC 초 `Number`다. `Toybox/Time.html#now-instance_function`의 반환은 `Moment`다. 시간·단위·랩을 분리한 §2의 모듈러 비교가 필요하다. |
| **`Graphics.fitTextToArea`** | `Toybox/Graphics.html#fitTextToArea-instance_function`. `(text as Lang.String, font as Graphics.FontType, width as Lang.Numeric, height as Lang.Numeric, truncate as Lang.Boolean) as Lang.String or Null`. **3.1.0**이라 FR55에서 사용 가능하다. `truncate=false`이고 맞지 않으면 null이다. `true`는 잘림을 허용하므로 nullable 결과는 항상 검사하고 유효한 최소 폭·높이와 대체 문자열을 사용한다. `FontReference`는 4.0.0 이상이다. `height`는 px다. 가운데 정렬은 폭 제한을 해결하지 않는다. |
| **`StringUtil.convertEncodedString`과 JSON 리소스** | `Toybox/StringUtil.html#convertEncodedString-instance_function`. **3.0.0**. `StringUtil.convertEncodedString(raw, {:fromRepresentation => StringUtil.REPRESENTATION_STRING_BASE64, :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY})`가 정확한 옵션이다. `:encoding`은 plain-text가 관련될 때 쓰며 기본 `CHAR_ENCODING_UTF8`이다. 반환은 `String or ByteArray`, 필수 옵션 오류는 `Lang.InvalidOptionsException`이다. `Toybox/Application.html#loadResource-instance_function`는 3.1.0. `docs/Core_Topics/Resources.html`은 `<jsonData>` 스칼라/배열과 `Rez.JsonData.*`를 설명한다. Base64 payload는 JSON 문자열로 생성하고, 타입·길이·버전 확인 후 원문 참조를 해제한다. |
| **`Application.Storage`** | `Toybox/Application/Storage.html`에서 `Number`, `Float`, `Long`, `Double`, `String`, `Boolean`, `Char` 키를 열거한다. Symbol은 키/값으로 사용 금지다. `Number → ByteArray`는 3.4.2에서 지원된다. Storage 모듈은 2.4.0, ByteArray 타입은 3.0.0이므로 “ByteArray 저장 2.4부터” 표기는 고친다. 값당 32 KB, `getValue`는 키가 없으면 null, `setValue`는 Void이며 타입·공간 등의 예외가 가능하다. 멀티키 트랜잭션이나 정전 시 두 키의 독립성 보장은 명시되지 않는다. |
| **`Attention.vibrate`** | `Toybox/Attention.html#vibrate-instance_function`은 FR55를 지원 장치로 열거한다. API 1.0.0, 한 호출당 `VibeProfile` 1–8개, Forerunner에는 패턴과 duty cycle 제어의 제약이 명시돼 있다. `Toybox/Attention/VibeProfile.html`은 길이를 ms로 받는다. 펄스의 횟수·체감 간격을 실기에서 확인한다. |
| **단일 `Timer.Timer`** | `Toybox/Timer/Timer.html`의 기본 한도 3개와 최단 50ms는 호스트 의존값이다. `start(Method() as Void, Number, Boolean)`에서 `false`는 단발, `stop()`은 정지 후 재시작 가능하다. 반복 Timer의 놓친 실행은 건너뛴다는 문서는 있다. 재무장 전 콜백이 큐에 있을 때의 세부 순서나 Timer 콜백과 화면 프레임의 우선순위는 명시돼 있지 않다. 콜백은 `method(:onFire)` 등 타깃에서 검증한 방식으로 한 번 얻는다. |
| **키와 생명주기** | `Toybox/WatchUi/InputDelegate.html`의 pressed/released는 1.1.2, `onKey`는 눌렀다 뗀 이벤트다. `BehaviorDelegate.html`은 대응 Behavior가 true면 해당 InputDelegate 콜백을 호출하지 않는다고 명시한다. 역방향 억제와 Raw press/release 순서는 FR55 보장이 아니다. 프로필에 enter/up/menu(hold)/down/esc가 있고 LIGHT와 HOLD DOWN 바인딩은 없다. 음악 이탈은 저장소 실사용 근거이며 프로필만으로 훅 호출 순서를 증명할 수 없다. `Toybox/WatchUi/View.html`과 `Toybox/Application/AppBase.html`은 뷰 변경과 정상 정리 훅을 명시한다. HOME 종료는 기본 `onBack=false` 경로를 실기 확인하고 필요 시 문서화된 `System.exit()`를 사용한다. |
| **`ActivityRecording`, `Session`, `Field`** | `Toybox/ActivityRecording.html`과 `Toybox/FitContributor.html`은 FR55 지원 목록을 포함한다. `docs/Core_Topics/Manifest_and_Permissions.html`의 권한 ID는 `Fit`이다. `Session.html`에서 `createField`(1.3.0), `:mesgType`, 앱 메시지당 256B가 확인된다. `start/stop/addLap/save/discard`는 모두 Boolean이다. 열린 세션을 save/discard하기 전 `createSession`이 기존 객체를 반환할 수 있다. `FitContributor/Field.html#setData-instance_function`은 타입 불일치 예외를 문서화한다. LAP은 랩마다, SESSION은 종료 시 기록된다. RECORD의 1Hz 설명은 LAP 최소 간격의 근거가 아니다. `setData` 네 필드→`addLap`을 실제 디코딩으로 확인한다. `WatchUi/DataField.html#onTimerLap-instance_function`은 랩 기록 이후 호출되는 데이터필드용이다. |
| **FIT 상수와 XML** | `Toybox/Activity.html`에서 `SPORT_TRAINING`, `SUB_SPORT_STRENGTH_TRAINING`, `SUB_SPORT_TREADMILL`은 3.2.0, `SUB_SPORT_INDOOR_WALKING`은 4.1.6이다. `docs/Core_Topics/Activity_Recording.html#fit-developer-fields`와 `bin/resources.xsd`에서 `<fitContributions>`, `displayInActivityLaps`와 문자열 라벨을 확인했다. 표시 옵션으로 기본 LAP을 삭제할 수 없다. |
| **산술·그리기·센서·메모리** | `Toybox/Math.html`의 `min/max/abs`는 6.0.3, `ceil/floor`는 1.3.0이다. `Toybox/Graphics/Dc.html`의 `drawArc`와 시스템 폰트는 사용 가능하다. `Toybox/Sensor/Info.html`의 `heartRate`는 nullable이고 `Toybox/Sensor.html`의 `getInfo()`는 폴링 가능하다. `Toybox/System/Stats.html`에 `usedMemory/freeMemory/totalMemory`가 있으며 `peakMemory`는 없다. `docs/Monkey_C/Objects_and_Memory.html`은 참조 카운팅·순환 참조·핸들 한도를 설명한다. `Annotations.html`의 `:extendedCode`는 5.1.0 이후다. |
| **Jungle와 빌드 모드** | `docs/Reference_Guides/Jungle_Reference.html`은 `excludeAnnotations`와 대상별 재정의를 문서화한다. `docs/Monkey_C/Annotations.html`은 release에서 `:debug`, debug에서 `:release`, 통상 앱 빌드에서 `:test`를 제외한다고 설명한다. `:profile`과 `:canary`는 사용자 태그다. 로컬 도움말에서 `-r/--release`(debug info 제거), `-k/--profile`(SDK 프로파일링), `-t/--unit-test`, `-O 3z`의 3/z 옵션, `--build-stats 0`을 확인했다. 사용자 profile 빌드의 선택은 Jungle 설정으로 한다. 오버레이 덮어쓰기·조합은 타깃 산출물의 심볼과 카나리로 증명한다. |
| **테스트 실행기** | 로컬 `bin/monkeydo`의 Mac 형식은 `monkeydo app.prg fr55 -t`다. `monkeybrains --version`은 **9.3.0**, `bin/monkeybrains.jar` SHA-256은 `e1a6f9018b0c2f7552e25a41b7a6e621e4322bda6916bfd7177e9f7538c385c8`로 05와 일치한다. exit code 1의 합격 예외는 이 정확한 해시와 전체 결과 검증을 모두 요구한다. 이번 감사에서 러너 결함을 재실행해 확인하지는 않았다. [빌드 환경 §2](05-BUILD-AND-ENV.md) |

## 5. P1/P2 개선 권고와 실기기 게이트

### P1 — Phase 1에서 반영

- [ ] **RAM 예산을 실측표로 교체한다.** 08의 상주 합계 31.4/41.5/43.7 KB는 표 내부에서 맞는다. P1 35.8 KB는 12개 L2가 한꺼번에 있는 4.4 KB를 더한 모델이며, “종목별 즉시 해제”와 동시 가정할 수 없다. 16 Slot을 허용하면서 시작 읽기 상한을 12개로 잡은 근거도 없다. L2를 **한 종목 로드→계획 저장→해제**하고, 시드의 현재 6루틴과 16 Slot 경계 워킹셋을 모두 계측한다. 수정 포맷, A/B 교체·프로필 재생, 오버레이, 작업 큐, 숫자·문자열 포맷, 변환 중 사본·핸들 사용량의 동시 피크를 포함한다. 128 KiB는 하드 한도, 피크 `< 50 KiB`는 제품 게이트, 36 KiB와 코드 20 KiB는 설계 예산이다. 섹션별 실측으로 20 KiB의 현실성을 판단한다. [아키텍처 §2-1–2-8·6-8](08-V2-ARCHITECTURE.md)
- [ ] **Base64·리소스 피크를 따로 잰다.** 960B의 Base64만 1280B다. 결과 ByteArray와 원문이 동시에 존재하는 하한은 2240B이고 객체·변환 임시 메모리는 추가다. 521B 무게표의 원문은 696B다. JSON 로드와 Base64 변환은 청크별로 분리한다. 60×467B인 L2 원시 상한은 28,020B이며 인덱스·A/B·키와 VM 직렬화 비용을 더해 Storage 점유를 재산정한다. 60종 이름 전체 상주와 6그룹 지연 로드의 실측을 비교한다. 워킹셋 이름을 상주시킬 수 있으면 첫 프레임의 placeholder와 입력 직후 리소스 I/O를 줄인다. [아키텍처 §2-3–2-8·5-2](08-V2-ARCHITECTURE.md)
- [ ] **정량 근거를 재배치한다.** A/B 사본 두 개와 채택 후에도 참조가 남은 원본, L2 read-modify-write의 구·신 값, 시드 디코딩 결과를 샘플링한다. 프로필 원안의 1056B는 종목 오버라이드를 제외한 값이다. Phase 2에 60종 × 9B까지 허용하면 헤더 변경 전에도 1596B다. Phase 2 모듈별 예상 코드 증가분은 합계 10.5 KB로 코드 예산 증분 8 KB보다 크다. 옵티마이저가 줄여 줄 것으로 가정하지 말고 모듈별 활성 빌드로 증분을 잰다. Fletcher의 “약 6천 바이트코드” 근거는 제공되지 않았다. 체크섬·최악 구조 편집·리소스 로드의 콜백 비용을 따로 측정한다. [아키텍처 §1-6·2-2·2-7·3-7](08-V2-ARCHITECTURE.md)
- [ ] **렌더러 수와 실제 코드 크기를 관리한다.** 공용 렌더러를 사용해 07의 15개 Screen ID를 15개 객체나 레이아웃으로 복제하지 않는다. `ViewModel.refresh()`를 `onUpdate`에서 호출하는 08 의사코드는 문자열 할당이 생기면 “onUpdate 할당 0”을 위반한다. 값 변경 때 포맷하고, 이름은 Cold/Warm 캐시에서 준비하며, 렌더러는 참조만 읽는다. 캐시 키에 실제 px 폭·높이, 폰트, 로캘·시드 revision을 넣거나 무효화를 보장한다. `boxW/4`만으로 1–3px 다른 박스가 같은 결과를 읽을 수 있다. 원형 박스는 글자 밴드 전체의 최소 현 폭으로 잡는다. 중심 104, 반경 104, 좌우 여백 8에서 y=34의 안전 폭은 약 138px로 07의 160px보다 작다. APAC 기기의 한국어·숫자 소수점·콜론과 화살표 글리프를 확인한다. [UX §4-1·4-9](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §2-7·5-1–5-2](08-V2-ARCHITECTURE.md)
- [ ] **계측 빌드와 사용자 빌드의 충돌을 제거한다.** 08의 profile은 저장/메모리 로그만 포함하지만 §6-8은 profile의 입력 지연 로그를 요구한다. 게이트용 profile에는 입력·프레임·저장·깨움의 경량 계측을 포함한다. `(:release)` 빈 스텁과 `(:profile)` 구현에 같은 이름이 있으면 `-r`에서 둘 다 살아남을 수 있다. 빌드별 소스 경로 또는 상호배타적인 사용자 태그로 하나의 Perf를 선택한다. 빌드별 기대 심볼, `--build-stats 0`의 섹션별 크기, 부팅 체크포인트를 비교한다. PRG 총 파일 크기를 RAM으로 환산하지 않는다. 출시 빌드에서 테스트 경로·카나리를 제외하고 테스트 PRG를 분리한다. [아키텍처 §5-10·6-2·6-4·6-8](08-V2-ARCHITECTURE.md)
- [ ] **지연 지표가 실패를 잡도록 한다.** 입력 콜백 진입→reducer→프레임 끝의 p50/p95/max를 액션과 함께 기록한다. 저장/로그/로드 겹침은 별도 집계한다. Dispatch 진입 계측은 물리 키→OS 콜백과 콜백 대기를 놓치므로 입력 콜백 시각 및 영상/기기 체감과 대조한다. 프레임 병합은 가장 오래된 미표시 입력과 병합 개수를 기록한다. I/O 계수에는 `getValue`, `setValue`, `loadResource`, 로그를 포함하고 alias·동기 효과 실행으로 우회하는 경로도 검사한다. `onHide` 직접 저장이 입력에서 호출된 종료 스택과 겹치는지 관찰한다. 로그는 고정 링에서 유휴 배출하고 유실 수를 남긴다. [성능 부검 §2–3](04-FR55-PERFORMANCE-POSTMORTEM.md) · [아키텍처 §3-1·5-10·6-6–6-8](08-V2-ARCHITECTURE.md)
- [ ] **큐·키 가드·알림을 스트레스 테스트한다.** 8칸 EventBus와 작업 링의 overflow 정책, stale 작업의 session/slot revision, 읽기 실패 후 홈 입력 가능 상태를 명시한다. 틱과 표시는 병합 가능하고 완료·종료는 유실 없이 처리한다. `HOLD BACK=500ms`, `HOLD START=600ms`는 서로 다르며 Raw 승격 시 짧은 동작은 릴리즈 대기 비용을 갖는다. 눌림별로 한 번만 디스패치하고 release 유실·다른 키·화면 변경·3초 고착에서 해제한다. 3초 가드는 원샷 또는 다른 콜백에서 검사하며, 300ms마다 쓰기를 무기한 연기하는 반복 경로를 제거한다. `HOLD UP`이 짧은 UP을 함께 발사하는지, OS 음악 화면 복귀가 어떤 훅을 보내는지 실기에서 확인한다. [UX §1-3·5-4](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §1-6·3-2·5-5–5-6](08-V2-ARCHITECTURE.md)
- [ ] **정책과 시드의 불확실성을 보존한다.** 시드에는 같은 이름의 매달리기 회/초 종목과 격자 밖 중량이 실제 존재한다. `0.0kg`의 미설정·맨몸, 어시스트 기록의 의미, 확인되지 않은 이름·범위를 임의 변환하지 않는다. Phase 1 스텁은 확인된 동일 종목·단위의 최근값 또는 루틴값을 사용한다. 최근 전체 생략 건은 기본값으로 돌아온다. 시드 설치 완료 표식은 초기 L1/L2가 모두 반영된 뒤 기록하고 중단 복구 시 기존 사용자 기록을 보존한다. [시드](../data/seed-readable.json) · [추천 정책 §1](03-RECOMMENDATION-POLICY.md) · [PRD §4-3](06-V2-PRODUCT-DIRECTION.md) · [아키텍처 §4-7·6-3](08-V2-ARCHITECTURE.md)

### P2 — Phase 2~3에서 닫을 게이트

| 항목 | 요구되는 수정과 판정 |
|---|---|
| **FIT 파이프** | §2에서 확정한 값 범위와 안정 ID를 쓰고 오래된 이벤트나 `(exId,setNum)` 재사용으로 다른 세트가 덮이지 않게 한다. `begin→start→lap→stop→save/discard` 상태와 각 Boolean 실패를 처리한다. sink 초기화가 밀려도 로컬 원장이 값을 보관한다. 최소 1.5초 간격은 SDK 보장이 아니므로 근접 LAP과 마지막 저장을 디코딩해 채택 여부를 결정한다. append 성공·로컬 승인·FIT 파일 저장 사이에는 원자 커밋이 없다. 복구 시 애매한 상태와 실패를 노출하고 PC 파서는 앱/세션/세트 ID로 중복을 제거한다. 세션 분할, 취소 후 재완료, 마지막 빠른 확정, 자동 생성 LAP의 필드 잔류, 종료 훅 누락, 255·256·300초를 실제 파일과 Garmin Connect Laps에서 검사한다. |
| **세션 간 진행 정책** | PRD 06은 `>10%` 급변 방지와 최근 전부 생략 시 과거 기록 미사용을 계승한다. 08의 C1·C3, 테스트 P10은 이를 변경한다. PM이 변경하기 전에는 기본 전략에도 유효부하 대비 10% 초과면 유지, 5% 초과면 2회 확인을 권고한다. 가벼운 종목은 작은 물리 스텝이나 별도 목표 전략으로 다룬다. 보조 예 40→37.5kg, 체중 63kg은 2.5/23≈10.87%라 보수 정책에서 유지다. 분모 `body-assist<=0` 또는 미설정은 증가 후보에서 제외한다. `delta×100 > effective×5` 같은 정확한 곱 비교로 permille 내림 경계를 제거한다. 휴식 동일성 정책은 PM이 확정한다. 구성 불일치의 `holdLast`는 현재 세트 수로 재매핑한다. 총 반복 목표 모드는 목표 미달 검사와의 우선순위를 명시한다. |
| **고심박·유산소** | 무입력 근력 중 실시간 경고를 제품 범위에 두려면 해당 모드에 한해 HR 이벤트/샘플 빈도와 지연 예산을 정한다. `null`과 오래된 샘플, 165/160 히스테리시스, 60초 쿨다운, 정지 화면 경고 갱신, 비표시 시 센서 해제를 검증한다. 인터벌은 예고 3·2·1초와 질주/회복 큐의 우선순위를 정하고 지연된 예고를 몰아서 울리지 않는다. 32 세그먼트 상한에서 커스텀 라운드를 검증하고 인클라인 자유 모드·연장·일시정지를 재개 포맷에 포함한다. |
| **루틴 편집·상품화** | L2 보정의 revision 가드와 손실 없는 완료 원장을 먼저 구현한다. `+1`·드롭·제외는 명시적 종류와 용량 검사를 공유한다. 자동 슈퍼세트의 라운드 휴식은 수동 핀과 독립된 정책으로 PM 결정 후 적용한다. WW 폰트 대체, 한국어 원형 가독성 폴리싱, App Settings 병합, PC 리포트는 앱 크기·RAM 변화가 계측된 뒤 확장한다. |

[추천 정책 §1–3](03-RECOMMENDATION-POLICY.md) · [PRD §4–6](06-V2-PRODUCT-DIRECTION.md) · [UX §4–5](07-V2-UX-INTERACTION-SPEC.md) · [아키텍처 §4-6–4-7·5-7–5-10·7-3](08-V2-ARCHITECTURE.md)

## 6. Phase 1 야간 구현 착수 명세

### USB 없이 완료 가능한 범위

| 순서 | 구현과 합격 조건 |
|---|---|
| **M0 — 툴체인과 프로브 코드** | 별도 앱 UUID와 `fr55` 3.4.2 기준으로 debug/release/profile/test 빌드를 만들고 `--build-stats 0`과 심볼/카나리로 구성을 검증한다. 빌드 모드별 Perf 정의는 정확히 하나다. 시뮬레이터에서 Flash·Mem·Text·Res·Vibe·Key·Log 프로브가 실행되는지 확인한다. Raw 키 승격과 실기기 수치 게이트는 측정 대기다. |
| **M1 — 순수 코어 및 복구 코덱** | P0 계약으로 `Bytes/WeightModel/Catalog/SessionStore/SessionCore/DualAnchor/HistoryCodec` 및 Planner 스텁을 구성한다. 시간과 저장 경계는 가짜 시계·가짜 백엔드로 제어한다. 아래 회귀 시험 및 08 §6-4의 Phase 1 테스트가 모두 통과해야 한다. |
| **M2 — 실제 진입점 연결** | Behavior 키, 단일 View/Timer, `Persistence/Preloader`, 프레임 revision, 별도 후처리 작업, 프로필 의도 재생을 연결한다. 유휴 화면에서 작업 정리 후 주기 웨이크업 0, 10연타로 dirty 세션 저장 1회, 입력·렌더 I/O 0을 확인한다. A/B 손상 주입과 정상 종료·강제중단 무작위 30회는 마지막 성공한 체크포인트와 비교한다. profile에서 부팅·세션 시작·편집·저장·종료 피크와 최악 콜백을 기록한다. |
| **M4 — Phase 1 와이어프레임** | M3 전에 07의 Phase 1 키맵을 붙인다. 홈→첫 세트 1클릭, 다음 세트 준비, 기본/종료/연장 휴식, 시간 상태 4개, Coarse·0kg 초기 설정, W1, 순서/핀, Undo, 휴식 고정, 이어하기 게이트, 조기 종료·요약을 사용자 경로로 검증한다. P2 메뉴는 숨긴다. 동일한 레이아웃·키 코드의 FR55 설치 후보를 만든다. |

**필수 회귀 시험.** 의도치 않은 제외를 잡기 위해 Phase 1 목록과 테스트 이름을 함께 고정한다.

| 스위트 | 벡터 |
|---|---|
| 코덱·시드 | `00/7F/80/FF`, signed16 `−32768/−25/32767`, u32 `0x7FFFFFFF/0x80000000/0xFFFFFFFF`, CRC 표준 벡터와 00↔FF 차이, 실제 길이/타입/미래 schema/parity, 세대 wrap, ID 0/59/254와 255 예약, 빈 무게표, L2 254/255/256/300초, `rest5 255/256`, 60세트와 16 Slot 경계 |
| 세트·Undo·기구 | `COMPLETE→UNDO` 300회 반복 후 순번, 오버레이 중 최근 완료 표시, Warm 삽입 앞/중간/끝·오버랩 이동·거절 시 무변경, W1 후 본세트 90kg 유지, 41.3→40kg 전파, 비균등 Coarse, 보조 중량 숫자 방향, 연속 `manualKg`, 시간과 드롭의 앵커 격리, 수동 편집·계획 보존과 고정 시드 난수 시퀀스별 불변식 |
| 상태·키·시간 | 부팅 연타, 정상/일찍 시작/0초 `BACK×3`/연장 재만료, 0초 메뉴·피커 복귀, 완료·연장→시간 READY, 32초 조기 종료, `TIMED_DONE` 보정/재개/종료, 10초 부스팅 경계, 1799/1800초와 시계 역행, `A→B→A` 교대 및 타이머 소유자, 종료/폐기/최종 요약 Undo, `HOLD DOWN`·LIGHT 바인딩 0 |
| Scheduler·영속성 | `onFire` 안의 `set/clear`, 만료와 입력 동시, stale/중복 콜백, 50ms 하한과 1Hz 지연 틱 1회 처리, 저장 예약 병합, retry 중 재편집, 키 릴리즈 유실, A/B 각각의 손상·실패, 세션→프로필의 모든 쓰기 경계, `FINISHING→각 L2→L1→EMPTY`의 전원 장애와 재시도, 0세트 및 일부 생략으로 조기 종료 |
| 빌드·러너 | 기대 테스트 이름·개수 고정, `RESULTS`의 각 행과 마지막 `PASSED (passed=N, failed=0, errors=0)` 일치. 알려진 SHA의 exit 1만 예외이며 0 tests·로그 누락·FAIL/ERROR·카나리는 실패한다. 러너 소유 시뮬레이터만 유한 회수 재시작하고 hang 로그를 보존한다. 테스트 **100%**는 예상된 전 항목을 실행한 기준이다. |

### FR55 USB 연결 후 수행할 범위

1. **M0 실기기 프로브.** 별도 UUID의 `FITPROBE` 및 별도 이름으로 키 이벤트 순서·중복·유실·훅, Flash 읽기/쓰기와 로그 비용, 한국어 폭 및 글리프, Base64/리소스 순간 메모리를 잰다. Flash는 64B/992B/4KB와 버퍼 고정 여부, 유휴/연타와 겹친 경우를 포함한다. 진동은 1회 배열을 재사용해 5/3/2 펄스의 간격과 음악 이탈·알림 겹침을 확인한다. 짧은 탭 지연 게이트를 통과한 보너스만 활성화한다.
2. **M3 실기기 성능.** 별도 `FITSOLO2.PRG`를 사용자 확인과 백업 절차를 거쳐 설치하고 기존 `FITSOLO.PRG` 해시를 전후 비교한다. 계측 빌드에서 200회 이상 입력으로 Hot p50 30ms/p95 60ms/max 120ms, Warm 첫 프레임 p95 120ms, 부팅→홈 0.6초·홈 START→첫 기록 1초의 잠정 게이트를 측정한다. 저장·로드가 겹친 지연, 긴 입력 버스트와 0초 경계의 키 의미도 합격 조건이다. 메모리 피크 `< 50 KiB`, 유휴 주기 0Hz, 진행 카운트다운 1Hz와 유한 효과의 별도 카운트, 정상 저장과 복구 성공을 확인한다. `APPS/LOGS/FITSOLO2.TXT`의 계측 오버헤드를 별도로 기록한다.
3. **M5 헬스장 실사용.** 실제 연타·종목 교대·중량 램프·장시간 이탈·0초 연장·오입력 복구를 확인한다. 보너스 키 OFF에서도 핵심 경로가 성립해야 한다. 시뮬레이터 합격은 M3 진입 근거다. Phase 2 착수 판단에는 M3 로그와 M5 사용자 관찰을 함께 사용한다.

[실기기 설치 규칙](../AGENTS.md) · [빌드 환경 §2–3](05-BUILD-AND-ENV.md) · [PRD §6](06-V2-PRODUCT-DIRECTION.md) · [아키텍처 §6-4–6-8](08-V2-ARCHITECTURE.md)
