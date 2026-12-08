# FITLOG Solo v2.4 Phase 1 독립 교차 감사

**최종 판정 — NO-GO (M3 FR55 첫 설치).** 웜업만 마치고 종료해도 기존 운동 이력이 밀려나며, 번들 시드의 첫 루틴에서 다른 세트 중량을 섞어 추천 횟수를 계산한다. 앱이 직접 저장한 세션을 재시작 시 거절하거나, 프로필 오류 때문에 운동 종료가 멈추는 경로도 확인했다.

## P0 — M3 설치 전 수정

### [P0] 웜업만 완료한 세션을 운동 이력에 넣지 않도록 수정 — [Lifecycle.mc:30](../source/app/Lifecycle.mc#L30)

기존 기록이 있는 `가슴 + 등 A`에서 덤벨로우 웜업만 완료한 뒤 휴식 설정에서 운동을 종료하면 재현된다. W1이 `seq`와 전체 완료 수를 올려 저장 종료 조건을 통과하고, 남은 본세트는 모두 생략으로 기록된다. 그 결과 실제 본세트를 하나도 하지 않았는데 루틴의 모든 종목에 최신 전체 생략 회차가 생겨 다음 추천이 기본값으로 돌아간다. 이 동작을 반복하면 종목당 최근 3회 보관 규칙으로 기존 성공 기록이 밀려난다. 종료 저장 조건을 완료 **본세트** 기준으로 바꾸고, W1만 완료한 세션은 상위 세대 `EMPTY`로 닫으면서 이미 고정한 프로필은 별도로 보존한다. 회귀 조건은 종료 전후 모든 L1·L2의 바이트 동일성이다. [SessionCore.mc:425](../source/core/SessionCore.mc#L425) · [SessionCore.mc:676](../source/core/SessionCore.mc#L676) · [HistoryCodec.mc:169](../source/core/HistoryCodec.mc#L169)

### [P0] 추천에 같은 세트의 직전 무게와 횟수를 함께 사용 — [Planner.mc:79](../source/core/Planner.mc#L79)

첫 설치 시 `가슴 + 등 A`의 덤벨로우 직전 기록은 `13kg×12, 15kg×12, 15kg×12`다. 첫 세트 준비에서 UP 한 번으로 14kg을 선택하면 첫 세트 12회에 슬롯 마지막 15kg을 붙여 **15회**를 추천한다. 동일 세트 기준 `13kg×12`로 환산하면 **9회**다. 현재 슬롯당 중량 한 칸으로는 혼합 중량을 정확히 나타낼 수 없다. L2 프리로드에서 완료 이력을 세트별 쌍으로 보존하는 포맷을 합의하거나, 현재 포맷을 유지한다면 쌍을 입증할 수 없는 슬롯은 계획값으로 폴백한다. 이 시드에서 첫 세트 14kg과 후속 세트의 각 중량을 확인하는 회귀 케이스가 필요하다. [seed-v2.json:920](../data/seed-v2.json#L920) · [DualAnchor.mc:56](../source/core/DualAnchor.mc#L56) · [계약 §2-2](10-V2-PHASE1-CONTRACT.md#2-2-dual-anchor--epley-1rm-동적-추천-1--18회-순수-정수-연산)

### [P0] 앱이 저장한 세트 UID를 재시작 검증에서도 허용 — [SessionStore.mc:375](../source/core/SessionStore.mc#L375)

본세트 58개의 유효한 루틴에서 미수행 종목 A·B에 차례로 W1을 넣으면 UID 59·60이 된다. A의 W1만 취소하고 다시 넣으면 활성 세트는 60개지만 새 UID는 61이다. 저장은 성공하고 재시작 검증은 UID가 60보다 커 레코드를 버린다. 이 상태에서 본세트까지 완료하고 두 세대에 저장하면 양쪽 A/B가 모두 거절돼 진행 기록 전체를 잃는다. 생존 세트의 UID를 유지하면서 UI가 반복 발급할 수 있는 범위와 검증 범위를 통일하고, 삭제된 UID를 재사용할 때는 Phase 2 기록 참조와의 충돌을 막는다. 두 슬롯에 실제 저장 후 재부팅을 재현하는 테스트를 추가한다. [SessionStore.mc:426](../source/core/SessionStore.mc#L426) · [SessionStore.mc:679](../source/core/SessionStore.mc#L679)

### [P0] 프로필의 미래 버전 때문에 운동 종료가 멈추지 않도록 수정 — [Persistence.mc:162](../source/app/Persistence.mc#L162)

키 3 또는 5에 인식 가능한 미래 프로필을 둔 채 현 버전을 열면 `selectProfile()`은 프로필만 잠그고 공유 오류를 `ERR_FUTURE`로 둔다. 세션 A/B가 정상이면 루틴 시작과 완료가 가능하다. 저장 종료 시 첫 단계의 `FINISHING` 쓰기는 성공하지만 공유 오류 때문에 다음 단계가 예약되지 않는다. 입력은 종료 중 상태에 막히고 같은 데이터로 재시작하면 첫 단계에서 다시 멈춘다. 프로필 보호 상태와 각 커밋 작업의 재시도 결과를 분리해, 프로필 키는 보존하면서 세션·L2·L1·`EMPTY` 커밋을 완료하도록 한다. 이 조합에서 재부팅 후까지 `EMPTY`와 미래 프로필 원본을 검증한다. [Preloader.mc:282](../source/app/Preloader.mc#L282) · [Lifecycle.mc:7](../source/app/Lifecycle.mc#L7) · [Dispatcher.mc:66](../source/app/Dispatcher.mc#L66)

## P1 — Phase 2 착수 전 또는 M3 직후 수정

### [P1] 휴식 고정 재생 실패 때문에 저장 종료와 폐기가 밀리지 않도록 수정 — [Persistence.mc:176](../source/app/Persistence.mc#L176)

`REST_PIN` 의도가 세션 A/B에 저장된 뒤 프로필 키 한 곳의 쓰기만 계속 실패하도록 주입한다. 사용자가 운동 저장 또는 폐기를 선택해도 프로필 저장 시도가 항상 `_finishPass()`와 `_saveSession(true)`보다 앞서고 실패할 때마다 반환한다. 세션·이력 키가 정상이어도 종료되지 않는다. 정상 순서는 올바르다. 의도 세션을 먼저 봉인하고 프로필의 다음 홀짝 세대를 저장한 뒤 의도를 지우며, 프로필 쓰기 전·후 전원 차단에서도 같은 값은 멱등 재생된다. W1 고정은 프로필 쓰기까지 RAM에서 대기하며, 그 전에 전원이 끊기면 휴식 의도만 다시 재생된다. 의도 저널을 유지한 채 종료를 진행할 복구 경로를 정의하거나, 실패한 고정 요청을 명시적으로 해결할 수 있게 한다. [Dispatcher.mc:108](../source/app/Dispatcher.mc#L108) · [Persistence.mc:138](../source/app/Persistence.mc#L138) · [Persistence.mc:193](../source/app/Persistence.mc#L193)

### [P1] 미래 버전 또는 읽기 실패 이력을 루틴 시작 전에 처리 — [Preloader.mc:326](../source/app/Preloader.mc#L326)

루틴 종목의 L2를 읽을 때 오류가 나거나 미래 스키마가 발견되면 `history()`는 `readFailed`와 오류를 남긴다. `planStep()`은 이를 무시하고 `null`을 기록 부재로 해석해 운동을 시작한다. 미래 L2는 종료 시 덮어쓰기를 막는 보호가 실제로 작동하지만, 사용자는 저장할 수 없는 세션을 이미 수행한 뒤다. 프리로드에서 기록 없음, 일시적 읽기 실패, 미래 버전을 구분하고 읽기 재시도 또는 루틴 시작 차단을 결정한다. [Preloader.mc:66](../source/app/Preloader.mc#L66) · [Persistence.mc:233](../source/app/Persistence.mc#L233)

### [P1] 같은 FITSOLO2 App ID의 구형 레코드를 식별해 보존 — [Preloader.mc:260](../source/app/Preloader.mc#L260)

현재 앱 ID의 A/B 양쪽에 구형 세션 992B 또는 프로필 152B만 있으면 길이 검사에서 탈락한다. 부팅은 빈 세션과 기본 프로필을 그대로 사용하며, 다음 정상 저장부터 이전 키를 덮어쓸 수 있다. 정상 v2.4 레코드 한쪽이 살아 있으면 그 레코드를 채택하고, 인식 가능한 미래 세션·프로필은 잠그는 경로가 있다. 구형 레코드는 별도로 식별해 지원 범위에 맞춰 변환하거나 보존 상태를 알려야 한다. v0.1 `FITSOLO.PRG`는 매니페스트에 기재된 별도 App ID를 쓰므로 이 포맷 변경의 대상은 같은 App ID를 사용하는 FITSOLO2 데이터다. 설치 전후 기기 파일 보존은 이번 감사 범위 밖이다. [Preloader.mc:282](../source/app/Preloader.mc#L282) · [SessionStore.mc:578](../source/core/SessionStore.mc#L578) · [ProfileStore.mc:163](../source/core/ProfileStore.mc#L163) · [manifest.xml:4](../manifest.xml#L4)

### [P1] 피라미드 세트의 수동 조정을 조정 전 목표와 비교 — [DualAnchor.mc:105](../source/core/DualAnchor.mc#L105)

`하체 + 어깨 B`의 레그프레스 첫 세트를 시드대로 `80kg×13` 완료하면 둘째 세트는 `90kg×10`이다. 휴식에서 한 번 내려 80kg으로 맞추면 오늘 직전 실측 중량과 같아 Epley 분기가 건너뛰어진다. 해당 세트의 직전 `90kg×10`을 환산하면 15회지만 현재는 10회다. 수동 조정값을 해당 세트의 조정 전 자동 중량과 비교한다. 두 값이 같을 때 기존 추천으로 복귀한다. [seed-v2.json:1145](../data/seed-v2.json#L1145) · [SessionCore.mc:343](../source/core/SessionCore.mc#L343)

### [P1] 휴식 시간을 늘려 카운트다운이 돌아오면 지난 진동을 취소 — [SessionCore.mc:625](../source/core/SessionCore.mc#L625)

150초 휴식에서 피커를 미리 열고, 0초 첫 진동 직후 목표를 180초로 바꾼다. 새 남은 시간은 약 30초로 올바르지만 이전 만료의 남은 진동 4회가 새 카운트다운 중에 울린다. 새 0초 도달 시 다시 5회가 시작된다. `REST_PIN`이 이전 만료를 무효화하는 전이에 한해 휴식 진동 예약을 취소한다. 일반 중량 조절과 종목 전환 뒤에도 같은 휴식이 이어지는 경우에는 예약을 유지한다. [Feedback.mc:19](../source/app/Feedback.mc#L19) · [Feedback.mc:54](../source/app/Feedback.mc#L54)

### [P1] 무효 RTC에서 실제 경과를 모르는 휴식을 절전으로 유지 — [SessionCore.mc:768](../source/core/SessionCore.mc#L768)

150초 휴식 도중 RTC가 무효인 상태로 시작하면 부팅은 기한을 `now−900s`로 가정해 SLEEP을 표시한다. 이어하기를 선택한 뒤 휴식을 300초로 고정하면 이 대체 기한에 150초를 더해, 실제 경과를 모르는 상태에서 `+12:30` 및 1Hz 틱이 살아난다. 복원 시 사용한 대체 표시와 실측 가능한 경과를 구분해, RTC 무효 중에도 설정값은 고정하되 활성 휴식은 SLEEP으로 유지한다. [SessionCore.mc:628](../source/core/SessionCore.mc#L628) · [SessionCore.mc:757](../source/core/SessionCore.mc#L757)

### [P1] 첫 세트 완료 전에도 HOLD START는 종료 확인을 열도록 수정 — [UiState.mc:227](../source/ui/UiState.mc#L227)

HOLD START가 전달되는 빌드에서 첫 PREP 또는 첫 WORK의 무게와 횟수를 바꾼 뒤 길게 누르면 `seq == 0`에서 즉시 폐기된다. 계약 §1-2는 이 액션을 비파괴 종료 확인으로 정했다. 짧은 버튼과 홀드의 물리 판별 여부와 별개로, 논리 HOLD START에는 확인을 거친 뒤에만 상위 세대 `EMPTY` 쓰기를 예약한다. [Keymap.mc:40](../source/ui/Keymap.mc#L40) · [Lifecycle.mc:40](../source/app/Lifecycle.mc#L40)

## P2 및 관찰 메모

- **[P2] 60개 한도에서 본세트 공간을 먼저 확보한다.** 유효한 `20+20+20` 루틴에서 첫 종목 W1이 고정돼 있으면 조립 중 앞 슬롯이 여유 공간으로 판단해 W1을 추가한다. 마지막 슬롯은 총 61개가 되어 실패하고 루틴 전체가 초기화된다. 전체 루틴의 본세트를 먼저 예약하고 남은 용량에 W1을 넣는다. 현재 번들 루틴의 본세트 최대는 18개다. [Planner.mc:24](../source/core/Planner.mc#L24) · [Planner.mc:64](../source/core/Planner.mc#L64) · [Preloader.mc:328](../source/app/Preloader.mc#L328)
- **[P2] 17번째 웜업 고정에 결과를 표시한다.** 번들 루틴에서 웜업을 고정할 수 있는 서로 다른 종목은 17개이며 프로필 한도는 16개다. 새 종목의 고정이 거절되어도 메뉴를 닫기 때문에 성공과 구별할 수 없다. 가득 찬 경우 비활성화 사유나 실패 결과를 표시하고 이미 고정된 종목은 계속 갱신할 수 있게 한다. [ProfileStore.mc:137](../source/core/ProfileStore.mc#L137) · [UiState.mc:130](../source/ui/UiState.mc#L130) · [UiState.mc:270](../source/ui/UiState.mc#L270)
- **[P2] 0kg과 미설정의 기본 단위를 구별한다.** 0kg을 직접 기록한 바벨·핀 종목을 다시 열면 미설정과 같은 큰 단위(10kg·5kg)로 시작한다. 계약 표는 `KG_UNSET`만 예외로 두고 있다. 또한 맨몸 종목의 PREP·REST에서는 기구 조절 비활성 규칙과 달리 UP/DOWN이 기록 횟수를 바꾼다. 번들에는 맨몸 종목이 없으며 현재 키맵 테스트는 이 동작을 기대한다. [WeightModel.mc:138](../source/core/WeightModel.mc#L138) · [Keymap.mc:45](../source/ui/Keymap.mc#L45) · [InputKeymapTest.mc:94](../test/InputKeymapTest.mc#L94)
- **[P2] 유휴 0Hz 계측을 상태별로 구분한다.** `W` 로그는 다음 타이머 콜백에서만 배출되고 그 순간의 상태에 이전 구간의 깨움 횟수 전체를 붙인다. 긴 유휴 동안에는 0회 기록이 생성되지 않으며, 휴식 직후 WORK로 넘어가면 앞 상태의 카운트가 WORK에 귀속될 수 있다. 실기기에서 각 화면의 관측 구간과 깨움 원인을 분리해야 한다. [source-perf/profile/Perf.mc:85](../source-perf/profile/Perf.mc#L85) · [perflog.py:44](../tools/perflog.py#L44)
- **추천 정책 범위.** 수동 횟수가 우선하고, Epley 분기는 이상치 자동 적응보다 앞선다. 오늘 앵커의 하한 `max(3, minR/2)`, 보조 부하 `체중−보조량`과 `HINT_MORE_ASSIST`, `KG_UNSET`·유효 부하 0 폴백, 시간/맨몸의 중량 조절 제외, 정수 1–18회 제한과 3600초 패킹을 확인했다. 동일 계획 중량은 오프그리드 실측값을 직접 상속한다. Phase 1 Planner는 최신 회차의 완료값을 쓰며, 그 회차가 전부 생략이면 루틴 기본값을 쓴다. 문서 03의 최저 세트 +1회와 2회 연속 상한 달성에 따른 자동 증량은 Phase 2 정책 범위다. [DualAnchor.mc:36](../source/core/DualAnchor.mc#L36) · [DualAnchor.mc:78](../source/core/DualAnchor.mc#L78) · [Planner.mc:28](../source/core/Planner.mc#L28) · [아키텍처 §4-6](08-V2-ARCHITECTURE.md#4-6-세션-간-점진적-과부하-엔진-planner-p2-구현--progression)
- **시간 세트의 강제 종료 복원.** `onHide` 경로는 그때의 경과를 즉시 보존한 뒤 PAUSED로 전환한다. 종료 훅이 없는 강제 중단은 마지막 저장 시점의 경과를 복원한다. 진행 틱은 저장을 예약하지 않으므로 300초 세트를 시작 직후 한 번 저장하고 200초에 전원을 차단하면 시작 직후의 저장값으로 돌아간다. 현재 테스트는 32초에 `checkpoint()`를 직접 호출해 앱 종료 훅과 실제 저장 예약을 검증하지 않는다. [Dispatcher.mc:39](../source/app/Dispatcher.mc#L39) · [SessionCore.mc:219](../source/core/SessionCore.mc#L219) · [SessionCore.mc:772](../source/core/SessionCore.mc#L772) · [SessionCoreTest.mc:255](../test/SessionCoreTest.mc#L255)
- **휴식·포맷 검산.** `due += newTotal−oldTotal`의 밀리초 환산, 0초 및 정확히 +900초에서의 상태 전이, W1 다음 휴식 60초 고정, 재개 시 epoch 초차의 `[-100000,+1276]` 제한과 밀리초 보정은 코드와 일치한다. `_reindex`는 삽입 `>= pos`, 삭제 `>= i+1`로 이동한 레코드를 정확히 따라간다. 소유 슬롯의 first는 유지하고 이후 슬롯만 보정하며 삭제한 커서는 W1 취소 호출부가 다시 지정한다. UID 문제는 이동 기준과 독립적이다. [SessionCore.mc:161](../source/core/SessionCore.mc#L161) · [SessionCore.mc:472](../source/core/SessionCore.mc#L472) · [SessionStore.mc:413](../source/core/SessionStore.mc#L413) · [SessionCore.mc:589](../source/core/SessionCore.mc#L589)

## 회귀 테스트 맹점

| 추가로 검증할 시나리오 | 현재 테스트의 경계 |
|---|---|
| W1만 완료하고 설정에서 저장 종료한 뒤 기존 L1·L2와 프로필 비교 | W1 격리 테스트는 본세트도 하나 완료하고 코덱을 직접 검사한다. [DualAnchorTest.mc:126](../test/DualAnchorTest.mc#L126) |
| 58개 본세트에서 W1 A/B 추가 → A 취소·재추가 → A/B 각각 저장 → 부팅 | 용량 케이스는 UID 60에서 끝나며 정상 삽입·삭제 왕복만 검증한다. [SessionCoreTest.mc:214](../test/SessionCoreTest.mc#L214) |
| 실제 시드의 혼합 중량, 피라미드 다음 세트를 오늘 직전 중량으로 조정 | Epley 벡터는 동일 중량 이력을 주입하고, 혼합 중량 벡터는 자동 중량 이동을 주로 검증한다. [DualAnchorTest.mc:19](../test/DualAnchorTest.mc#L19) · [DualAnchorTest.mc:84](../test/DualAnchorTest.mc#L84) |
| REST_PIN과 W1 고정을 함께 대기시킨 뒤 쓰기마다 전원 차단, 프로필만 쓰기 실패, 미래 프로필·L2 상태에서 Dispatcher 종료 실행 | 기존 전원 차단은 정상 종료와 휴식 의도를 별개로 실행한다. 미래 프로필은 잠금까지 확인한다. [PersistenceCodecTest.mc:95](../test/PersistenceCodecTest.mc#L95) · [PersistenceCodecTest.mc:129](../test/PersistenceCodecTest.mc#L129) |
| 첫 진동 중 REST_PIN을 연장, 무효 RTC에서 고정값 재설정, 완료 0개에서 HOLD START 호출 | 휴식 산식과 정상 진동 순서를 분리 검증하고, HOLD START는 액션 매핑까지 확인한다. [SessionCoreTest.mc:100](../test/SessionCoreTest.mc#L100) · [SessionCoreTest.mc:311](../test/SessionCoreTest.mc#L311) · [InputKeymapTest.mc:17](../test/InputKeymapTest.mc#L17) |

## 체크리스트

| 감사 항목 | 결과 | 근거 |
|---|---|---|
| REST_PIN·W1 프로필 세대 및 장애 복구 | **FAIL** | 정상 순서와 홀짝 유지. 프로필 오류가 종료 커밋을 중단시킨다. |
| 추천·이상치·기구별 Epley | **FAIL** | 산식·보조 부호·클램프 통과. 혼합 중량의 직전 세트 쌍과 수동 조정 기준이 틀린다. |
| 휴식 경계·900초 절전·RTC·진동 | **FAIL** | 정상 기한 전이와 600/1100ms × 5, 시간 완료 500/900ms × 2, 수동 본세트 완료 무진동 이벤트 확인. 기한 재설정 뒤 남은 진동과 무효 RTC 처리에서 실패한다. |
| 삽입·삭제와 1,144B 세션 복원 | **FAIL** | 세트 인덱스와 직전 횟수 이동은 맞지만 발급한 UID가 부팅 검증을 넘을 수 있다. |
| 구형·손상·미래 데이터 및 기존 v0.1 격리 | **FAIL** | 정상 v2.4 단일 슬롯 복구와 별도 v0.1 App ID 확인. 같은 ID의 구형 데이터 보존과 미래 데이터 오류 격리에 결함이 있다. |
| 입력 콜백의 플래시 I/O 0회 및 디바운스 | **WARN** | 검토 범위의 `Keymap → Dispatcher → SessionCore/UiState`가 Storage·리소스 I/O를 직접 호출하지 않는다. 일반 저장은 **1,500ms**이며 최대 대기 목표는 8,000ms다. 브리프의 1,200ms와 다르며, 문서 10에는 수치가 없다. [Persistence.mc:5](../source/app/Persistence.mc#L5) |
| PREP·WORK·REST_OVERTIME_SLEEP의 유휴 0Hz | **PASS** | 세 상태 모두 `S_TICK`이 꺼진다. 일회성 저장 등 예약이 모두 끝나면 실제 Timer를 정지시킨다. 실기기 전력·주기 실측은 남아 있다. [Dispatcher.mc:119](../source/app/Dispatcher.mc#L119) · [Scheduler.mc:105](../source/app/Scheduler.mc#L105) |
| 코어 순수성·FR55 정적 크기 | **PASS** | 코어의 UI/Storage/System 런타임 의존 0건. 기존 release 로그의 foreground는 74,414 / 131,072B (56.77%), 정적 여유 56,658B다. 실행 중 메모리 피크와 화면 반응 시간은 별도 측정 대상이다. [기존 release 빌드 로그](../bin/release/build.log) |
| 기구 프리셋·3단 순환·WORK 최소 단위·시드 | **PASS** | 현재 시드의 레그프레스·핵스쿼트 `plate_heavy`, exId 1 제외, 덤벨 랙, WORK의 `ARG_MIN_STEP`을 확인했다. 0kg 및 맨몸 예외는 P2에 기록했다. |
| 메뉴·종목 전환·예약 키 | **FAIL** | 논리 키맵 LIGHT/HOLD DOWN 무바인딩, HOLD BACK OFF 폴백, 직전 미완료 슬롯 선두 고정, 휴식 Undo 우선순위를 확인했다. 첫 세트 전 HOLD START 확인 누락은 재현된다. 실제 홀드 전달과 화면의 ★ 표시는 제외 범위다. [Keymap.mc:16](../source/ui/Keymap.mc#L16) · [UiState.mc:117](../source/ui/UiState.mc#L117) |
| 시드 검사·빌드·회귀·FITPROBE | **WARN** | 읽기 전용 시드 검사 통과, 제외 파일을 빼고 실행한 lint는 30개 파일에서 0건. 기존 로그에서 6종 빌드 성공 및 경고 0건, 일반 36/36 통과, 카나리에서 지정 1건만 실패를 확인했다. FITPROBE에 진동 두 패턴과 HOLD BACK/START 단발 타이머가 있다. [일반 로그](../bin/test/runner-1.log) · [카나리 로그](../bin/canary/runner-1.log) · [ProbeApp.mc:58](../harness/probe/source/ProbeApp.mc#L58) |

기준은 [v2.4 계약](10-V2-PHASE1-CONTRACT.md), [추천 정책](03-RECOMMENDATION-POLICY.md), [FR55 성능 부검](04-FR55-PERFORMANCE-POSTMORTEM.md), [감사 브리프](briefs/BRIEF-W1C-CODEX-AUDIT.md)다. 동기화 코드가 작업 트리의 신규 파일이라 현재 전체 구현을 대상으로 읽기 전용 분석을 했다. 병렬 패치 중인 `source/ui/InputAdapter.mc`, `source/ui/screens/Wireframe.mc`, `source/ui/ViewModel.mc`, `tools/install_device.py`는 제외했다. 빌드와 `tools/run_tests.py`를 다시 실행하지 않았으며 워치 설치와 실기기 계측은 수행하지 않았다.

## PM용 5줄 요약

1. **NO-GO.** 기록 보존과 종료 복구를 수정한 뒤 FR55 첫 설치를 진행한다.
2. 웜업만 하고 종료해도 예전 운동 기록이 밀려날 수 있다.
3. 첫 루틴에서 중량을 13kg에서 14kg으로 올리면 기준 9회 대신 15회를 추천한다.
4. 저장 장애나 웜업 반복 편집 뒤에 운동 종료가 멈추거나 재시작 시 진행 기록을 잃을 수 있다.
5. 기존 회귀 36개는 통과했다. 이번에 찾은 경로와 실제 워치 반응 속도는 별도로 확인해야 한다.
