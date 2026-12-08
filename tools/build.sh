#!/usr/bin/env bash
# tools/build.sh — FITLOG v2 빌드 (fr55, -O 3z -w, --build-stats 0).
#   사용: ./tools/build.sh {debug|profile|release|test|test-b|test-c|canary|probe} [--no-gates]
#   산출: bin/<mode>/<NAME>.prg + bin/<mode>/build.log (컴파일러 출력 전체, 섹션 크기 포함)
#   게이트: 빌드 전에 seedgen --check 와 lint 를 통과해야 한다 (--no-gates 는 내부 반복용).
#   경고가 1건이라도 있으면 실패 처리한다 (-w 경고 0 게이트).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-debug}"
GATES=1
if [[ "${2:-}" == "--no-gates" ]]; then
    GATES=0
fi

CFG="$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg"
if [[ ! -f "$CFG" ]]; then
    echo "ERROR: Connect IQ SDK 설정을 찾을 수 없음: $CFG" >&2
    exit 2
fi
SDK="$(cat "$CFG")"
SDK="${SDK%/}"
JAR="$SDK/bin/monkeybrains.jar"
KEY="$ROOT/signing/developer_key.der"
if [[ ! -f "$JAR" ]]; then
    echo "ERROR: monkeybrains.jar 없음: $JAR" >&2
    exit 2
fi
if [[ ! -f "$KEY" ]]; then
    echo "ERROR: 서명 키 없음 (signing/developer_key.der, gitignore 대상)" >&2
    exit 2
fi

EXTRA=()
case "$MODE" in
    debug)   JUNGLE="$ROOT/monkey.jungle";              NAME="FITSOLO2" ;;
    profile) JUNGLE="$ROOT/profile.jungle";             NAME="FITSOLO2P"; EXTRA=(-r) ;;
    release) JUNGLE="$ROOT/release.jungle";             NAME="FITSOLO2";  EXTRA=(-r) ;;
    test)    JUNGLE="$ROOT/test.jungle";                NAME="FITSOLO2T"; EXTRA=(--unit-test) ;;
    test-b)  JUNGLE="$ROOT/test-b.jungle";              NAME="FITSOLO2TB"; EXTRA=(--unit-test) ;;
    test-c)  JUNGLE="$ROOT/test-c.jungle";              NAME="FITSOLO2TC"; EXTRA=(--unit-test) ;;
    canary)  JUNGLE="$ROOT/canary.jungle";              NAME="FITSOLO2C"; EXTRA=(--unit-test) ;;
    probe)   JUNGLE="$ROOT/harness/probe/monkey.jungle"; NAME="FITPROBE" ;;
    *) echo "usage: $0 {debug|profile|release|test|test-b|test-c|canary|probe} [--no-gates]" >&2; exit 2 ;;
esac

if [[ $GATES -eq 1 ]]; then
    python3 "$ROOT/tools/seedgen.py" --check >/dev/null
    python3 "$ROOT/tools/lint.py" >/dev/null
fi

OUT="$ROOT/bin/$MODE"
mkdir -p "$OUT"
LOG="$OUT/build.log"
set +e
java -Djava.awt.headless=true -Dfile.encoding=UTF-8 \
    -classpath "$JAR" com.garmin.monkeybrains.Monkeybrains \
    -f "$JUNGLE" -d fr55 -y "$KEY" -o "$OUT/$NAME.prg" \
    -O 3z -w --build-stats 0 ${EXTRA[@]+"${EXTRA[@]}"} >"$LOG" 2>&1
RC=$?
set -e
if [[ $RC -ne 0 ]]; then
    cat "$LOG" >&2
    echo "BUILD FAILED ($MODE, rc=$RC)" >&2
    exit 1
fi
if grep -qE '^[[:space:]]*(WARNING|ERROR)' "$LOG"; then
    grep -E '^[[:space:]]*(WARNING|ERROR)' "$LOG" >&2
    echo "BUILD FAILED ($MODE): 경고/오류 0 게이트 위반" >&2
    exit 1
fi
# Use Foreground Total from monkeyc, independently of packaging and debug information.
case "$MODE" in
    release) FOREGROUND_LIMIT=76500 ;;
    profile) FOREGROUND_LIMIT=79635 ;;
    test|test-b|test-c|canary) FOREGROUND_LIMIT=115000 ;;
    *) FOREGROUND_LIMIT=0 ;;
esac
if [[ $FOREGROUND_LIMIT -gt 0 ]]; then
    FOREGROUND="$(awk '/^[[:space:]]*Foreground:/{fg=1} fg && $1=="Total:"{print $2; exit}' "$LOG")"
    if [[ ! "$FOREGROUND" =~ ^[0-9]+$ ]] || [[ "$FOREGROUND" -gt $FOREGROUND_LIMIT ]]; then
        echo "BUILD FAILED ($MODE): foreground ${FOREGROUND:-unknown} exceeds or could not verify $FOREGROUND_LIMIT bytes" >&2
        exit 1
    fi
fi
echo "BUILD OK ($MODE) → bin/$MODE/$NAME.prg ($(wc -c <"$OUT/$NAME.prg" | tr -d ' ') bytes)"
grep -iE 'code|data|section|size|bytes' "$LOG" | grep -viE '^(BUILD|INFO: Building)' || true
