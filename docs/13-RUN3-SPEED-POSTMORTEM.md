# 13. FR55 run3 속도 부검

## 우선 확인한 병목과 조치

- **[P1] 프레임 준비와 그리기를 분리 계측한다.** 중량·횟수 단일 입력 60건에서 앱 액션 → 프레임 종료 중앙값은 **325ms**, `onUpdate()` 내부 중앙값은 **158ms**다. 기존 CSV의 `dcMs`는 `prepareFrame()` 진입부터 재므로 ViewModel과 그리기를 합친 값이다. `TXT` 마지막 줄의 **234ms**는 요약에서 홈으로 돌아가는 프레임의 합산값이다. 이 수치만으로 한글 글리프나 ViewModel에 시간을 배정할 수 없다. [`Dispatcher.mc:145`](../source/app/Dispatcher.mc#L145) · [`MainView.mc:11`](../source/ui/MainView.mc#L11) · [`Perf.mc:72`](../source-perf/profile/Perf.mc#L72)
- **[P1] 숫자 액션이 들어온 뒤의 프레임 대기와 눌림 후 액션까지의 대기를 각각 줄인다.** 중량 4탭 병합 5건은 마지막 프레임에 **162–231ms**, 그 프레임에 진입하기 전까지 **759–1,140ms**를 썼다. run3의 `I`는 물리 눌림과 raw 콜백을 기록하지 않는다. 현재 UP/DOWN 액션은 `onPreviousPage()`/`onNextPage()`에서 시작하고, 실제 UP의 누름 → 짧은 동작 콜백에는 기존 FITPROBE에서 142–148ms가 관찰됐다. DOWN의 해당 시간은 실측이 필요하다. [`InputAdapter.mc:89`](../source/ui/InputAdapter.mc#L89) · [FITPROBE 관측](12-CODEX-LATENCY-DIAG.md#4-onkeypressed로-앞당길-수-있는-입력)
- **[P1] 눌림 즉시 표시하되, 짧은 입력으로 판정할 때 저장 상태를 확정한다.** 기존 `Dispatcher.key()`로 먼저 값을 바꾸면 `H_LASTMUT`, 저장 예약과 다른 입력의 판단 기준까지 달라진다. 세트 필드 5B나 UI 플래그 1B를 되돌려도 이 부수효과는 남는다. `HOLD UP`/`HOLD BACK`은 표시용 미리보기를 지운 뒤 본래 동작을 한 번만 발화시키는 편이 안전하다. [`Dispatcher.mc:66`](../source/app/Dispatcher.mc#L66) · [`Dispatcher.mc:95`](../source/app/Dispatcher.mc#L95) · [`UiState.mc:235`](../source/ui/UiState.mc#L235)
- **[P2] SHA-256을 유지하고 비트맵은 작은 띠 한 개부터 실측한다.** SHA-256 봉인은 11–13ms이고, 쓰기 자체는 통상 46–55ms에 315/318ms 표본이 따로 있다. MD5 실측은 없다. 회전본과 현재 파일의 실기기 메모리 최고 관측값은 **101,912 / 126,992B**로, 115,000B 목표까지 거리는 **13,088B**다. 4bpp 전면 비트맵은 픽셀만 **21,632B**다. [`Persistence.mc:96`](../source/app/Persistence.mc#L96) · [W2D 브리프](briefs/BRIEF-W2D-ALL-IN-ZERO-LAG.md)

## 1. 로그 전수 집계

`FITSOLO2_run3.BAK` 201줄 뒤에 `FITSOLO2_run3.TXT` 130줄을 이어서 읽었다. 아래 `BAK:행`, `TXT:행`은 브리프에 지정된 원본 파일의 줄 번호다. `BAK:63`과 `TXT:64`의 `B`가 부팅 경계이며 두 줄 모두 `totalMemory=126992`다. 회전은 부팅과 별개다. `BAK:63`부터 시작한 실행은 `TXT:63`까지 이어진다. `BAK:1–62`는 부팅 줄이 잘린 이전 구간으로, 5열 `I`와 1,232B 세션 저장이 있는 구형 계측이다. 부팅행에 빌드 식별자가 없어, 7열 `I`의 정의는 현 작업 트리의 출력 형식과 호출 경로로 대조했다. [`Perf.mc:47`](../source-perf/profile/Perf.mc#L47) · [`Perf.mc:117`](../source-perf/profile/Perf.mc#L117) · [원본 위치](briefs/BRIEF-W2D-ALL-IN-ZERO-LAG.md)

| 파일 | 전체 | `B` | `I` 5열 | `I` 7열 | `S` | `L` | `M` | `W` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| BAK | 201 | 1 | 42 | 70 | 19 | 40 | 27 | 2 |
| TXT | 130 | 1 | 0 | 52 | 21 | 25 | 28 | 3 |
| 합계 | 331 | 2 | 42 | 122 | 40 | 65 | 55 | 5 |

7열의 형식은 `I,frameEnd 시각,action,total_ms,최근 메모리 표본,dcMs,taps`다. `total_ms`는 첫 대기 액션의 `Perf.inputBegin()`부터 프레임 종료까지다. `action`은 마지막으로 기록한 매핑 결과이며 `taps`는 화면 변화가 없어 취소된 액션을 뺀 병합 카운터다. 방향, 버튼별 시각, 병합된 액션의 순서는 CSV에 없다. `action=1`은 횟수 또는 시간 조정, `2`는 중량 조정이다. 5열 `I` 42건의 `total_ms`는 중앙값 319ms, p95 690ms, 최대 1,517ms이며 프레임·탭 통계에서 제외했다. 아래 값의 순서는 **최소 / 중앙값 / p95 / 최대**이고, p95는 정렬 후 `ceil(0.95 × n)`번째다. 차이는 각 행에서 먼저 계산했다. [`Perf.mc:53`](../source-perf/profile/Perf.mc#L53) · [`Dispatcher.mc:74`](../source/app/Dispatcher.mc#L74) · [`Ids.mc:83`](../source/core/Ids.mc#L83)

| 7열 `I` 표본 | 건수 | `total_ms` | `dcMs` (프레임 내부 전체) | `total_ms − dcMs` (첫 계측 → 프레임 진입) |
| --- | ---: | --- | --- | --- |
| BAK 전체 | 70 | 148 / 326 / 718 / 958 | 62 / 162 / 218 / 300 | 17 / 167.5 / 555 / 796 |
| TXT 전체 | 52 | 140 / 260.5 / 1,358 / 1,371 | 74 / 221.5 / 242 / 276 | 17 / 91.5 / 1,130 / 1,140 |
| 두 파일 전체 | 122 | 140 / 273 / 958 / 1,371 | 62 / 163 / 240 / 300 | 17 / 113.5 / 777 / 1,140 |
| 숫자 조정 전체 (`1`/`2`) | 85 | 200 / 336 / 1,014 / 1,371 | 148 / 162 / 228 / 300 | 51 / 173 / 796 / 1,140 |
| 숫자 조정 1탭 | 60 | 200 / 325 / 474 / 479 | 148 / 158 / 228 / 300 | 51 / 162.5 / 248 / 251 |
| ↳ 횟수·시간 (`1`) | 23 | 200 / 203 / 211 / 235 | 148 / 150 / 152 / 153 | 51 / 52 / 60 / 84 |
| ↳ 중량 (`2`) | 37 | 243 / 337 / 477 / 479 | 151 / 163 / 228 / 300 | 90 / 173 / 249 / 251 |
| 숫자 조정 2탭 | 15 | 272 / 536 / 805 / 805 | 149 / 165 / 228 / 228 | 120 / 371 / 580 / 580 |
| 숫자 조정 3탭 | 5 | 718 / 1,005 / 1,025 / 1,025 | 163 / 228 / 228 / 228 | 555 / 777 / 797 / 797 |
| 숫자 조정 4탭 | 5 | 923 / 1,358 / 1,371 / 1,371 | 162 / 226 / 231 / 231 | 759 / 1,130 / 1,140 / 1,140 |
| 나머지 액션 (모두 1탭) | 37 | 140 / 210 / 410 / 432 | 62 / 179 / 276 / 276 | 17 / 30 / 170 / 173 |

전체 122개 프레임의 병합 수 분포는 1/2/3/4탭에 각각 97/15/5/5건이다. 숫자 외 37건 중 UP/DOWN 목록 이동으로 매핑되는 `U_MOVE(131)` 11건과 `U_GATE_MOVE(139)` 1건은 단일 탭이며, 두 액션을 숫자 조정과 합치면 97건이다. 홈 이동 `U_HOME_MOVE(138)` 표본은 없다. 나머지 25건은 `A_ENTER_SET` 2, `A_COMPLETE_SET` 1, `A_START_SESSION` 1, `A_RESUME_SESSION` 1, `A_GO_HOME` 1, `U_MENU` 4, `U_BACK` 4, `U_SELECT` 3, `U_FIELD` 4, `U_STEP` 4다. 저장·종료 등 다른 화면을 거친 두 로그의 전체 중앙값 차이는 동일 화면·동일 키의 A/B 비교에 쓸 수 없다. [`Keymap.mc:17`](../source/ui/Keymap.mc#L17) · [`UiState.mc:11`](../source/ui/UiState.mc#L11)

## 2. `prepareFrame`과 실제 `Dc` 구간

`MainView.onUpdate()`의 첫 호출인 `Dispatcher.prepareFrame()`에서 `drawAt`을 먼저 찍는다. 이어 `_dirty` 회수, 현재 phase 조회, `ViewModel.refresh()`가 실행되고, `MainView`로 돌아와 `dc.setColor()`와 `dc.clear()`, `Wireframe.render()`, `Dispatcher.frameDrawn()`을 거친 뒤 `Perf.frameEnd()`에서 시각을 읽는다. 브리프에서 묻는 `Perf.drawBegin()`의 경계에 해당하는 시각은 현재 코드에서 이 `drawAt`이다. `dcMs`는 이 구간의 합이며 패널에서 새 숫자가 실제로 보이는 시점은 콜백 종료 이후에 별도로 재야 한다. `total_ms − dcMs`에는 계측 시작 이후의 액션 처리, 화면 요청 및 스케줄링과 병합 대기가 섞여 있다. `Clocks.sync()`, 정규화와 `Keymap.current()` 등 `Perf.inputBegin()` 앞에서 이미 실행된 일도 별도다. [`MainView.mc:11`](../source/ui/MainView.mc#L11) · [`Dispatcher.mc:66`](../source/app/Dispatcher.mc#L66) · [`Dispatcher.mc:145`](../source/app/Dispatcher.mc#L145) · [`Perf.mc:72`](../source-perf/profile/Perf.mc#L72)

| 원본 | `total_ms = 진입 전 + 프레임 내부` | 확인한 내용 |
| --- | --- | --- |
| `TXT:130`, `action=70`, 1탭 | `251 = 17 + 234ms` | `A_GO_HOME`으로 요약에서 홈 복귀. 홈에서 목록·미리보기의 폭 맞춤과 전체 그리기가 한 표본에 함께 들어간다. |
| `TXT:52`, `action=131`, 1탭 | `258 = 24 + 234ms` | 같은 234ms라도 이 행은 오버레이 이동이다. |
| `BAK:135`, `action=2`, 1탭 | `473 = 173 + 300ms` | 프레임 내부 최댓값도 중량 단일 조정에서 발생했다. 내부 단계 비율은 미계측이다. |
| `TXT:30`, `action=2`, 1탭 | `465 = 237 + 228ms` | 느린 단일 탭에도 진입 전·후 비용이 모두 크다. |
| `TXT:48`, `action=2`, 4탭 | `1,371 = 1,140 + 231ms` | 전체 최댓값의 83%는 마지막 프레임 진입 전이다. 중간 세 탭이 사용자에게 언제 보였는지는 기록되지 않는다. |

운동 화면이 같은 phase와 대상 세트를 유지하는 동안 `_title`·`_refLine`·세트 도트 모델을 재사용한다. 이때 종목명 `fit()`을 건너뛰지만 `draft()` → `DualAnchor.derive()`, 숫자·단위·추천 문구 포맷은 반복한다. 홈과 목록 화면은 `TextCache.fit()`을 다시 호출하고, 캐시 미스에서 `Graphics.fitTextToArea()`까지 수행한다. 반면 `Wireframe`은 값만 바뀌어도 매 프레임 화면을 지운 뒤 헤더·종목명·직전 기록·추천·숫자와 상태에 따라 원호·도트를 다시 그린다. 한글 래스터화와 글리프 접근, 큰 숫자·원호는 각각 비교할 후보이며, run3에서 한글 폰트 SPI 읽기 비용을 입증하는 표본은 없다. [`ViewModel.mc:89`](../source/ui/ViewModel.mc#L89) · [`ViewModel.mc:278`](../source/ui/ViewModel.mc#L278) · [`TextCache.mc:21`](../source/ui/TextCache.mc#L21) · [`Wireframe.mc:45`](../source/ui/screens/Wireframe.mc#L45)

중량 입력은 액션 처리에서도 `DualAnchor.derive()`와 `WeightModel.step()`의 격자 탐색을 거친다. 저장 예약은 `markDirty()` → `Scheduler.set()` → `_arm()`을 타므로 콜백 밖의 타이머 발화와 별개로 입력 중에도 `Timer.stop/start`가 발생할 수 있다. 세트·기구·단위·추천 기준이 바뀔 때만 계산한 값을 재사용하고, 화면 준비에서는 바뀐 필드만 포맷하는 쪽을 분리 계측한다. 일반 저장은 `S_FLUSH`가 이미 활성 상태면 새 시각만 기록하고, 타이머가 깨어났을 때 마지막 변경 기준 2,500ms와 첫 변경 기준 8,000ms 상한을 다시 판단할 수 있다. 프레임 대기·최근 입력 1,000ms 양보와 핀·종료·폐기 등 긴급 경로는 별도다. `U_STEP`/`U_FIELD`는 확정된 UI 상태만 다음 세션 쓰기 또는 숨김에 동반할 수 있도록 저장 정책을 정해야 한다. 현재 구현은 둘 다 `CM_USER | CM_PERSIST`를 세운다. 이 변경들의 절감량이나 브리프의 `t_logic + t_vm < 15ms` 달성 여부는 아직 계산할 수 없다. [`SessionCore.mc:344`](../source/core/SessionCore.mc#L344) · [`WeightModel.mc:144`](../source/core/WeightModel.mc#L144) · [`Persistence.mc:78`](../source/app/Persistence.mc#L78) · [`Scheduler.mc:105`](../source/app/Scheduler.mc#L105) · [`Dispatcher.mc:154`](../source/app/Dispatcher.mc#L154) · [`UiState.mc:235`](../source/ui/UiState.mc#L235)

다음 프로파일은 raw 콜백 진입, 액션 진입·종료, `requestUpdate()`, `onUpdate()` 진입, `prepareFrame()` 종료, `setColor/clear` 종료, `Wireframe.render()` 직전·직후를 정수로 캡처한다. `t_vm`은 `prepareFrame` 전후, `t_dc`는 `Wireframe.render` 전후, 지우기는 별도 열로 둔다. 입력 방향·액션·병합 수에 더해 화면/phase·캐시 적중·첫/마지막 액션 시각을 남기면 앞선 입력의 대기와 마지막 입력의 반응을 따로 읽을 수 있다. 저장은 별도 시작·끝 시각을 찍고, 로그 출력은 기존처럼 숨김·종료 때만 수행한다. 동일한 숫자 변화에서 한글 정적 띠 직접 그리기/비트맵 합성/진단용 생략, 큰 숫자와 원호를 각각 대조한다. 물리 누름 → 새 픽셀은 동일 기기의 고속 영상으로 확인한다. [`Perf.mc:1`](../source-perf/profile/Perf.mc#L1) · [`Dispatcher.mc:133`](../source/app/Dispatcher.mc#L133)

## 3. SHA-256과 MD5의 절감 범위

`S,t,key,bytes,write_ms,checksum_ms`의 두 시간은 서로 다른 구간이다. 세션 A/B 키 1·2의 `_saveSession()`은 `SessionStore.sealImage()` 전후로 `checksum_ms`를 재고, `write()`는 그 뒤 `Storage.setValue()` 전후로 `write_ms`를 잰다. schema 3은 CRC 칸과 태그 칸을 0으로 정규화한 **1,240B 전체**를 재사용 해시 객체에 전달하고, SHA-256 다이제스트 앞 8B를 쓴다. 봉인 시간에는 필드 기록·정규화·네이티브 호출 경계·다이제스트 반환과 복사가 포함된다. 아래 `합계`는 행별 두 시간의 합으로 체크포인트 등을 포함한 저장 콜백 전체 시간은 아니다. [`Persistence.mc:35`](../source/app/Persistence.mc#L35) · [`Persistence.mc:96`](../source/app/Persistence.mc#L96) · [`SessionStore.mc:600`](../source/core/SessionStore.mc#L600)

| `S` 분류 | 건수 | `checksum_ms` | `write_ms` | 두 열 합계 |
| --- | ---: | --- | --- | --- |
| 이전 구간 키 1·2, 1,232B CRC-16 | 9 | 247 / 248 / 261 / 261 | 48 / 50 / 53 / 53 | 295 / 298 / 314 / 314 |
| run3 키 1·2, 1,240B SHA-256 | 23 | 11 / 12 / 12 / 13 | 46 / 50 / 315 / 318 | 57 / 62 / 326 / 329 |
| 그 외 키 4·100번대 | 8 | 0 / 0 / 0 / 0 | 38 / 39 / 302 / 302 | 38 / 39 / 302 / 302 |

SHA-256 봉인은 11ms 10건, 12ms 12건, 13ms 1건이다. 이전 구간 대비 봉인 중앙값은 **248 → 12ms**, 두 열 합계는 **298 → 62ms**였다. 구현·실행 구간이 다른 관측 비교다. 세션 쓰기의 318ms(`BAK:133`)와 315ms(`TXT:25`)는 봉인이 각각 11ms였다. 302ms(`BAK:97`)는 키 4 쓰기다. 7열 `I`의 `[t − total_ms, t]`와 현재 1,240B `S`의 기록된 쓰기 구간을 대조하면 겹치는 표본은 0건이다. 입력 콜백 시작 전에 저장으로 대기한 시간이나 숨김·종료 경로의 블로킹은 이 대조에 잡히지 않는다. 저장 꼬리와 일상적인 숫자 갱신 지연을 따로 봐야 한다.

FR55 대상 SDK에 `HASH_MD5`와 `HASH_SHA256`이 있다. MD5가 워치에서 몇 ms 빠른지는 미계측이다. 동일한 1,240B 이미지로 두 객체를 부팅 때 만들어 알려진 벡터를 먼저 검증하고, 워밍업 후 `update()+digest()`와 전체 봉인을 각각 반복 측정해야 한다. 두 실험에서 같은 8B 태그, 동일 입력과 워치 상태를 사용하고 저장 I/O를 분리한다. 현재 봉인을 전부 없애도 기록된 세션 봉인당 상한은 **11–13ms**, 슬롯 쓰기 시간의 절감은 **0ms**다. 현 단계 채택안은 SHA-256 유지다. MD5를 도입할 만큼 실기기 이득이 나온다면 버전 또는 알고리즘을 명시해 기존 SHA-256 schema 3/A·B 슬롯을 계속 읽고, 새 형식과 구 형식 혼재·손상 복구·미지원 잠금을 검증한다. 같은 schema 3의 검증기를 통째로 교체하면 유효한 기존 슬롯도 태그 불일치로 판정된다. [`SessionStore.mc:630`](../source/core/SessionStore.mc#L630) · [`PersistenceCodecTest.mc:40`](../test/PersistenceCodecTest.mc#L40) · [Garmin `Hash`](https://developer.garmin.com/connect-iq/api-docs/Toybox/Cryptography/Hash.html)

## 4. `BufferedBitmap` 메모리 안전 범위

브리프의 100,824B는 `TXT:64` 재부팅 이후 최고 관측값이다. 이어 붙인 run3 전체의 최고값은 직전 실행의 **101,912B**(`TXT:62`, `M,65881477,3,101912,101912`)다. BAK 안에서만 보면 **101,448B**(`BAK:171`)다. 런타임 한도까지의 여유는 `126,992 − 101,912 = 25,080B`이고, 브리프의 ‘115 KB 미만’을 **115,000B 미만**으로 해석하면 추가 사용 허용량은 최대 **13,087B**다. `115 KiB` 해석에서는 한계가 117,760B로 올라간다. 설계에는 더 작은 한계를 적용한다. `M`은 지정 지점의 스냅샷이며 `peak`도 그 호출들의 최댓값이다. `I`의 메모리 열은 직전 `M` 표본을 재사용한다. 그림 생성·플래시 저장·문자열 할당 중의 순간 피크는 더 높을 수 있다. [`Perf.mc:72`](../source-perf/profile/Perf.mc#L72) · [`Perf.mc:93`](../source-perf/profile/Perf.mc#L93) · [W2D 메모리 목표](briefs/BRIEF-W2D-ALL-IN-ZERO-LAG.md#제약--검증-시뮬레이터-gui-띄우지-말-것)

픽셀 하한은 `ceil(폭 × bpp / 8) × 높이`다. 다음 값에는 행 정렬, 객체·팔레트·`Dc` 및 그리기 중 임시 메모리가 빠져 있다.

| 표면 | 1bpp (최대 2색) | 2bpp (최대 4색) | 4bpp | 4bpp 픽셀을 더한 사용량 |
| --- | ---: | ---: | ---: | ---: |
| 208×208 전면 | 5,408B | 10,816B | 21,632B | 123,544B |
| 208×48 띠 한 개 | 1,248B | 2,496B | 4,992B | 106,904B |
| 208×48 띠 두 개 | 2,496B | 4,992B | 9,984B | 111,896B |
| 160×24 종목명 또는 직전 기록 띠 한 개 | 480B | 960B | 1,920B | 103,832B |

4bpp 전면은 원시 픽셀만으로 목표를 8,544B 넘고 런타임 한계까지 3,448B만 남긴다. 2bpp 전면도 원시 픽셀을 넣으면 목표까지 2,272B뿐이다. 1bpp 전면은 두 색으로 제한돼 현재 화면 전체를 보존하는 후보에서 제외한다. FR55 타깃은 208×208, 8색 팔레트, 기본 4bpp와 API 3.4.2를 사용한다. `new Graphics.BufferedBitmap(...)`와 `getDc()`가 대상이며, `Graphics.createBufferedBitmap()`과 별도 그래픽 풀은 API 4.0 이상이다. 실제 워치에서 1/2bpp의 팔레트와 블릿 호환성·할당량이 확인되기 전에는 4bpp 비용으로 잡는다. [FR55 기기 사양](04-FR55-PERFORMANCE-POSTMORTEM.md#1-타겟-하드웨어-사양-garmin-sdk-fr55-공식-스펙-기준) · [Garmin `BufferedBitmap`](https://developer.garmin.com/connect-iq/api-docs/Toybox/Graphics/BufferedBitmap.html) · [Garmin 그래픽 풀과 버퍼](https://developer.garmin.com/connect-iq/articles/core-topics/Graphics.html#graphics-pool)

첫 대조군은 종목명 또는 직전 기록 한 줄을 담는 작은 띠 한 개다. 글자 폭·높이와 색을 확인해 경계를 정하고, 면을 재사용하며 내용이나 배경(기록 화면 반전 포함)이 바뀔 때 다시 그린다. 화면/대상/색이 일치할 때 현재 프레임에 `drawBitmap()`으로 합성하고 숫자·휴식 타이머 등 동적 영역은 직접 그린다. 기본 직접 렌더는 한 번 `clear()`한 뒤 전체 화면을 완성한다. `setClip()`은 그리기 범위를 제한하지만 이전 프레임 보존과 패널 부분 전송을 보장하지 않는다. FR55 실기기에서 `onUpdate()`마다 화면이 비워지는 공개 재현 사례가 있다. [`MainView.mc:11`](../source/ui/MainView.mc#L11) · [Garmin `Dc.setClip`](https://developer.garmin.com/connect-iq/api-docs/Toybox/Graphics/Dc.html#setClip-instance_function) · [FR55 재현 사례](https://forums.garmin.com/developer/connect-iq/i/bug-reports/bug-some-newer-devices-clear-the-screen-on-every-view-update-simulator-behaves-differently)

버퍼는 탭 경로 밖에서 제한된 크기로 한 번 할당한다. 실기기에서 전후 `usedMemory/freeMemory`를 측정하고 재사용하며, 팔레트 오류·그래픽 메모리 부족 시 직접 그리기로 복귀한다. 예외 처리와 현재 `freeMemory` 한 번의 조회로 피크 안전을 보증할 수 없다. 초기 로드, 최대 세션과 이력, 오버레이 전환, 화면 재진입, 종료 이력 쓰기 및 반복 무효화에서 생성 직후와 임시 객체가 살아 있는 구간까지 재서 **115,000B 미만**을 확인한다. 한글을 포함한 직접 그리기보다 합성이 빨라지고 화면 깨짐·잔상이 없어야 채택한다. [Garmin `BufferedBitmap` 할당 예외](https://developer.garmin.com/connect-iq/api-docs/Toybox/Graphics/BufferedBitmap.html#initialize-instance_function)

## 5. `onKeyPressed`와 롤백 안전성

| 키와 범위 | 안전하게 앞당길 수 있는 동작 | 확정·취소 조건 |
| --- | --- | --- |
| **UP** 운동 숫자, 홈·목록·재개 게이트 | 같은 계산을 이용해 다음 값이나 선택을 즉시 미리보기 | 짧은 `onPreviousPage()`에서 같은 입력을 한 번 확정한다. `onMenu()`가 먼저 오면 미리보기를 지우고 기존 메뉴 진입 경로를 실행한다. 오버레이·게이트에서 메뉴 바인딩이 없을 때도 미확정 표시는 정리한다. 기존 FITPROBE의 622ms는 관측값이며 UP 자체에 새 고정 홀드 타이머를 둘 이유는 없다. |
| **DOWN** 운동 숫자·목록 | 짧은 동작을 확인할 때까지 미리보기 | 키 콜백 순서를 실기기에서 먼저 확인한다. 짧은 `onNextPage()`에서 한 번 확정한다. OS 음악 화면으로 넘어가면 미확정 표시를 버린다. 음악 진입 과정에서 `onNextPage()`까지 전달되는지가 확인될 때까지 DOWN의 기존 behavior 경로를 유지할 수 있다. `HOLD DOWN`에는 앱 동작을 매핑하지 않는다. |
| **BACK** `U_STEP`/`U_FIELD` | 단위 또는 포커스만 미리보기 | `RawHold`가 짧은 뗌으로 판정하면 확정하고, 550ms 홀드면 미리보기를 지우고 `U_REORDER`를 한 번 시도한다. 전환할 종목이 없어도 미확정 단위·포커스를 확정하지 않는다. 오버레이 닫기, 홈의 기본 뒤로가기, 일시정지 상태의 시간 운동 완료는 기존 경로를 사용한다. |
| **START** | 기존 `onSelect()` 사용 | 현재 raw 경로가 START를 가로채지 않는다. FITPROBE의 15–25ms는 raw press 콜백에서 select 콜백까지이며 화면 지연은 별도다. |

근거는 현재 바인딩과 다른 앱인 FITPROBE의 콜백 관측이다. UP의 raw → 짧은 동작 142/144/148ms가 표본이며 raw release 콜백은 그 뒤 19–31ms에 들어왔다. 프로브 자체에서 화면을 요청해 콜백 스케줄링이 섞여 있다. 브리프의 80–140ms는 빠른 탭에서 앞당길 수 있는 가설이고, UP/DOWN 공통 고정 지연이나 보장 절감치로 사용할 수 없다. Garmin의 behavior가 대응 raw 이벤트를 소비하는 규칙만으로 raw press의 반환값이 이후 메뉴·뗌·페이지 동작을 어떤 순서로 남길지 확정할 수 없다. [`InputAdapter.mc:86`](../source/ui/InputAdapter.mc#L86) · [`Keymap.mc:17`](../source/ui/Keymap.mc#L17) · [FITPROBE 관측](12-CODEX-LATENCY-DIAG.md#4-onkeypressed로-앞당길-수-있는-입력) · [Garmin 입력 처리](https://developer.garmin.com/connect-iq/articles/core-topics/Input_Handling.html)

**한 개의 4–8B 값 스냅샷은 일부 대상의 데이터만 담는다.** 세트의 원시 `flags/valKg/valReps`는 1+2+2B다. 상·하한, 비균등 중량표, `KG_UNSET` 및 `SF_MANUAL_*` 때문에 반대 방향 조작을 호출해도 이전 값과 추천 상태가 재현되지 않는다. 일시정지/완료 시간 보정은 세트가 아니라 헤더의 `H_TCORR` 2B에 쓰며, 재개 게이트는 `UiState.gate`, PIN 오버레이는 커서 대신 `pinSeconds`를 바꾼다. `U_STEP`/`U_FIELD`는 `H_UIF` 1B를 수정한다. 스냅샷의 값과 별개로 입력 세대, 세션·세트·화면/오버레이의 동일성이 필요하다. 세트 삽입·제거로 인덱스가 이동할 수 있어 세트 번호 하나로 오래된 쓰기를 복원하면 안 된다. [`SessionCore.mc:312`](../source/core/SessionCore.mc#L312) · [`SessionStore.mc:76`](../source/core/SessionStore.mc#L76) · [`SessionStore.mc:446`](../source/core/SessionStore.mc#L446) · [`UiState.mc:181`](../source/ui/UiState.mc#L181) · [`UiState.mc:243`](../source/ui/UiState.mc#L243)

**표시 단계에는 확정 저장 상태를 수정하지 않는다.** 누름 시 기존 계산과 같은 결과만 별도 필드에 기록하고 렌더 요청을 한 번 보낸다. `H_LASTMUT`, 저장 더티·`_firstDirty`·이미 예약된 flush, 이벤트·피드백, 이후 세트 추천 입력에는 확정된 값만 전달한다. 저장이 이미 예약돼 있거나 `hide()` → `flushBeforeHide()`가 실행되는 동안에도 미확정 값이 이미지에 들어가면 안 된다. 반대로 취소하면서 이전 더티 상태·저장 예약이나 시간 만료 이벤트를 없애도 안 된다. 다음 입력이 먼저 오면 같은 화면·대상·세대인지 확인하고 기존 짧은 동작 판정 순서를 보존한다. 예컨대 BACK의 미리보기 포커스를 기준으로 뒤따른 UP이나 START를 실행하면 이후 BACK 홀드를 취소해도 다른 필드 수정이나 세트 완료가 남는다. 이런 충돌은 검증된 순서로 확정할 수 있을 때까지 기존 입력 경로를 사용한다. [`Dispatcher.mc:35`](../source/app/Dispatcher.mc#L35) · [`Dispatcher.mc:95`](../source/app/Dispatcher.mc#L95) · [`Persistence.mc:312`](../source/app/Persistence.mc#L312) · [`SessionCore.mc:162`](../source/core/SessionCore.mc#L162)

**중복 억제는 실제로 처리한 키의 해당 입력 세대에만 건다.** 늦은 `onPreviousPage/onNextPage/onBack`은 이미 끝난 같은 입력이면 무시하고, press가 없었거나 처리하지 않은 정상 behavior에는 기존 경로를 둔다. 키 전체를 일정 시간 막으면 빠른 다음 탭을 놓칠 수 있다. 홀드가 발화된 BACK은 FR55에서 release가 영구히 빠질 수 있으므로, 다음 같은 키 누름을 새 입력으로 인식하는 규칙을 유지한다. 새 화면·대상, hide/show, 다른 키와의 충돌, 타임아웃에서 미확정 표시를 정리한다. 예약 저장·긴 그리기로 release 콜백이 밀려 짧은 BACK이 550ms 홀드로 오분류되는 조건도 실기기에서 확인한다. [`RawHold`](../source/ui/InputAdapter.mc#L7) · [`InputKeymapTest.mc:79`](../test/InputKeymapTest.mc#L79)

## 실기기 검증을 남긴 항목

- **속도:** 같은 화면·종목·숫자 범위에서 단일 UP/DOWN과 2–4탭을 반복하고, `t_logic`, `t_vm`, `t_dc`, 프레임 대기, 영상의 눌림 → 첫 픽셀을 각각 p50/p95/최대로 비교한다. 일반 저장을 켠 상태와 315ms급 블로킹을 포함한 사례를 함께 모아 콜백 진입 전 대기를 확인한다.
- **동작과 원복:** 상·하한·미설정 중량, 수동 플래그, 시간 보정, PIN 값, 홀드 직전 저장과 숨김·재진입, BACK 550ms 전후와 release 누락 직후 재입력, 홀드 중 다른 키 및 뒤늦은 behavior를 확인한다. 짧은 입력은 한 번만 적용되고, 홀드는 해당 입력의 미리보기만 없앤 뒤 본래 동작이 한 번 발생해야 한다. 기존 테스트는 일부 BACK 가드와 연타 병합을 다루며, 새 UP/DOWN 미리보기와 FR55의 실제 콜백 순서는 별도 검증 대상이다. [`InputKeymapTest.mc:28`](../test/InputKeymapTest.mc#L28) · [`InputKeymapTest.mc:119`](../test/InputKeymapTest.mc#L119)
- **메모리와 저장:** 비트맵을 사용하는 방안은 실기기 피크·표시·속도를 위 기준으로 확인한다. SHA-256만 run3에 실측돼 있다. MD5 비교와 순수 `Dc`/ViewModel 분리 실측은 다음 프로파일의 검증 항목이다.

이번 부검은 제공된 로그 집계, 저장소 코드·기존 테스트의 정적 검토와 SDK 확인까지 수행했다. 새 빌드, 시뮬레이터, 실기기 재현은 수행하지 않았다.
