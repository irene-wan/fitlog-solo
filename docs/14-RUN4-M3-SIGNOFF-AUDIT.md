# 14. FR55 Run 4 M3 사인오프 감사

## 발견 사항

### [P1] 기록 횟수와 현재 중량의 추천을 각각 계산한다 — source/ui/ViewModel.mc:473

Run 4의 `SCR_WORK`는 중앙 숫자와 추천 줄에 같은 draft를 사용했다. `40kg × 10회`에서 `UP`을 누르면 중앙의 `11회`와 함께 하단도 `11회 추천`으로 바뀌고, 짧은 탭으로 확정한 뒤에도 그 상태가 유지된다. 첫 수동 조정이 Epley 색이나 감량·보조 증가 힌트까지 지울 수 있고, W1 기록 화면도 같은 경로를 탄다. 사용자 실기기 관찰과 소스가 일치한다. 감사 도중 작업 트리에 들어온 `recommend()` 및 추천 캐시 변경은 이 경로를 교정한다. 해당 수정본의 실기기 결과는 아직 없다. [Run 4 사용자 보고](briefs/W2E-CODEX-RUN4-AUDIT.md) · [ViewModel 추천 줄](../source/ui/ViewModel.mc#L471) · [수동 횟수 분기](../source/core/DualAnchor.mc#L115)

### [P2] 미설정 중량의 기록 화면에서 센티널을 숨긴다 — source/ui/ViewModel.mc:396

기록 화면은 무게 포커스에서 `KG_UNSET = 0xFFFF`를 그대로 `_bigKg()`에 넘겨 `6553.5 kg`을 만든다. 유효한 재현 경로는 중량·이력이 미설정인 중량 종목에서 준비 화면 `미설정` → `START` → 짧은 `BACK`이다. 특히 W2D의 `BACK` 미리보기 때문에 이 값은 홀드를 분류하기 전에도 나타난다. 준비·휴식에 쓰는 미설정 분기를 기록 화면의 무게 포커스에도 적용한다. 기존 테스트는 미설정 바벨의 첫 증량과 정상 중량의 포커스 전환을 각각 확인한다. [기록 분기](../source/ui/ViewModel.mc#L388) · [준비·휴식 분기](../source/ui/ViewModel.mc#L435) · [기록 진입](../source/core/SessionCore.mc#L417) · [미설정 바벨 테스트](../test/InputKeymapTest.mc#L294)

### [P2] 반대 키가 먼저 들어와도 HOLD UP 미리보기를 되돌린다 — source/app/Dispatcher.mc:265

`UP`을 누른 채 550ms 전에 `DOWN` raw press가 들어오면 `settle(DOWN)`이 `UP`을 즉시 확정한다. 이후 두 키가 눌린 상태에서 `onMenu()`가 들어오면 `pendingKey`는 `DOWN`이다. `onMenu`는 `UP` 스냅샷에 접근할 수 없고 `key(MENU)`가 `DOWN`만 원복한다. 예를 들어 준비에서 `100 → 110 → 100kg`을 미리 본 뒤 설정을 열면 홀드에서 생긴 `110kg`이 남고 `H_LASTMUT`와 저장 예약도 이미 갱신돼 있다. 같은 콜백 순서는 기록 횟수·시간 보정·목록 커서에도 적용된다. 단독 HOLD UP과 START 중첩은 테스트에 있다. 반대 방향 누름과 홀드의 실제 펌웨어 전달 순서는 실기기 재현 항목이다. [미리보기 정리](../source/app/Dispatcher.mc#L253) · [HOLD UP 처리](../source/ui/InputAdapter.mc#L114) · [기존 단독 HOLD UP 테스트](../test/InputKeymapTest.mc#L161)

### [P2] 화면을 바꾸지 않은 입력을 프레임의 액션과 처리 시간에서 제외한다 — source-perf/profile/Perf.mc:76

예를 들어 `98 → 99회`로 프레임을 예약한 뒤 그리기 전에 상한에서 `UP`을 한 번 더 누르면 `inputCancel()`은 `taps`만 내린다. 두 번째 입력의 `inputEnd()`는 무변화 처리 시간까지 합산하고, 직전 `inputAction()`은 대기 중인 표본의 액션을 이미 덮었다. 액션이 같은 상한 사례도 `taps=1`에 두 처리 시간이 들어간다. 서로 다른 액션이면 분류까지 어긋난다. 유효 입력에 대해서만 액션·탭·`t_logic`을 확정하고 물리 입력 수를 별도로 세면 차기 UI 비교에서 이 오염을 피할 수 있다. [계측과 취소 순서](../source/app/Dispatcher.mc#L139) · [Perf 카운터](../source-perf/profile/Perf.mc#L62)

## 판정

**사용자 체감 속도 승인. M3 전체 사인오프는 보류.** 한국어 FR55(FW `11.03`)에서 단일 탭은 사용자가 승인했고, 약간의 지연이 남은 연타도 수용했다. Run 4에서 신규 크래시와 워치독은 각각 **0건**이다. 숫자 단일 탭의 앱 계측 중앙값은 **154ms**, 남은 연타 표본은 **275ms**다. 기록 화면의 추천 결함은 실제 사용에서 발견됐다. 또한 현행 아키텍처의 잠정 M3 기준인 `profile` p95 ≤60ms·최대 ≤120ms·200입력 이상과 메모리 `<50KB`는 이 실측으로 충족되지 않는다. 속도에 대한 사용자 결정은 유효하며, 계약 수치 갱신과 수정본의 짧은 실기기 회귀 검증을 전체 사인오프 조건으로 둔다. 화면 겹침과 외관은 Track 2B 범위다. [감사 브리프](briefs/W2E-CODEX-RUN4-AUDIT.md) · [기존 M3 기준](08-V2-ARCHITECTURE.md#6-8-phase-1-실기기-통과-게이트-acceptance-criteria)

## 1. 실기기 로그 검증

`BAK` 147행 뒤에 `TXT` 41행을 이어 전수 집계했다. 시각이 이어지고 중복 레코드는 없다. 10열 `I` 119건 중 `early=1`은 **112프레임**(1탭 105, 2탭 7), `early=0`은 **7프레임**이다. 유효 탭 열의 합은 126이다. `BAK:137`의 `E,…,lost,119`는 192개 프로파일 링이 가득 차 저장하지 못한 **이벤트** 수다. 입력·저장·메모리 등 종류가 섞일 수 있어 유실 입력 수나 전체 실험의 연타 상한으로 사용할 수 없다. `W` 4건은 스케줄러 깨어남 집계이며 오류가 아니다. Run 4 두 파일에는 `B` 행이 남아 있지 않다. [Run 4 BAK](../bin/run4-logs/FITSOLO2_run4.BAK) · [Run 4 TXT](../bin/run4-logs/FITSOLO2_run4.TXT) · [로그 링과 출력](../source-perf/profile/Perf.mc#L41)

| 파일 | `B` | `I` | `S` | `L` | `M` | `W` | `E` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| BAK | 0 | 114 | 14 | 0 | 14 | 4 | 1 |
| TXT | 0 | 5 | 9 | 12 | 15 | 0 | 0 |

**충돌 0건 확인.** `CIQ_LOG_run4.YML`을 이전 `scratch/CIQ_LOG_run3.YML`과 `cmp`로 대조했다. 두 파일은 4,756B로 완전히 동일하고 SHA-256은 `014123b1208155fb443087a23fabae9aeceb037fbc0b7e05c548c514f43fdce3`이다. 전체 13건 중 서명 검사 10건, 워치독 3건이 모두 이전부터 있었다. 워치독 1건은 11월 18일 `FITLAB`, 나머지 2건은 12월 8일 `01:52:34Z`, `01:53:22Z`의 `FITSOLO2`로 W1E에 기록한 `Bytes.crc16` 스택 9개 주소와 일치한다. 가장 늦은 오류도 Run 2 신규 구간 부팅 `02:11:19Z`보다 이르다. [Run 4 CIQ 오류 로그](../bin/run4-logs/CIQ_LOG_run4.YML#L117) · [W1E 워치독 스택](briefs/BRIEF-W1E-WATCHDOG-AND-UPDOWN.md#실기기-ciq_logyml--fitsolo2pprgdebugxml-디코딩-스택-2회-연속-100-동일-재현)

### 입력과 그리기

Run 4 `I` 열은 `t,action,total,mem,vm,dc,taps,logic,early` 순이다. `early=1`은 첫 계측이 raw press 미리보기에서 시작했다는 뜻이다. `total`은 `Clocks.sync`·가드·정규화·매핑·스냅샷 **뒤** `Perf.inputBegin()`부터 앱 그리기 종료까지다. `t_logic`은 그 사이 입력 처리 구간의 합으로 물리 키 전달, `settle()`, 스냅샷, `requestUpdate()` 및 후속 확정 비용을 포함하지 않는다. `t_vm`은 `onUpdate` 진입부터 `prepareFrame` 끝까지, `t_dc`는 `setColor`, `clear`, `Wireframe.render`가 포함된 순수 그리기 구간이다. `잔여`는 행별 `total − logic − vm − dc`이며 갱신 요청과 콜백 대기, 병합된 두 계측 사이 간격 등을 포함한다. 마지막 액션 코드, 첫 `early`, 첫 시작만 저장하며 키 방향·phase·마지막 누름과 실제 픽셀 시각은 없다. [누름 콜백](../source/ui/InputAdapter.mc#L130) · [계측 시작](../source/app/Dispatcher.mc#L133) · [프레임 경계](../source/ui/MainView.mc#L12) · [Perf 저장 형식](../source-perf/profile/Perf.mc#L91)

값은 **중앙값 / p95 / 최대**, 단위는 ms다. p95는 `ceil(0.95n)`번째 표본이다. Run 2 중량 `<400ms`군은 단일 탭에 가까운 비교 지표로, 탭 수 미계측이다. Run 3 `dcMs`는 준비와 그리기를 합친 값이다. Run 3·4 원본과 Run 2 신규 구간을 각각 다시 집계했다. 두 Run의 수치는 동일 동작 스크립트로 대조한 결과가 아니다. [Run 2 지연 진단](12-CODEX-LATENCY-DIAG.md#1-실측의-범위와-137ms-대-270ms) · [Run 3 전수 집계](13-RUN3-SPEED-POSTMORTEM.md#1-로그-전수-집계)

| 실행·입력 | n | 시작→그리기 | `t_logic` | `t_vm` | `t_dc` | 프레임 합산 (Run 3) 또는 잔여 (Run 4) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Run 2 behavior 중량 `<400ms` | 52 | 320 / 339 / 372 | — | — | — | — |
| Run 2 behavior 단위 순환 `<400ms` | 12 | 268.5 / 271 / 271 | — | — | — | — |
| Run 2 연타 최장 (중량 / 단위) | — | 최대 2,062 / 1,517 | — | — | — | — |
| Run 3 숫자 1탭 (`1`, `2`) | 60 | 325 / 474 / 479 | — | — | — | 158 / 228 / 300 |
| Run 3 횟수·시간 1탭 | 23 | 203 / 211 / 235 | — | — | — | 150 / 152 / 153 |
| Run 3 중량 1탭 | 37 | 337 / 477 / 479 | — | — | — | 163 / 228 / 300 |
| Run 3 숫자 2탭 | 15 | 536 / 805 / 805 | — | — | — | 165 / 228 / 228 |
| Run 3 횟수·시간 2탭 | 3 | 300 / 308 / 308 | — | — | — | 150 / 152 / 152 |
| Run 3 숫자 4탭 (모두 중량) | 5 | 1,358 / 1,371 / 1,371 | — | — | — | 226 / 231 / 231 |
| Run 4 `early=1`, 1탭 전체 | 105 | 154 / 179 / 261 | 15 / 24 / 29 | 24 / 34 / 99 | 108 / 110 / 119 | 5 / 25 / 115 |
| Run 4 `early=1`, 숫자 1탭 | 97 | 154 / 179 / 261 | 15 / 24 / 29 | 24 / 34 / 34 | 108 / 111 / 119 | 5 / 25 / 115 |
| ↳ 횟수·시간 1탭 | 60 | 152 / 173 / 261 | 15 / 16 / 18 | 24 / 25 / 28 | 108 / 111 / 119 | 5 / 24 / 115 |
| ↳ 중량 1탭 | 37 | 162 / 179 / 180 | 22 / 26 / 29 | 28 / 34 / 34 | 106 / 109 / 111 | 5 / 25 / 26 |
| Run 4 `early=1`, 2탭 (모두 `1`) | 7 | 275 / 300 / 300 | 30 / 31 / 31 | 23 / 24 / 24 | 109 / 111 / 111 | 112 / 136 / 136 |
| Run 4 `early=0`, 1탭 전체 | 7 | 207 / 235 / 235 | 43 / 145 / 145 | 48 / 85 / 85 | 99 / 132 / 132 | 5 / 12 / 12 |

Run 4 숫자 1탭의 `total` 범위는 127–261ms, 2탭은 246–300ms다. 중량 중앙값은 Run 3의 337ms에서 162ms로 줄었다. Run 3은 behavior 기반이고, FITPROBE의 UP에서 raw press → 짧은 behavior에 142–148ms가 관측됐으므로 Run 4 raw 경로가 이 분류 대기를 앞지르는 효과는 표의 중앙값 차이에 더해 체감에 기여한다. 물리 누름 기준으로 시간을 두 번 더하거나 DOWN에 같은 값을 적용할 근거는 없다. 숫자 1탭의 행별 `t_logic + t_vm`은 중앙값 39ms, p95 54ms, 최솟값 37ms로 W2D의 `<15ms` 목표는 달성하지 못했다. [FITPROBE 버튼 비교](12-CODEX-LATENCY-DIAG.md#4-onkeypressed로-앞당길-수-있는-입력) · [W2D 목표](briefs/BRIEF-W2D-ALL-IN-ZERO-LAG.md)

연타에서 남은 비용은 두 부분으로 읽힌다. 횟수·시간 단일과 병합의 `t_dc` 중앙값은 **108 → 109ms**로 거의 같아, 한 프레임을 그리는 고정 비용이 크다. 반면 잔여는 **5 → 112ms**로 늘었다. `BAK:101`은 `300 = 31 + 24 + 110 + 135ms`이고, `BAK:120`은 1탭이어도 `261 = 14 + 24 + 108 + 115ms`다. 첫 입력에서 마지막 병합 프레임까지의 대기와 `requestUpdate()` 병합이 관측되지만, 직전 프레임이나 키 큐가 각각 몇 ms를 차지했는지와 패널 MIP 갱신·표시 시간은 분리할 수 없다. 108ms 근처를 패널 주기로 읽을 근거도 없다. 보존된 `I`와 `S`의 봉인+쓰기 구간은 겹침 0건이다. 프레임 병합을 유지하고, 렌더에서 이미 같은 색이 설정돼 있는 확정 분기의 중복 호출이나 항상 다시 대입되는 `header` 초기화처럼 표시 결과가 동일한 정리만 미세 최적화 후보로 둔다. 그 절감량은 미측정이며 받아들인 연타를 위해 별도 타이머나 그래픽 캐시를 넣을 근거는 없다. 같은 시나리오의 첫·마지막 raw press, `requestUpdate` 반환, `onUpdate` 진입과 고속 촬영의 픽셀 변화까지 맞추면 두 구간을 분리할 수 있다. [연타 원본](../bin/run4-logs/FITSOLO2_run4.BAK#L101) · [프레임 병합](../source/app/Dispatcher.mc#L315) · [프레임 필드 초기화](../source/ui/ViewModel.mc#L371)

### 저장과 메모리

`S`에서 봉인은 `sealImage()` 호출 구간이며 SHA-256 원시 연산, 정규화, 다이제스트와 태그 복사를 포함한다. 쓰기는 `Storage.setValue()` 호출 구간이다. `합계`는 행별 두 열의 합이다. 체크포인트, 저장 차례 대기, 완료 후 메모리 샘플과 이력 최종화 전체 시간은 이 열의 범위 밖이다. [봉인과 쓰기](../source/app/Persistence.mc#L99) · [세션 저장](../source/app/Persistence.mc#L126) · [해시 이미지](../source/core/SessionStore.mc#L609)

| 세션 A/B `S` | n | 봉인 최소 / 중앙값 / p95 / 최대 (ms) | 쓰기 최소 / 중앙값 / p95 / 최대 (ms) | 두 열 합 최소 / 중앙값 / p95 / 최대 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Run 2 CRC-16 1,232B | 21 | 247 / 248 / 251 / 261 | 32 / 49 / 53 / 214 | 280 / 297 / 314 / 461 |
| Run 3 SHA-256 1,240B | 23 | 11 / 12 / 12 / 13 | 46 / 50 / 315 / 318 | 57 / 62 / 326 / 329 |
| Run 4 SHA-256 1,240B | 16 | 11 / 12 / 12 / 12 | 51 / 53 / 315 / 315 | 63 / 64.5 / 326 / 326 |

Run 4에서 16건 중 15건의 세션 쓰기는 51–55ms다. `BAK:144`는 `315ms 쓰기 + 11ms 봉인`의 꼬리 표본이다. 세션 외 `S` 7건은 L2 6건과 L1 1건이며 봉인 0ms, 쓰기 38–44ms(중앙값 39ms)다. `TXT:4` 종료 선택의 프레임 끝에서 최종 빈 세션 `S`까지 2,797ms가 걸렸고, 사이에 최초 세션 인계 쓰기, L2 순차 Read/Modify/Write와 L1 재구축이 있다. 이는 종료 절차의 경과 시간이다. SHA-256은 유지하며 315ms 꼬리는 별도로 관찰한다. 링 유실로 운동 중 저장 횟수나 10연타당 1회 저장을 전수 검증할 수는 없다. [쓰기 꼬리](../bin/run4-logs/FITSOLO2_run4.BAK#L144) · [종료 로그](../bin/run4-logs/FITSOLO2_run4.TXT#L4) · [종료 저장 상태](../source/app/Persistence.mc#L266)

| 실행 | 실기기 최고 관측 `usedMemory` | `totalMemory` | 해당 최고값에서 여유 |
| --- | ---: | ---: | ---: |
| Run 2 | 96,120B (`TXT:20`) | 126,992B | 30,872B |
| Run 3 | 101,912B (`TXT:62`) | 126,992B | 25,080B |
| Run 4 | **108,616B** (`TXT:6` 최초, 태그 `3`) | **126,992B** (동일 기기 Run 2·3의 `B`) | **18,376B** (14.47%) |

Run 4 `BAK` 최고값은 107,928B다. Run 3 전체 최고값 대비 +6,704B다. Run 4의 `M` 29건은 모두 flush 뒤 표본이며 `I.mem`은 직전 표본을 재사용한다. 초기 로딩, `Storage` 직렬화 도중, `fit`이나 그래픽 할당 도중의 순간 피크를 보증하지 않는다. 런타임 목표 `<110 KB`는 보수적으로 **110,000B 미만**으로 적용한다. 관측값에서 경계까지 1,384B이며 엄격한 추가 상한은 1,383B다. [최고 표본](../bin/run4-logs/FITSOLO2_run4.TXT#L6) · [Run 3 메모리](13-RUN3-SPEED-POSTMORTEM.md#4-bufferedbitmap-메모리-안전-범위) · [샘플링 지점](../source/app/Dispatcher.mc#L373) · [Garmin System.Stats](https://developer.garmin.com/connect-iq/api-docs/Toybox/System/Stats.html)

## 2. 추천 결함 경로와 미리보기 교차 검토

1. `onKeyPressed(UP/DOWN)` → `Dispatcher.press()` → `Keymap.current()`에서 `PH_IN_SET`의 횟수 포커스를 `A_ADJ_REPS`로 매핑한다. `_snap()`은 현재 세트의 UID·플래그·수동 중량·횟수를 잡는다. `SessionCore.dispatch()` → `_adjReps()`가 `DualAnchor.derive()`의 현재값을 기준으로 ±1을 제한하고 `SE_VREPS` 및 `SF_MANUAL_REPS`에 바로 쓴다. `CM_USER | CM_PERSIST`는 확정까지 유예한다. [키 매핑](../source/ui/Keymap.mc#L45) · [스냅샷](../source/app/Dispatcher.mc#L159) · [횟수 조정](../source/core/SessionCore.mc#L323)
2. `MainView.onUpdate()` → `prepareFrame()` → `ViewModel.refresh()` → `_work()`가 이 버퍼를 바로 읽는다. `DualAnchor.derive()`에서 `SF_MANUAL_REPS`는 `pack(kg,vReps,HINT_NONE)`으로 반환해 자동/Epley 및 힌트 분기를 건너뛴다. Run 4는 그 `d`의 `reps`를 중앙값으로 쓰고 `((d >> 16) & 0x7FFF) | warm` 계열의 캐시 키와 `_line2(t,d,warm)`에도 썼다. 따라서 캐시 무효화와 잘못된 `N회 추천` 재포맷은 설계대로 수행되고 값의 출처가 잘못됐다. 화면은 `Wireframe`의 중앙 `value`와 하단 `line2`를 그린다. [draft 수동 우선순위](../source/core/DualAnchor.mc#L115) · [기록 화면 모델](../source/ui/ViewModel.mc#L367) · [하단 렌더](../source/ui/screens/Wireframe.mc#L110)
3. 보통 짧은 `UP/DOWN`은 behavior에서 `confirm()`으로 유예 효과만 한 번 반영한다. 뒤의 release는 확정된 값을 그대로 둔다. `BACK`은 포커스/단위 변경을 미리 보고 raw 짧은 release에서 확정한다. `HOLD UP`, `HOLD BACK`, behavior 없는 `UP/DOWN` release와 숨김은 스냅샷을 복원한 뒤 갱신한다. 정상 단독 홀드가 숫자를 되돌려도 Run 4의 입력 중 잘못된 추천 표시는 이미 나타난다. `START` 완료에는 `derive()`의 실제 기록값을 사용해야 한다. 수정본은 표시용 추천에서만 수동 횟수를 제외하며 수동 중량·오늘/이전 앵커·Epley·색을 유지한다. 추천 캐시는 대상/구조 변경 시 초기화하고 같은 대상은 `kg + mode`로 재사용한다. `recommend()`는 호출 중 플래그를 잠시 내렸다 복원하므로 후속 정리에서는 수동 횟수를 무시하는 순수 분기를 공유하는 방식도 검토할 수 있다. [behavior·release](../source/ui/InputAdapter.mc#L93) · [확정·원복](../source/app/Dispatcher.mc#L199) · [실제 기록 확정](../source/core/SessionCore.mc#L245) · [감사 중 들어온 추천 분리](../source/core/DualAnchor.mc#L148)

| 화면 | 소스에서 확인한 흐름 | 남은 실기기 검증 |
| --- | --- | --- |
| `SCR_PREP` | 중량 종목 UP/DOWN은 중량과 Epley 추천을 함께 미리 본다. 짧은 BACK은 3단 단위를 확정한다. 맨몸 UP/DOWN의 중앙값은 횟수이며 Run 4에서는 추천도 같은 수동값을 읽었다. 수정본의 추천은 맨몸 계획을 유지한다. | 정상 중량, 비균등 표와 맨몸에서 증감·클램프, HOLD UP 원복, BACK 단위 순환. |
| `SCR_WORK` | 횟수에서 바꾸는 것은 중앙 입력값이다. BACK으로 무게 포커스를 확정한 뒤 기구 최소 단위로 조정하면 추천만 현재 중량에서 재계산하고 이미 입력한 수동 횟수는 유지한다. 미설정 무게의 포커스 표시와 반대 키 중첩은 위 발견 사항에 해당한다. | `10 → 11 → 10`에서 추천 값과 색 유지, `40 → 42.5kg`에서 추천만 갱신, 메뉴·숨김 원복 후 실제 기록 검증. |
| `SCR_REST` | `H_CURSET`은 다음 세트, REST owner는 방금 끝낸 세트다. `RUNNING → OVERTIME → SLEEP`에서 대상과 키 매핑이 유지돼 0초 진동과 숫자·단위 원복이 서로 덮지 않는다. 종목 순서 변경은 대상/구조 캐시를 무효화한다. 맨몸의 추천 누출은 PREP와 동일하다. | 0초·15분 경계와 동시에 탭, 다음 종목 제목·도트·추천, 휴식 중 타이머 초 유지. |
| 웜업 W1 | Run 4 `_line2`의 웜업 분기도 수동 횟수를 `추천`으로 표시했다. 수정본은 웜업 처방으로 돌아간다. `derive()`와 `_complete()`에서 본세트 앵커 전파에서 웜업을 제외하며, W1 삽입과 취소가 구조를 갱신한다. | W1 추가 → 횟수 수정·홀드 원복 → 완료/취소 → 본세트 중량·목표 및 이력 확인. |
| 시간 운동 | `TIMED_PREP` 및 다음 대상이 시간 종목인 휴식은 목표 초를 바꾼다. `TIMED_RUNNING`에서는 일반 UP/DOWN 매핑이 없고, `PAUSED/DONE`에서는 별도 `H_TCORR`를 ±5초 수정·원복한다. 기록은 경과+보정, 하단 목표는 `derive()`의 목표 초이며 운동 추천 줄은 표시되지 않는다. 0초 직전·직후에는 `normalize()`가 키 매핑보다 먼저 진행되므로 완료 프레임이 나오기 전에 raw UP이 보정으로 매핑될 수 있다. | 0초 전후 raw press 판정과 첫 완료 프레임 순서, PAUSED/DONE 보정 ↔ HOLD UP/숨김, DOWN 음악 화면에서 복귀. |

이어하기 게이트는 파괴적 선택지가 있으므로 `U_GATE_MOVE`를 미리보기에서 제외한다. 대기 중 저장은 `S_FLUSH`가 미확정 버퍼를 기다리며, hide는 원복을 먼저 한다. DOWN의 behavior와 release가 모두 오지 않는 경우에는 flush·다음 입력·hide에서 정리하므로 타이머가 완전히 꺼진 화면의 펌웨어 콜백 순서도 검증에 포함한다. Run 4는 방향·키 세대·phase를 남기지 않아 이 교차 동작의 합격 증거가 되지 않는다. 기존 `InputKeymapTest`는 단독 원복·게이트·hide·병합을 다루고, 감사 중 추가된 `workRepsKeepRecommendation`은 실제 ViewModel 수치·힌트·웜업과 `Dispatcher.press/rollback`을 확인한다. 별도 작업에서 생성된 suite A 결과에는 신규 테스트 포함 23건 통과, 실패·오류 각 0건이 기록됐다. 이 테스트는 `Dispatcher`와 화면 모델을 직접 실행하므로 raw behavior/release의 순서와 실제 픽셀은 실기기 검증이 필요하다. [게이트 제외](../source/app/Dispatcher.mc#L156) · [flush 대기](../source/app/Dispatcher.mc#L349) · [시간 상태 매핑](../source/ui/Keymap.mc#L56) · [신규 회귀 테스트](../test/SessionCoreTest.mc#L417) · [기존 suite A 실행 결과](../bin/test/runner-1.log#L90)

## 3. Track 2B 시각 디자인 예산

**FR55 숫자 갱신 프레임은 `t_dc` p95 ≤110ms, 목표 ≤100ms.** 동일 세트·같은 화면에서 PREP/WORK/REST 각각 최소 30 고립 탭과 10회 연타 버스트를 비교한다. 긴 이름, 최대 세트 도트, 색 반전, 휴식 호, 고심박 배지가 실제로 켜진 경우를 포함한다. 앱 기준 숫자 1탭 p95 **179ms**, 행별 2탭 p95 **300ms**를 회귀 비교선으로 삼고 양쪽 키의 최종 상태·표시도 대조한다. 카운트는 설계 상한이고 시간은 실기기 합격 기준이다. Run 4 숫자 화면은 단일 `clear` 뒤 텍스트 최대 7회(PREP/REST) 또는 8회(WORK), 세트마다 사각형과 별도의 3단 표시, REST 호를 그린다. 최대 20세트가 들어오면 그리기 호출이 늘어나는 구조부터 제한한다. [운동 렌더러](../source/ui/screens/Wireframe.mc#L29) · [본세트 상한](../source/core/Ids.mc)

| 프레임 종류 | `Dc` 전체 호출 상한 (`setColor` 등 포함) | 픽셀 그리기 상한 (`clear` 포함) | 텍스트 / 직사각형 채움 / 호·원 |
| --- | ---: | ---: | --- |
| PREP·WORK·REST·시간 운동 | **24** | **16** | `drawText` **7**, `fillRectangle` **3**, `drawArc/drawCircle` 합 **1** |
| HOME·목록·오버레이·요약 | **18** | **11** | `drawText` **6**, `fillRectangle` **2**, 호·원 **0** |

모든 프레임에서 `clear`는 1회, 전면 채움은 추가 0회다. 텍스트 예산에는 단위·경고·고심박 배지를 포함한다. 상한이 겹치면 총량을 적용한다. 세트 수가 많으면 도트 대신 동일 정보를 담은 짧은 진행 표기를 사용한다. 타이머 0/1Hz 정책을 유지하고 타이머 표시와 고심박 변화가 함께 오면 한 프레임에 합친다. 동기 리소스 로드·문자열 폭 측정·말줄임은 입력과 드로우 밖에서 처리한다. [Rerender 정책](04-FR55-PERFORMANCE-POSTMORTEM.md#원칙-2-event-driven-rendering--smart-timer-필요할-때만-깨고-필요할-때만-그린다) · [현재 글자 맞춤](../source/ui/TextCache.mc#L28)

**한글은 `FONT_XTINY` 기본, `FONT_TINY`는 짧은 헤더 또는 선택 목록 한 줄까지.** FR55 `apac_kor` SDK 프로필은 두 폰트를 나눔고딕 Bold 16B/18B로 각각 매핑한다. 한 프레임 `TINY` 한글 최대 1회, 나머지 한글은 `XTINY` 최대 4회, 큰 숫자는 `FONT_NUMBER_MEDIUM` 1회로 설계한다. 한글 `FONT_SMALL` 이상과 특수 글리프를 핫 화면 기본 디자인에 넣지 않는다. 숫자 단위도 한글이면 글리프 예산에 센다. 긴 이름과 감량·보조 증가 문구는 글자 수 추정 대신 해당 폰트의 실측 폭을 사용해 준비하고, 원형 화면에서 글자 상·하단 중 더 좁은 현의 좌우 각 8px를 비워 배치한다. `TextCache.width(34)` 허용 폭 138px는 y=34 상단 기준이며, 최종 폭은 하단까지 확인한다. `99회`, `300kg`, `60:00`, `+15:00+`와 가장 긴 한글·미설정 문자열을 실제 kor 기기에서 확인한다. `▼/↕/▶` 등은 글리프가 확인된 경우에만 쓰고 그리기 한도 안에서 짧은 글자나 기하 표기로 대체한다. 현재 로그는 한글·원호·큰 숫자의 개별 시간이나 SPI 글리프 읽기 비용을 측정하지 않았다. [대상 폰트·화면 사양](08-V2-ARCHITECTURE.md#0-3-이번-설계에서-직접-검증한-플랫폼-사실) · [원형 폭 구현](../source/ui/TextCache.mc#L15) · [Garmin Dc](https://developer.garmin.com/connect-iq/api-docs/Toybox/Graphics/Dc.html)

**상주 `BufferedBitmap`은 기본 경로에서 금지한다.** FR55 대상 API 3.4.2에서 적용할 계산은 앱 힙 기준이다. 아래 4bpp 크기는 `ceil(w × 4 / 8) × h`의 픽셀 하한이며 객체·팔레트·정렬·임시 스택은 더해진다. 전면 또는 띠 여러 개의 캐시는 예산에 포함하지 않는다. [Garmin BufferedBitmap](https://developer.garmin.com/connect-iq/api-docs/Toybox/Graphics/BufferedBitmap.html#initialize-instance_function) · [Garmin 그래픽 메모리](https://developer.garmin.com/connect-iq/articles/core-topics/Graphics.html#graphics-pool)

| 4bpp 후보 | 픽셀 | Run 4 피크에 더한 하한 | 판정 |
| --- | ---: | ---: | --- |
| 전면 208×208 | 21,632B | 130,248B | 런타임 한도 초과 |
| 띠 208×48 | 4,992B | 113,608B | 110,000B 목표 초과 |
| 띠 160×24 | 1,920B | 110,536B | 110,000B 목표 초과 |
| 띠 128×16 한 개 | 1,024B | 109,640B | 엄격 목표까지 359B만 추가 허용. Run 4 기준 출시 금지 |

2bpp 160×24도 픽셀만 960B여서 기타 동시 피크를 합칠 여유가 423B다. 컴팩션 이후 한 줄짜리 실험을 하려면 기본 통합 빌드 실기기 피크 **≤107,750B**, 띠 하나의 할당·재생성 구간 추가 사용량 **≤1,250B**, 결과 **≤109,000B** 및 동일 기기에서 `t_dc` 개선을 모두 확인한다. 할당은 전환 작업에서 1회, 캐시 미스·할당 실패 시 직접 렌더를 유지한다. `setClip()`이나 이전 프레임 픽셀 보존에 의존하지 않는다. FR55에서 매 업데이트에 기존 픽셀이 지워지는 공개 재현도 있다. [Run 3 계산 근거](13-RUN3-SPEED-POSTMORTEM.md#4-bufferedbitmap-메모리-안전-범위) · [FR55 프레임 보존 재현](https://forums.garmin.com/developer/connect-iq/i/bug-reports/bug-some-newer-devices-clear-the-screen-on-every-view-update-simulator-behaves-differently)

## 4. Track 2A 바이트코드와 런타임 메모리 예산

빌드 로그의 **Foreground Code + Data**가 브리프의 수치다. 파일 길이와 `usedMemory`는 각각 다른 지표다. 빌드 타깃의 131,072B와 실기기 `totalMemory` 126,992B에는 4,080B 차이가 있다. `test-b`는 증분 8,500B만 더해도 원래 122,403B에서 **130,903B**가 된다. 회귀 테스트를 빼는 대신 타깃을 기능별로 더 나누고 fixture를 공유한다. 기존 canary(의도된 실패) 검증도 유지한다. [빌드 스크립트](../tools/build.sh) · [test-b 분할](../test-b.jungle)

| 타깃 | Run 4 Code / Data / 합계 | 131,072B까지 여유 | 해당 `.prg` 파일 길이 | 감사 중 보인 후속 Foreground 합계 |
| --- | ---: | ---: | ---: | ---: |
| release | 74,429 / 8,126 / **82,555B** | 48,517B | 91,276B | 82,712B |
| profile | 77,299 / 8,336 / **85,635B** | 45,437B | 94,348B | 85,792B |
| test-b | 104,178 / 18,225 / **122,403B** | 8,669B | 308,588B | 122,573B |

후속 빌드 수치는 감사 도중 갱신된 로그에서 읽었다. Run 4 당시 수치는 그 전에 읽은 아티팩트와 브리프에 일치한다. W2E 추천 수정이 실기기 피크를 얼마나 바꾸는지는 아직 계측되지 않았다. [release 빌드 로그](../bin/release/build.log) · [profile 빌드 로그](../bin/profile/build.log) · [test-b 빌드 로그](../bin/test-b/build.log)

**선행 게이트.** 같은 FR55에서 Phase 1 `profile` 최고 관측값을 **≤98,000B**로 낮춘 후 모듈을 올린다. Run 4 대비 **10,616B**를 줄여야 한다. 초기 compaction 목표는 `profile` foreground **≤79,635B**(−6,000B 이상), 추가 힙·스택 동시 사용량 절감 약 **4,600B 이상**이다. 실제 최종 판정은 합산 추정치 대신 기기 수치로 한다. Phase 2의 계획 증가량은 foreground **≤8,500B**, 추가 동시 런타임 사용 **≤2,500B**다. 모든 증분을 동시에 더한 보수적 배정이 **109,000B**이고, 출시 게이트는 **110,000B 미만**이다. 원 설계의 코드 증가 추정 10.5KB만으로 이미 새 배정치를 넘으므로 모듈 단위 `-O 3z` 증분을 PR마다 재고 각 기능의 전체 구현을 합친 빌드로 다시 검증한다. [기존 모듈 추정](08-V2-ARCHITECTURE.md#1-6-phase-1--2--3-모듈-격리-전략) · [기존 코드·힙 예산 감사](09-V2-ARCH-REVIEW.md)

### 우선 compaction 대상

아래 크기는 Run 4 `release` 디버그 XML의 함수 PC 범위 합계다. 링크·공통 코드·데이터를 포함한 정확한 모듈 크기나 실현된 절감량은 아니다. 표의 절감치는 순서대로 검증할 목표다. [release 디버그 맵](../bin/release/FITSOLO2.prg.debug.xml)

| 우선순위 | 코드와 변경 범위 | 수치 및 보존 조건 |
| --- | --- | --- |
| 1. 화면 준비·메뉴·렌더 공용화 | `ViewModel` 7,270B(`_work` 2,232B), `Wireframe` 2,448B(`_work` 1,692B), `UiState` 3,769B. `_bigKg`/`_bigReps`와 `aux`에 중복된 문자열, 목록·훈련 모델 초기화 및 화면별 상태를 공용화한다. `TextCache`는 24칸 범용 LRU를 화면별 8칸 수준으로 줄이고 폭/높이/폰트 키를 패킹한다. | foreground **2,000B** 절감 목표. 6개 24→8 슬롯이면 약 **480B**의 슬롯 용량과 오래 묶인 문자열 참조를 줄인다(설계 단가 5B/슬롯). 긴 이름/스크롤의 캐시 적중을 재측정하고 핫 프레임의 폭 계산·도메인 재계산을 늘리지 않는다. [UI 캐시](../source/ui/ViewModel.mc#L45) · [TextCache](../source/ui/TextCache.mc#L5) |
| 2. 저장·프리로드·이력의 콜드 코드 | `SessionStore` 9,299B(`_bounds` 1,936B), `Preloader` 4,739B(`bootStep` 1,949B), `Persistence` 3,840B, `HistoryCodec` 3,302B. A/B 후보 검증·세대 선택의 공통 부분, 부팅 단계의 중복 라우팅, L2 순회와 중복 검증을 통합한다. `Bytes._crcTbl`과 검증 `seen`을 패킹하기 전에 SHA 경로와 이전 형식의 실행시간을 분리 측정한다. | foreground **2,200B** 절감 목표. 256개 CRC Number 슬롯을 512B 테이블로 바꿀 때 약 **768B** 슬롯 절감 후보, 61B+256B 검증 표를 8B+32B로 줄이면 데이터 **277B**. `L2` old/new 최대 467B씩 + 독립 rec 최대 155B 중 새 출력에 직접 써 중간 **155B** 절감 후보. 기존 zero-copy SHA-256, 스키마 2, 미래 버전 잠금, 전원 차단·부분 종료 복구와 정상 L2 3회 이력을 보존한다. [검증 배열](../source/core/SessionStore.mc#L745) · [CRC 표](../source/core/Bytes.mc#L39) · [L2 upsert](../source/core/HistoryCodec.mc#L170) |
| 3. 코어와 옵티마이저 입력 정리 | `SessionCore` 11,223B(`dispatch` 1,347B), `DualAnchor` 2,359B, `WeightModel` 2,860B, `Planner` 1,637B. 추천 분기와 기존 Planner 스텁을 공유하며 Cold/ Warm 중복 분기 및 순회만 먼저 줄인다. `WeightModel`의 ≤32개 Number 배열은 패킹 또는 기존 카탈로그 u16 영역 참조와 비교한다. `Persistence.fake*`, `Scheduler.onTestSlot`·카운터, `TextCache.calls` 등 테스트 포트를 테스트 빌드로 격리해 링크 후 체감 비용과 크기를 확인한다. | foreground **1,800B** 절감 목표. u16에 담기는 32개 격자는 Number 슬롯 약 160B 대신 64B이므로 최대 약 **96B** 후보. 모든 인라인 대신 호출 공유가 빠르다고 가정하지 않는다. 중량 양방향 전파·수동 우선·웜업 격리·핫 입력 I/O 0회를 유지한다. [중량표 캐시](../source/core/WeightModel.mc#L16) · [Planner 스텁](../source/core/Planner.mc#L9) · [테스트 I/O 경로](../source/app/Persistence.mc#L99) |
| 4. 프로파일 버퍼와 상주 리소스 | `Perf` 192×19B = 3,648B. 장시간 시험은 짧은 분할 캡처로, 연속 입력은 96×19B 링과 액션·탭·타임라인 집계로 측정한다. 양쪽 모두 I/O는 hide/stop에서만 수행한다. `Preloader`는 커진 시드 Base64 문자열과 디코딩 결과가 더 오래 겹치지 않게 단계별 수명을 제한한다. `Catalog._names`는 활성 세션+선택 중인 그룹만 참조한다. 다음 대상·대체 후보는 메뉴 진입 전 작업에서 준비한다. | 링 96개는 원시 **1,824B** 절감이며 96개 초과 입력은 분할 시행하거나 집계와 유실 수를 사용한다. 60개 이름 전부 상주를 피하고, 16 활성 슬롯 + 최대 15개 한 그룹이면 최대 29개 문자열 참조 용량을 절약한다. 현재 `histBin`은 Base64 1,496B와 디코딩 1,120B로 동시 하한 **2,616B**. 배정 압력은 해당 피크에서 재고, 링·CRC·이력·이름의 절감치가 다른 순간에 발생할 수 있으므로 단순 합으로 4,600B를 확정하지 않는다. [프로파일 링](../source-perf/profile/Perf.mc#L14) · [시드와 그룹 로드](../source/app/Preloader.mc#L54) · [카탈로그 이름](../source/core/Catalog.mc#L169) |

### Phase 2 기능별 최대 증가량

| 기능 | foreground 증가 상한 | 추가 런타임 작업 메모리 상한 | 구현 경계 |
| --- | ---: | ---: | --- |
| `Progression.mc` | **1,400B** | **128B** | `Planner`의 계획 결정 분기를 교체하고 L2를 한 종목씩 읽어 수치와 이유 코드만 반환한다. 실행 중 히스토리 배열이나 전략 객체는 상주시키지 않는다. [추천 정책](03-RECOMMENDATION-POLICY.md) · [Planner](../source/core/Planner.mc#L28) |
| 50–60종 카탈로그·대체·부위별 2단 추가 | **3,200B** | **1,180B** | 종목당 20B 레코드에 이미 대체 ID 4칸이 있다. 21→50/60의 원시 레코드+L1 증분은 각각 **841/1,131B**(`Δn × (20+9)`). 이름, 그룹 UI 및 작업 임시값을 더하면 상한이 빠듯하므로 기록마다 반복되는 메타를 장비 프리셋으로 생성하고 활동 중 상주 이름을 제한한다. 실제가 초과하면 그룹·역인덱스·L1 표현을 재계측해 확보한다. 편집은 16 슬롯/60세트의 기존 버퍼를 제자리에서 수정한다. [카탈로그 형식](../source/core/Catalog.mc#L1) · [L1 형식](../source/core/HistoryCodec.mc#L30) |
| `.FIT` LAP 및 고심박 배지 | **1,900B** | **1,500B** | 현재 `ex_id u16`이면 초를 잃지 않는 **7B** LAP(`u16 + u8 + u16 + u16`). 6B는 안정 ID 0–254를 `u8`로 내리는 버전 명시 계약을 채택할 때 가능하다. 단위는 종목 ID/계약으로 복원하며 예약값을 보호한다. 다음 세트 진입 또는 명시 저장으로 Undo가 닫힐 때 한 건을 내보내고 필드 핸들을 재사용한다. HR은 활성 상태에 한해 기존 틱에서 히스테리시스로 확인하고 배지 변경만 렌더한다. [FIT·Undo 결정](09-V2-ARCH-REVIEW.md#p0-6-sdk-의사코드와-fit-계약의-나중-변경-비용을-제거) · [Phase 1 경계](10-V2-PHASE1-CONTRACT.md) |
| 인터벌 러닝·인클라인 워킹 | **2,000B** | **300B** | 두 모드가 공통 타이머·화면·기록 어댑터를 쓰도록 하고 상태를 정수로 유지한다. 근력의 대체 목록과 세션별 작업 버퍼를 심박/유산소 상태와 동시에 유지할 필요가 없을 때 해제하고 기존 틱을 공유한다. [유산소 요구사항](06-V2-PRODUCT-DIRECTION.md#5-4-장기-근력-데이터-추출-파이프-fit-파일--phase-2-모듈) |
| 통합 | **8,500B** | **2,500B 동시 피크** | 기능별 메모리 상한 합은 3,108B다. 최소 608B의 재사용·수명 분리를 실측해 입증하거나 각 기능을 더 줄인다. 특히 근력 FIT+HR은 카탈로그 편집·저장과 겹칠 수 있다. |

검증 빌드는 사이즈 경고 전에 분리한다. 기존 test-b 코드에서 `DualAnchorTest` 약 9,019B, `PersistenceCodecTest` 7,858B, `InputKeymapTest` 7,062B부터 분할 후보로 삼으면 회귀 범위를 유지하면서 새 테스트에 공간을 낼 수 있다. **각 테스트 foreground ≤125,000B**를 운영 상한으로 둔다. FR55에서 처음 부팅/마이그레이션, A·B 검증과 60종 로딩, 16 슬롯·60세트 PREP/WORK/REST, 그룹 2단 편집, 최대 L2 read-modify-write, Undo 경계의 FIT/HR, 두 유산소 모드, 숨김·재개·종료를 계측한다. 각 단계 앞뒤뿐 아니라 해시·스토리지·리소스 변환의 중간 할당 지점도 샘플링한다. `release`는 동일 기기·동일 입력에서 영상과 최종 기록으로, `profile`은 타이밍과 메모리로 비교한다. FIT 디코더에서 운동 ID·세트 번호·중량·횟수/초를 세션과 대조한다. [빌드·테스트 범위](05-BUILD-AND-ENV.md) · [FIT 검증 게이트](08-V2-ARCHITECTURE.md#5-9-phase-2-fit-6b-lap-모듈-격리-설계)

## 검토 범위

Run 4 원본 세 파일, 이전 Run 2·3 원본과 부검, 작업 트리의 W2D 입력·엔진·렌더·저장 코드 및 기존 테스트를 읽었다. 저장소 커밋에는 W2D 소스가 없어 출하 전후 Git diff를 재구성할 수 없었다. Run 3 부검, 최초 소스 읽기 및 남아 있던 Run 4 빌드 통계·디버그 맵으로 범위를 맞췄다. 도중에 나타난 추천 수정과 다른 작업이 생성한 후속 빌드·테스트 로그도 읽었다. 이 감사는 Markdown 보고서만 추가했으며 재빌드, 시뮬레이터, 워치 설치·조작은 수행하지 않았다. 차기 사인오프의 주요 공백은 수정본의 실기기 회귀, 유실 없는 입력 분포와 패널 시각, Phase 2 최악 동시 피크다. [감사 범위](briefs/W2E-CODEX-RUN4-AUDIT.md)
