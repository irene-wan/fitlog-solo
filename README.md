# FITLOG Solo (v2 — Clean-Slate Rebuild)

Garmin **Forerunner 55 (`fr55`)**용 폰 연동 없는 독립 실행 근력 운동 워치 앱.

기존 `/Users/seung/Projects/fitlog`의 전신 프로젝트(`FITLOG Solo 0.1.0`)에서 검증된 기능 아이디어·추천 규칙·실제 운동 데이터·서명 키만 깨끗하게 분리해 **처음부터 새로 아키텍처를 설계**하기 위한 저장소다.

## 핵심 목표

1. **실제 판매 가능한 수준의 즉각적인 반응 속도** — 실기기(FR55)에서 버튼 입력·화면 전환 렉 제거
2. **핵심 기능 중심의 깔끔한 아키텍처** — 폰 연동 유산(프로토콜 v3, 과도한 페이징/동기 저장) 완전 제거
3. **단계적 발전** — 핵심 엔진·성능 최적화 완성 후 UI/UX 및 세부 기능 고도화

## 폴더 구조

| 경로 | 용도 |
|---|---|
| `AGENTS.md` | 새 에이전트 세션을 위한 작업 규칙 및 진입 안내 |
| `docs/01-USER-FEEDBACK-AND-GOALS.md` | 실사용 피드백 원문 정리, 핵심 문제 및 요구사항 |
| `docs/02-PREDECESSOR-SPEC.md` | 전신(v0.1)의 기능 명세 요약 및 v2 핵심/후순위 경계 |
| `docs/03-RECOMMENDATION-POLICY.md` | 검증된 점진적 과부하 추천 규칙(`double-progression-1`)과 v0.1 버그 |
| `docs/04-FR55-PERFORMANCE-POSTMORTEM.md` | FR55 하드웨어 사양, v0.1 렉의 정확한 코드 원인 및 v2 속도 설계 원칙 |
| `docs/05-BUILD-AND-ENV.md` | Mac Connect IQ SDK 9.3.0 / JDK 21 빌드·시뮬레이터·테스트·기기 설치 안내 |
| `data/seed-readable.json` | 사용자의 실제 루틴 6개·종목 22개·최근 기록 (사람이 읽기 쉬운 JSON) |
| `reference/` | **비코드 참고 자료** (피드백 원본, v0.1 사용법, 앱 아이콘, 디자인 HTML 목업 5개 — 과거 소스코드는 앵커링 방지를 위해 의도적 제외) |
| `signing/` | 개발 서명 키(`developer_key.der`) — **Git 제외(`.gitignore`)** |

## 기존 아카이브 위치

- 원본 전체 백업(안드로이드 앱, 구 연동판 FITLOG Lab, 과거 기기 백업): `/Users/seung/Projects/fitlog`
- 이 저장소는 기존 폴더에 의존하지 않고 독립적으로 빌드·테스트할 수 있도록 구성되어 있다.
