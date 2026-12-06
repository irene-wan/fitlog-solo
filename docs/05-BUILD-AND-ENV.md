# 05. 빌드·테스트·시뮬레이터·워치 설치 환경 안내

이 저장소는 기존 `/Users/seung/Projects/fitlog`의 11GB `work/toolchain/` 없이 **이 Mac에 이미 설치된 시스템 도구만으로 완전히 독립 빌드·실행**할 수 있다.

---

## 1. 이 Mac에서 검증된 도구 경로

| 도구 | 경로 / 버전 | 비고 |
|---|---|---|
| Garmin Connect IQ SDK | `~/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg` → **SDK 9.3.0** | `monkeybrains.jar`, `bin/shell`, Simulator 포함 |
| Java (JDK) | 시스템 `java` (**OpenJDK 21.0.11**, `/usr/bin/java`) | `Monkeybrains --version` 정상 동작 확인 완료 |
| 타겟 디바이스 프로필 | `~/Library/Application Support/Garmin/ConnectIQ/Devices/fr55/` | `fr55` (`Forerunner 55`, API 3.4.2) |
| 개발 서명 키 | `./signing/developer_key.der` | **`.gitignore` 처리됨 — 절대 Git 커밋 금지** |

### 기본 컴파일 명령 예시

```bash
SDK="$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg")"
java -Djava.awt.headless=true -Dfile.encoding=UTF-8 \
  -classpath "$SDK/bin/monkeybrains.jar" \
  com.garmin.monkeybrains.Monkeybrains \
  -f monkey.jungle -d fr55 \
  -y signing/developer_key.der \
  -o bin/FITSOLO2.prg \
  -O 3z -w --build-stats 0
```

- `-O 3z`: Connect IQ 컴파일러 최대 최적화 + 크기 축소 옵션.
- 단위 테스트 빌드 시 `--unit-test` 플래그 추가.

---

## 2. 알려진 SDK 9.3.0 / Mac 시뮬레이터 주의사항

전신 개발 과정에서 확인된 실제 환경 버그들이다.

1. **SDK 9.3.0 단위 테스트 실행기(`MonkeyDoDeux -t`) 종료 코드 버그**
   - `monkeybrains.jar` (SHA-256: `e1a6f9018b0c2f7552e25a41b7a6e621e4322bda6916bfd7177e9f7538c385c8`)의 테스트 결과 정규식 버그 때문에, **모든 단위 테스트가 `PASS`해도 exit code `1`을 반환**하는 현상이 있다.
   - 해결: 테스트 실행 로그의 `RESULTS` 표(`^\w+\s+PASS$`)와 마지막 줄 `PASSED (passed=N, failed=0, errors=0)`를 직접 파싱해 통과 여부를 검증한다. (단, 다른 SDK나 실제 실패를 숨기지 않도록 위 `monkeybrains.jar` SHA-256과 일치할 때만 exit code 1 예외를 허용)
2. **시뮬레이터 연속 실행 시 연결 대기(hang) 현상**
   - Mac에서 Connect IQ Simulator를 띄운 상태로 `MonkeyDoDeux`를 여러 번 연속 실행하면 후속 실행이 로그 없이 타임아웃될 때가 있다.
   - 해결: 시뮬레이터를 완전히 종료 후 재실행하면 정상 연결된다.

---

## 3. 실기기(Forerunner 55) 설치 및 App ID 안전 규칙

- 현재 사용자 워치에 설치된 전신 앱:
  - 앱 이름: `FITLOG Solo` (v0.1.0)
  - 파일명: `/Volumes/GARMIN/GARMIN/APPS/FITSOLO.PRG`
  - App ID: `b1e9d97831ec49d79635affec1236222`
- **권장 전략 (안전한 병행 테스트)**:
  - v2 개발·속도 테스트 단계에서는 **새 UUID App ID**와 별도 파일명(예: `FITSOLO2.PRG`, 앱 표시명 `FITLOG v2`)을 사용하여, **기존 워치의 `FITSOLO.PRG`와 저장 데이터를 전혀 건드리지 않고** 나란히 설치·비교한다.
  - v2가 실기기에서 완벽히 검증된 뒤에만 기존 앱 교체 여부를 사용자가 결정한다.
- **실기기 로그 확인**:
  - 워치 USB 연결 시 `/Volumes/GARMIN/GARMIN/APPS/LOGS/<PRG이름>.TXT` 파일을 미리 만들어 두면 `System.println()` 출력이 실기기에서 기록되어 실제 플래시 쓰기 시간(`save_ms`)과 입력→드로우 시간(`input_to_draw_ms`)을 정밀 측정할 수 있다.
- **설치 절차 원칙**:
  - 임시 파일로 기록 + `fsync` + SHA-256 대조 + 원자적 교체(`os.replace`) + 기존 파일 무결성 확인.
