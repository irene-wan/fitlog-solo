# FR55 실기기 입력·화면·저장 지연 진단

1. **[P1] 단위 변경에 운동 화면 전체를 다시 계산하고 그린다.** 홈의 빠른 군은 중앙값 137ms, 운동 `U_STEP`의 집중 구간은 268–271ms다. 단위 변경 자체는 헤더 플래그 수정이다. 차이는 운동 화면의 화면 모델 계산·그리기·호출 대기 구간에 걸쳐 있으며, 현 계측으로는 이 셋의 비중을 분리할 수 없다. [`Dispatcher.key`와 `_render`](../source/app/Dispatcher.mc#L61) · [`ViewModel._work`](../source/ui/ViewModel.mc#L266) · [`Wireframe._work`](../source/ui/screens/Wireframe.mc#L30)
2. **[P1] 연타마다 화면 모델 갱신과 그리기 요청이 반복되고, 입력별 지연이 사라진다.** 2,062ms와 1,517ms 표본은 계측 구간에 세션 저장이 없었다. 1,292ms 표본에는 295ms의 저장이 끼었다. 입력마다 갱신 요청을 보내는 경로는 확인됐고, 펌웨어 큐에서 콜백이 얼마나 밀렸는지는 아직 알 수 없다. [`Dispatcher._render`](../source/app/Dispatcher.mc#L127) · [`Perf.inputBegin`/`frameEnd`](../source-perf/profile/Perf.mc#L50)
3. **[P1] 지연 저장 콜백이 순차적으로 CRC와 플래시 쓰기를 실행한다.** 세션 1,232B의 봉인 247–261ms와 플래시 32–214ms가 한 콜백을 점유한다. FR55 SDK의 기본 해시 API가 전체 이미지 무결성을 유지하며 봉인을 5ms 미만으로 줄일 첫 후보다. [`Persistence._saveSession`](../source/app/Persistence.mc#L95) · [`Bytes.crc16`](../source/core/Bytes.mc#L57)

## 1. 실측의 범위와 137ms 대 270ms

원본은 브리프에 지정된 `scratch/`의 네 파일이다. `FITSOLO2_run2.BAK`의 1–143행은 `FITSOLO2_run1.TXT` 전체와 동일하다. 이후 BAK 232행의 저장 기록은 TXT 1행의 메모리 기록으로 이어진다. 아래 집계는 중복 접두부를 한 번만 센다. `K`의 마지막 열은 직전 **로그 이벤트**와의 차이이며, 각 키의 누름·뗌 간격은 두 타임스탬프를 빼서 계산했다.

| 관측 구간 | FR55 실측 | 해석 및 원본 행 |
| --- | ---: | --- |
| HOME 이동 `138` | 빠른 군 135–138ms, 중앙값 137ms, 8건. 느린 군 201–276ms, 중앙값 242.5ms, 16건 | 느린 군의 중앙값은 +105.5ms. 캐시 미스는 유력하나 이 로그에는 적중 수나 미스당 비용이 없다. run1 77–98행, BAK 신규 158–159행 |
| 단위 순환 `133` | 400ms 미만 12건은 253–271ms, 중앙값 268.5ms. 집중 구간 268–271ms | 집중 구간 대표 270ms는 홈 대비 +133ms, 약 1.97배. BAK 207·219·223행, run2.TXT 25–30·54–60행 |
| 중량 조절 `2` | 400ms 미만 52건은 298–372ms, 중앙값 320ms | 같은 기준의 `U_STEP`보다 중앙값 +51.5ms. 추천 재계산, 문자열과 드로우가 함께 달라진다. BAK 신규 구간 및 run2.TXT |
| 연타의 긴 표본 | `2` 최대 2,062ms, `133` 최대 1,517ms | `I`는 첫 계측 시작부터 다음 프레임 끝까지 경과한 값이다. BAK 179–190행, run2.TXT 18–24·54–60행 |
| 세션 저장 21건 | 봉인 247–261ms(중앙값 248ms), 플래시 32–214ms(중앙값 49ms), 합 280–461ms(중앙값 297ms) | 표본별 봉인 비중 중앙값 83.4%. 대표 `62975484`는 250ms + 51ms로 83.1%. BAK 175행 이후 및 run2.TXT |
| 독립 플래시 프로브 | 64B 쓰기 41·54ms, 992B 55ms, 4,096B 58–72ms 및 345ms 1건 | 쓰기 비용은 크기 외에도 흔들린다. FITPROBE 37–64행 |

**계측 경계.** `Dispatcher.key()`는 `Clocks.sync`, 가드, 첫 `normalize()`와 키 매핑 **이후** `Perf.inputBegin()`을 호출한다. `I`에는 이어지는 액션과 후속 `_effects`, `ViewModel.refresh`, `requestUpdate()` 호출과 `onUpdate()` 진입 대기, `dc.clear()` 및 `Wireframe.render`가 포함된다. 타임스탬프는 `Dispatcher.frameDrawn()` 뒤 `Perf.frameEnd()` 안에서 찍는다. 물리 입력부터 콜백이 전달될 때까지의 시간, BACK의 뗌 대기, 화면 픽셀이 실제로 바뀔 때까지의 마지막 구간은 따로 재야 한다. Garmin은 `requestUpdate()`로 워치 앱의 `onUpdate()`가 호출됨을 문서화한다. 현재 로그로 확인되는 것은 콜백의 종료 시각까지다. [`Dispatcher`](../source/app/Dispatcher.mc#L61) · [`MainView`](../source/ui/MainView.mc#L10) · [Garmin `WatchUi.View`](https://developer.garmin.com/connect-iq/api-docs/Toybox/WatchUi/View.html)

**HOME과 `U_STEP`의 차이.** 홈은 `UiState.home`을 순환하고 `CM_UI`를 돌려준다. 화면 모델은 주변 루틴과 미리보기 최대 4개에 캐시를 조회하며, 목록 렌더러는 텍스트 6회와 포커스 사각형 1개를 요청한다. `U_STEP`은 `H_UIF`의 단위 비트만 순환해 `CM_UI | CM_USER | CM_PERSIST`를 반환한다. `_effects`는 최근 조작 시각을 기록하고 저장·표시 타이머를 갱신한다. 그 뒤 `_work`는 초안 추천값을 다시 파생하고 세트 도트를 순회하며 제목·중앙값·추천 문구를 다시 만든다. 일반 운동 분기는 `TextCache.fit()`를 최대 세 번 부른다. 적중하더라도 매번 폰트 높이, 원형 화면 가용 폭의 정수 제곱근 두 번, 최대 24개 캐시 항목 탐색을 거친다. [`UiState.action`/`_setFlags`](../source/ui/UiState.mc#L181) · [`Dispatcher._effects`](../source/app/Dispatcher.mc#L89) · [`ViewModel.refresh`/`_list`](../source/ui/ViewModel.mc#L78) · [`TextCache.fit`](../source/ui/TextCache.mc#L20) · [`Wireframe._classic`](../source/ui/screens/Wireframe.mc#L104)

`MainView`는 두 화면 모두 전면을 한 번 지운다. 준비·휴식의 `_work`는 숫자 레이아웃 기준 텍스트 최대 8회, 세트 도트 N개와 단위 도트 3개, 조건에 따른 둥근 헤더 또는 휴식 호를 다시 그린다. 단위·보조 문구·직전 기록이 비어도 호출하는 경로가 있다. `U_STEP`으로 직접 바뀌는 화면 요소는 단위 라벨과 단위 도트이며, 휴식 초가 동시에 바뀌면 타이머 표시도 갱신해야 한다. 운동 화면에 반복 비용이 더 든다는 점은 코드로 확인된다. 270ms가 137ms의 두 배에 가깝다는 사실만으로 135ms MIP 주기나 한 프레임 누락을 판정할 수 없다. `A_ADJ_WEIGHT`는 이전 중량 파생·기구별 증감·수동 플래그 갱신 후 화면에서 다시 초안을 파생한다. Epley 추천 횟수나 색이 바뀔 수 있어 문구 포맷과 캐시 미스도 추가 후보이며, +51.5ms를 `fitTextToArea` 한 호출의 시간으로 귀속할 근거는 없다. [`ViewModel._work`/`_lines`](../source/ui/ViewModel.mc#L266) · [`Wireframe._work`](../source/ui/screens/Wireframe.mc#L30) · [`SessionCore._adjWeight`](../source/core/SessionCore.mc#L344) · [`DualAnchor.derive`](../source/core/DualAnchor.mc#L64)

**우선 수정안.** 단위·초안·타이머·세트 표시의 변경을 각각 추적한다. 단위 전환에는 사전 생성된 세 라벨과 선택 도트만 갱신하고, 숫자 조정에는 바뀐 값과 추천 표시만 포맷한다. 종목명은 종목·‘다음’ 접두어·레이아웃이 바뀔 때 맞춰 둔다. 직전 문구는 참조 세트나 내용이 바뀔 때 계산한다. 추천 문구는 해당 폰트로 정해진 폭에 들어가는 짧은 형식을 쓰고, 최대 자릿수·권장 문구·한글 폭은 경계값으로 확인한다. 운동 중 대상이 그대로인 `UP`/`DOWN`/`BACK`에서 `fitTextToArea()` 0회를 검증한다. 렌더러는 먼저 빈 문자열 호출을 건너뛰고, 둥근 도형·도트·큰 폰트는 한 가지씩 단순화해 실측한다.

`Dc.setClip`/`clearClip`은 FR55 SDK에 있는 API 2.3.0 기능으로 해당 `Dc`의 그리기 범위를 제한한다. 워치 앱의 `onUpdate()`에서 전 프레임 픽셀이 유지되거나 패널 전송이 사각형으로 제한된다는 보장은 없다. FR55 실기기에서 `onUpdate()`마다 기존 화면이 지워진다는 공개 재현 보고도 있다. 기본 경로는 한 번 지우고 저렴한 전체 프레임을 그리는 방식이 적합하다. 이후 필요할 때만 앱이 소유한 작은 정적 띠를 비트맵으로 캐시하여 전체 프레임에 합성하는 방식을 비교한다. 208×208×4bpp 전면 버퍼의 원시 픽셀만 21,632B이며, 로그 피크 96,120B에서 관측 런타임 한도 126,992B까지 여유는 30,872B다. 전면 비트맵은 오버헤드와 추가 로드 비용을 포함해 판단한다. [`MainView`](../source/ui/MainView.mc#L10) · [Garmin `Dc.setClip`](https://developer.garmin.com/connect-iq/api-docs/Toybox/Graphics/Dc.html#setClip-instance_function) · [FR55 실기기 재현 보고](https://forums.garmin.com/developer/connect-iq/i/bug-reports/bug-some-newer-devices-clear-the-screen-on-every-view-update-simulator-behaves-differently)

## 2. 1,012–2,062ms 연타의 타임라인

앱 로그에서 `I`의 시작은 `종료 − 지연`으로 역산했다. `S` 시각은 플래시 호출 완료이며, `완료 − flash_ms − checksum_ms`를 봉인 시작의 근삿값으로 썼다. 중간 준비·계측 오버헤드는 따로 기록되지 않았다.

| 원본과 `I` | 첫 계측 시작 → 그리기 종료 | 앞뒤 저장과의 관계 |
| --- | --- | --- |
| BAK 186행, 2,062ms | `62920989 → 62923051` | 앞 저장은 약 `62920526 → 62920824`, 즉 입력 시작 165ms 전에 완료. 다음 저장은 약 `62924327` 시작 |
| BAK 189행, 1,012ms / 190행, 1,110ms | `62925163 → 62926175` / `62927127 → 62928237` | 두 구간 모두 앞 저장 종료 `62924621`과 다음 봉인 시작 약 `62929495` 사이 |
| TXT 21행, 1,292ms | `62984698 → 62985990` | 봉인 약 `62985183 → 62985430`, 쓰기 `62985430 → 62985478`. 총 약 295ms(23%)가 구간 안에 있다. 나머지 약 997ms는 분해 불가 |
| TXT 57행, 1,517ms | `63074456 → 63075973` | 앞 저장은 `63051472`에 끝났고 다음 봉인은 약 `63079507`에 시작. 같은 연타에서 앞서 690·513ms, 뒤이어 657·268·267ms 관측 |

확인된 구조적 문제는 **입력 누적과 화면 출력의 결합**이다. `_framePending`은 대기 시작만 기억하며, 대기 중에 새 입력이 상태를 바꾸면 화면 모델을 즉시 다시 만들고 또 `requestUpdate()`를 호출한다. `Perf.inputBegin()`은 첫 시각, `inputAction()`은 마지막 액션만 보관한다. 후속 무변화 입력의 `inputCancel()`은 앞선 유효 입력의 대기 표본까지 지울 수 있다. 한 `I`가 몇 탭을 대표하는지, 중간 상태가 화면에 그려졌는지, `onUpdate` 진입이 기다렸는지를 알 수 없다. 빠른 입력 콜백이 무거운 작업을 반복하는 동안 가시 프레임이 밀리는 설명은 코드 및 패턴과 부합한다. 펌웨어의 이벤트 우선순위와 키 누락, 개별 드로우 시간은 아직 관측되지 않았다. 또 화면 대기 가드는 100ms까지만 저장·선행 작업을 미루므로, 그 이후 저장이 먼저 실행될 수 있다. [`Dispatcher._render`/`onSlot`](../source/app/Dispatcher.mc#L127) · [`Perf.inputBegin`/`inputCancel`](../source-perf/profile/Perf.mc#L50) · [`Scheduler.onFire`](../source/app/Scheduler.mc#L73)

일반 표본 중앙값에 비해 2,062ms는 약 1,742ms, 1,517ms는 약 1,249ms가 더 걸렸다. 저장 블록과 겹친 가장 긴 표본에서도 일반 조정 320ms와 저장 295ms를 빼면 약 677ms가 남는다. 이 차이들은 미계측 구간을 좁히기 위한 비교값이다.

**`Perf.drain`은 별도 계측 교란원이다.** 현재는 저장·작업 타이머와 숨김·종료에서 최대 64개 레코드를 복호화하고 CSV 문자열을 만든 뒤 각각 `System.println()`을 호출한다. 저장 `S`와 메모리 `M`은 이 작업 전의 시각이다. 앞 저장 뒤 drain이 입력 콜백 전달을 지연시켰을 수 있으나, 이미 `I`가 시작된 후의 2,062ms 전체를 그 저장에 붙일 수 없다. 1,517ms 구간에도 저장으로 인한 drain은 없다. FITPROBE 71–77행은 `LOGPROBE,0`만 남겨 배출 시간을 산출할 수 없다. 입력을 받는 동안 고정 크기 RAM 버퍼에 정수만 기록하고, 실험 종료 후 한정된 양을 출력한다. 현재 drain 방식과 종료 후 방식, 로그 없음의 세 조건으로 비교한다. [`Dispatcher.onSlot`](../source/app/Dispatcher.mc#L141) · [`Perf.drain`](../source-perf/profile/Perf.mc#L103) · [`ProbeView.logProbe`](../harness/probe/source/ProbeApp.mc#L231)

**우선 수정안.** 키의 상태 전이는 도착 순서대로 적용하고 표시 마스크와 상태 일련번호를 합친다. 요청이 하나 대기 중이면 새 요청과 문자열 계산을 건너뛰고, 다음 `onUpdate()`에서 최신 상태를 한 번 준비해 그린다. 연타에서 중간 프레임을 합쳐도 최종 중량·횟수·단위는 모든 유효 탭을 반영해야 한다. 검증은 프레임별 첫/마지막 키·합쳐진 개수·표시한 상태 번호를 비교한다. 재저장은 마지막 관련 조작, 표시 대기, 첫 미저장 시각을 실행 직전에 확인한다. 일반 저장은 대기 화면과 최근 입력에 양보시키고, 기존 8초 상한·종료 체크포인트·휴식 고정 트랜잭션은 별도로 지킨다. 하드 기한에 플래시 호출을 시작하면 그 호출 동안의 지연은 남는다. 디바운스 2.5–3초는 저장 충돌 빈도와 미저장 시간의 절충안이며 해시·화면 경로를 개선한 뒤 비교한다. [`Persistence.markDirty`/`step`](../source/app/Persistence.mc#L50) · [`Persistence.flushBeforeHide`](../source/app/Persistence.mc#L285)

## 3. 세션 봉인 250ms를 5ms 미만으로 줄이는 경로

**SDK에서 지원을 확인했다.** 로컬 Connect IQ SDK 9.3.0의 `bin/api.debug.xml`에 `Hash`와 `HASH_MD5`·`HASH_SHA256`이 있고, `Devices/fr55/fr55.api.debug.xml`에도 두 상수(1801·3341행), `Hash.initialize`/`update`/`digest`(7058–7072행)가 있다. 타깃의 `fr55.bin`에서도 세 네이티브 메서드 심볼을 확인했다. `compiler.json`은 `006-B3869-00` 및 한국어 APAC `006-B4033-00`의 API를 3.4.2로 명시하며, Garmin 문서에서 `Hash`와 두 알고리즘은 API 3.0.0부터 제공하고 `Cryptography` 지원 기기에 FR55를 명시한다. 따라서 SDK 대상 API로 두 알고리즘을 참조할 수 있다. 이 진단은 SDK 심볼 확인까지이며 API 3.4.2 실기기에서 생성·실행 시간은 측정하지 않았다. `initialize`는 알고리즘 미지원 시 예외를 낼 수 있다. [Garmin `Cryptography` 지원 기기·알고리즘](https://developer.garmin.com/connect-iq/api-docs/Toybox/Cryptography.html) · [Garmin `Hash` 메서드](https://developer.garmin.com/connect-iq/api-docs/Toybox/Cryptography/Hash.html)

**우선 후보는 네이티브 SHA-256이다.** 부팅 시 `new Cryptography.Hash({:algorithm => Cryptography.HASH_SHA256})`를 만들어 알려진 벡터를 확인하고 재사용한다. `update(ByteArray)`와 `digest()`로 1,232B를 한 번에 처리한다. `digest()`는 해시 상태를 초기화한다. MD5도 같은 입력으로 비교한다. 저장 단계의 판정 기준은 호출 자체에 더해 배치된 바이트 준비와 결과 복사까지 포함한 5ms 미만이다. 250ms → 5ms에는 50배 이상의 단축이 필요하다. 네이티브 호출이 바이트당 Monkey C 루프를 없애므로 최우선 실험이며, 호출 자체 2ms 미만은 실기기에서 확인할 목표다. 타이머가 밀리초 단위이므로 연속 배치의 평균과 단일 저장 표본 p95·최댓값, 메모리 피크를 함께 본다. [Garmin `Hash.update`/`digest`](https://developer.garmin.com/connect-iq/api-docs/Toybox/Cryptography/Hash.html)

**저장 형식과 복구.** SHA-256은 기존 CRC16과 결과가 달라 형식 버전이 필요하다. 예를 들어 세션 schema 3은 기존 필드 오프셋을 유지한 1,232B 본문과 8B 태그(256비트 다이제스트의 첫 8바이트)를 쓴다. 본문에 새 스키마·총길이 1,240·다음 세대를 넣고 기존 CRC 칸을 0으로 정규화하며, 헤더·예약 영역을 포함한 본문 전체를 해시한다. `Persistence`와 `Preloader`의 저장·검증 경계에서 해시 어댑터를 사용하고 순수 코어는 바이트 코덱과 필드 검사를 담당한다. 이미지 준비는 재사용 버퍼와 SDK의 바이트 배열 연산을 사용해 비교한다. 해시 전후에 Monkey C의 1,232B 복사 루프를 넣으면 봉인 예산을 소진할 수 있다. `ByteArray.slice`를 쓸 경우 복사·할당까지 잰다. 기존 schema 2의 헤더·CRC 규칙과 프로필의 CRC는 유지한다. [`SessionStore` 형식/검증](../source/core/SessionStore.mc#L14) · [`ProfileStore` 봉인](../source/core/ProfileStore.mc#L150)

로드 시 스키마별 길이와 태그, 키 홀짝·범위를 검증한 후 두 형식의 유효 후보 중 최신 세대를 선택한다. 처음 마이그레이션할 때도 기존과 같이 다음 세대 키 한 곳만 쓰고 직전 정상 슬롯을 보존한다. 쓰기에 실패하면 dirty와 직전 세대를 유지한다. 지원하지 않는 미래 형식의 잠금, 실패한 첫 마이그레이션 다음 부팅, 새 슬롯의 끝 바이트 또는 태그 손상, 빈 세션/폐기·종료·PIN 경로를 검증한다. `Hash` 확인에 실패하면 schema 3 전환 전에는 schema 2를 계속 쓴다. 이미 존재하는 schema 3을 검증할 수 없으면 저장을 잠그고 복구할 수 있게 유지한다. 같은 스키마에서 기기마다 다른 방식으로 봉인하면 A/B 후보 해석이 달라진다. [`Preloader.selectSession`](../source/app/Preloader.mc#L264) · [`Persistence._saveSession`](../source/app/Persistence.mc#L95) · [`PersistenceCodecTest`의 A/B 손상 사례](../test/PersistenceCodecTest.mc#L39)

| 대안 | 5ms 목표 및 비용 |
| --- | --- |
| 현재 CRC에서 사용 영역만 검사 | 실제 입력은 CRC 필드 2B를 뺀 1,230B이며 세트 한도는 60개다. 관측 단가 약 0.20ms/B로 300B도 약 61ms, 5ms 예산은 약 24B다. 비활성 영역을 임의로 빼면 형식이 바뀌고 현재의 끝 바이트 손상 검출도 사라진다. |
| FNV-1a / Adler-32 / XOR+rotate | 32비트 단위로 묶어도 약 308워드이므로 워드당 16µs 미만이 필요하다. Monkey C에서 `ByteArray`를 워드로 조립하는 비용까지 고려하면 근거 있는 5ms 경로가 아니다. 단순 XOR 계열은 상쇄되는 손상 패턴도 생긴다. |
| 기존 CRC의 분할·사전 계산 | 형식을 유지해야 할 때의 대안이다. 변경된 구간의 CRC를 프레임 사이 짧은 작업으로 계산하고 CRC 선형성을 이용해 구간 길이에 맞춰 결합한다. 체크포인트와 세대 값까지 같은 스냅샷에 포함하고, 입력으로 바뀐 구간만 무효화한다. 이로써 **콜백당** 점유를 줄일 수 있다. 전체 버퍼가 바뀌는 첫 저장이나 부팅 검증의 총 CPU 5ms는 별개다. |

5ms 미만 봉인이 통과하면 대표 저장 `250 + 51 = 301ms`는 같은 플래시 조건에서 약 56ms 미만이 된다. 전체 저장에서 약 245ms 이상을 줄이는 목표이며 플래시의 200ms대 이상치는 남는다. [`Bytes.crc16`](../source/core/Bytes.mc#L57) · [`SessionStore`의 버퍼 배치](../source/core/SessionStore.mc#L14)

## 4. `onKeyPressed`로 앞당길 수 있는 입력

`onKeyPressed`는 앱이 누름 콜백을 받은 시점부터 동작할 수 있게 한다. 실제 누름부터 앱 전달까지의 시간과 화면 출력 시간은 별도다. 아래 원본은 FITPROBE에서 raw 콜백이 `false`를 반환하는 조건이다. 생산 앱의 소비·중복 억제 계약은 이 조건과 다르다. [`ProbeKeys`](../harness/probe/source/ProbeApp.mc#L264) · [`InputAdapter`/`RawHold`](../source/ui/InputAdapter.mc#L7) · [Garmin 입력 처리 문서](https://developer.garmin.com/connect-iq/articles/core-topics/Input_Handling.html)

| 키 | FITPROBE의 관측 | 즉시 반응과 선택 |
| --- | --- | --- |
| `UP`(`13`) | `press → previous` 142·144·148ms, release는 그 뒤 19–31ms. `press → menu` 622ms 두 번(23–28·35–36·96–100행) | 실제 값 확정은 짧은 입력에서만 한다. 즉시 표시가 필요하면 바뀔 값을 화면에만 미리 보여주고 `onMenu`에서 취소한 뒤 설정을 연다. `+1`을 적용한 뒤 `−1`로 상쇄하면 클램프, 수동 플래그, 추천, 저장 예약을 복구할 수 없다. `onMenu` 보존이 우선이다. |
| `DOWN`(`8`) | 이 파일에는 `press,8`과 `next` 표본이 없다. `UP`과 같은 지연이라는 실측 근거는 없다. | 가역적인 운동 중 1단계 조정에서 raw 전달과 중복 억제를 먼저 검증한다. 누르는 즉시 확정하면 음악으로 넘어가는 긴 누름에도 첫 1단계가 적용될 수 있다. 그 부작용을 피해야 하면 미리보기만 내보내고 짧은 동작 때 확정한다. OS 음악 동작은 앱 기능과 무관하게 보존한다. |
| `START`(`4`) | `press → select` 15–25ms(14–22·84–89행). 여러 release는 그보다 훨씬 늦다. | 기존 앱은 홀드 매핑이 있으면 `onSelect`를 차단하고 뗄 때 짧은 동작을 확정하거나 약 600ms 홀드 후 종료 확인을 연다. 누르는 즉시 세트 기록·타이머 변경을 확정하면 한 번의 홀드가 두 동작을 낸다. 세션의 START는 그대로 분기하고 필요하면 눌림 표시만 즉시 준다. 홀드 바인딩이 없는 홈의 `onSelect`는 이미 빠르다. |
| `BACK`(`5`) | `press → back` 79–143ms, 다수는 138–143ms. `press → release`의 일반적인 짧은 군은 157–162ms이며 98·351·451ms도 있다. 여러 press에는 짝지을 back/release가 없다(2–13·29–34·79–95행). | 약 550ms 홀드 종목 전환을 유지한다. 눌림 즉시 단위·포커스를 확정하면 뒤따르는 수치 조작이 잘못된 단위를 사용할 수 있다. 필요하면 시각 표시만 먼저 바꾸고 짧은 release에서 확정한다. 홀드 시에는 표시를 버린 뒤 종목 전환을 연다. `HOLD BACK`의 release 누락 뒤에도 새 BACK 탭이 작동해야 한다. |

미리보기에는 입력 세대와 화면·대상 세트만 묶고 저장·진동·추천 기준에는 반영하지 않는다. 설정 진입, 화면·대상 변경, 다른 키, OS 진입과 복귀, 가드 타임아웃에서 정리한다. raw press에서 소비했을 때 후속 behavior나 release가 어떻게 전달되는지는 기기에서 확인하고, 동일 세대에 효과를 한 번만 적용한다. `RawHold`의 경과 시간은 앱이 press·release를 처리한 시각에 의존하므로 저장 직전의 짧은 탭이 지연된 release 때문에 홀드로 분류되는지도 확인한다. 구현 순서는 선택적 `DOWN` 시험 → `UP`/`BACK` 미리보기 검토다. `START`의 세션 확정과 기존 `HOLD UP`·`HOLD BACK`·`HOLD START` 역할은 현재 계약을 따른다. [`RawHold.release`/`due`](../source/ui/InputAdapter.mc#L56) · [`Keymap.action`](../source/ui/Keymap.mc#L16) · [`InputKeymapTest`의 중복·뗌 누락 사례](../test/InputKeymapTest.mc#L28) · [Garmin `BehaviorDelegate`](https://developer.garmin.com/connect-iq/api-docs/Toybox/WatchUi/BehaviorDelegate.html)

## 5. 적용 순서와 실기기 합격 조건

1. **P0 — 10초 그리기 프로브로 분해.** 같은 준비 세트에서 정적 HOME, 현재 운동, `TextCache.fit`을 제거한 운동, `clear`만 하는 화면을 짧게 반복한다. 동일한 상태 전환과 고정 문자열을 사용하고 드로우 원시 호출은 한 그룹씩 추가한다. `t_logic`은 delegate 진입부터 상태/부수 효과 적용까지, `t_vm`은 `ViewModel` 계산, `t_wait_draw`는 갱신 요청 반환부터 `onUpdate` 진입까지, `t_dc`는 첫 `Dc` 호출 직전부터 마지막 호출 직후까지 잰다. `requestUpdate` 자체의 호출 비용, 대기 중 들어온 다른 콜백의 시작/종료도 기록한다. `t_wait_draw`에서 계단이 나타나는지와 `t_vm`/`t_dc`가 호출 수에 비례해서 늘어나는지를 비교한다. 물리 누름·픽셀 변화는 가능하면 고속 영상으로 같은 표본에 맞춘다.
2. **P0 — 화면 모델 병합과 드로우 축소.** 준비·휴식·기록에서 고립 탭, 120–180ms 간격의 5–10회 탭, 타이머 초 경계, 저장 기한 직전·직후를 각각 반복한다. 입력·그리기 일련번호, `fit` 미스, 저장·drain 시작/종료, 링 드롭을 활성 로그 출력 없이 RAM에 남긴다. 1차 목표는 고립 `U_STEP`/조정의 콜백→그리기 p95 ≤150ms, 정상 연타의 최대 지연 <500ms, 유효 키 중복·누락 0건, 같은 운동 대상에서 `fitTextToArea()` 0회다. 135–138ms의 홈 수준을 달성하면 기존 BACK 짧은 탭은 관측된 일반 release 시간을 더해 누름→그리기 종료 약 292–300ms, UP은 약 277–286ms가 기준 추정치다. raw press에서 그리기를 요청하는 DOWN은 기기 전달이 확인될 경우 동작 분류 대기를 덜 수 있다. 물리 화면의 실측 합격은 이 추정치와 구분한다.
3. **P0 — 해시 검증과 저장 대조군.** SHA-256과 MD5를 한국어 FR55에서 알려진 벡터, 1,232B의 고정/변동 이미지로 확인한다. 콜백 5ms 미만을 대표값과 최댓값으로 확인한 후 저장 형식을 결정한다. 같은 입력 시나리오에 저장·drain을 한 가지씩 추가하여 프레임 대기와 블로킹 구간이 얼마나 겹치는지 측정한다. 일반 저장·종료·복구를 통과시킨 후 프로덕션 빌드에서도 실기기 영상을 비교한다.
4. **P1 — 키별 즉시 동작.** 먼저 DOWN의 `press`/behavior/release 순서를 실기기에서 검증한다. UP 622ms 메뉴, START/BACK 임계값 전후, 음악 화면 복귀, BACK 뗌 누락 직후의 재입력을 별도 사례로 확인한다. 모든 키 방식에서 상태와 출력 프레임 수를 독립적으로 센다.

## 비개발자 요약

- 단위만 바꿔도 운동 화면의 추천 문구와 그림을 다시 준비해, 홈의 약 137ms보다 두 배 가까이 느리다.
- 연타 시 가장 긴 두 멈춤은 저장 없이도 발생했다. 버튼별 상태 변경은 유지하면서 화면 요청을 합쳐야 한다.
- 저장 한 번에 약 250ms가 데이터 검사에 든다. 워치 내장 해시로 이 부분을 5ms 미만으로 줄일 수 있는지 실기기에서 확인한다.
- 버튼을 누르자마자 반응하면 뗄 때까지의 기다림을 줄일 수 있다. 길게 누르는 기능이 있는 키는 짧은 동작이 확정될 때까지 실제 값을 유지한다.
- 1차 기준은 앱이 입력을 받은 뒤 그리기까지 150ms 이내(p95), 연타 중 0.5초 이상 멈춤 제거다. 누른 뒤 화면이 바뀌는 시점은 영상으로도 확인한다.
