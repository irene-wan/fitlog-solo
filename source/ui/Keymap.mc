// ui/Keymap.mc — 순수 (phase, overlay, focus) → 액션 코드 매핑 (docs/10 v2.4 §1-1, §1-2).
// LIGHT · HOLD DOWN 은 물리적으로 없는 버튼 취급 (0바인딩). HOLD UP = onMenu = 「설정」.
// HOLD START 도 0바인딩: 홀드 판정 대기가 모든 START 를 +145ms 늦춘다. 운동 종료 = HOLD UP 설정 → 운동 종료.
import Toybox.Lang;

module Keymap {
    const START = 1;
    const BACK = 2;
    const UP = 3;
    const DOWN = 4;
    const MENU = 5;
    const HOLD_START = 6;
    const HOLD_BACK = 7;
    const HOLD_DOWN = 8;
    const LIGHT = 9;

    function action(key as Number, phase as Number, overlay as Number, gate as Boolean, weight as Boolean) as Number {
        if (key < START || key > HOLD_BACK || key == HOLD_START) { return A_NONE; }
        var updown = key == UP || key == DOWN;
        if (overlay != 0) {
            if (key == START) { return UiState.U_SELECT; }
            if (key == BACK) { return UiState.U_BACK; }
            return updown ? (overlay == SessionEdit.COUNT ? UiState.U_ADJUST : UiState.U_MOVE) : A_NONE;
        }
        if (gate) {
            if (key == START) { return A_RESUME_SESSION; }
            return updown ? UiState.U_GATE_MOVE : A_NONE;
        }
        if (phase == PH_IDLE) {
            if (key == START) { return A_START_SESSION; }
            if (key == MENU && !Persistence.profileLocked) { return UiState.U_MENU; }
            return updown ? UiState.U_HOME_MOVE : A_NONE;
        }
        if (phase == PH_PREPARING || phase == PH_FINISHING) { return A_NONE; }
        if (phase == PH_FINISHED) {
            if (key == START && SessionEdit.candidate != null && !Persistence.profileLocked) { return UiState.U_COMMIT; }
            return key == START || key == BACK ? A_GO_HOME : A_NONE;
        }
        if (key == MENU) {
            return phase == PH_TIMED_RUNNING ? UiState.U_PAUSE_MENU : UiState.U_MENU;
        }
        var rest = phase >= PH_REST_RUNNING && phase <= PH_REST_OVERTIME_SLEEP;
        if (key == HOLD_BACK) {
            return (phase == PH_PREP || phase == PH_IN_SET || phase == PH_TIMED_PREP || phase == PH_ALL_DONE || rest) ? UiState.U_REORDER : A_NONE;
        }
        if (phase == PH_PREP || rest) {
            // ① 준비 · ③ 휴식 쌍둥이: 0초 전후 버튼 의미 불변.
            if (key == START) { return A_ENTER_SET; }
            if (key == BACK) { return UiState.U_STEP; }
            return Catalog.usesWeight(SessionCore.targetEx()) ? A_ADJ_WEIGHT : A_ADJ_REPS;
        }
        if (phase == PH_IN_SET) {
            if (key == START) { return A_COMPLETE_SET; }
            if (key == BACK) { return UiState.U_FIELD; }
            return weight ? A_ADJ_WEIGHT : A_ADJ_REPS;
        }
        if (phase == PH_ALL_DONE) { return key == START ? A_FINISH_SESSION : A_NONE; }
        if (key == START) {
            if (phase == PH_TIMED_PREP) { return A_TIMED_START; }
            return phase == PH_TIMED_DONE ? A_COMPLETE_SET : A_TIMED_PAUSE;
        }
        if (key == BACK) {
            if (phase == PH_TIMED_PAUSED) { return A_TIMED_FINISH; }
            return phase == PH_TIMED_PREP ? UiState.U_STEP : A_NONE;   // RUNNING: 오종료 방지 무시
        }
        return phase == PH_TIMED_RUNNING ? A_NONE : A_ADJ_REPS;
    }

    // 핫패스 (누름마다): 세션 버퍼·오버레이 스택 직접 읽기 (접근자 4단 대신 호출 0회).
    function current(key as Number) as Number {
        var b = SessionStore.buf;
        var p = b[SessionStore.H_PHASE];
        if (p == PH_IDLE && SessionCore.finishedView) { p = PH_FINISHED; }
        var d = UiState.depth;
        return action(key, p, (d == 0) ? 0 : UiState._stack[d - 1], SessionCore.gatePending,
            (b[SessionStore.H_UIF] & UIF_WEIGHT) != 0);
    }

    // 부호 규칙 (가민 표준): 숫자(무게·횟수·시간·PIN 휴식초)는 UP = +1 증가,
    // 목록(홈·게이트·설정·종목 전환·세트 추천·종료 확인)은 DOWN = +1 (아래 = 다음 항목).
    function argument(code as Number, key as Number) as Number {
        var dir = key == DOWN ? -1 : 1;
        switch (code) {
            case A_START_SESSION: return UiState.home;
            case A_RESUME_SESSION: return UiState.gate;
            case A_ADJ_WEIGHT:
                // SCR_WORK 무게 수정은 기구 최소 단위 강제, 준비·휴식은 3단 순환 stepIdx.
                var b = SessionStore.buf;
                return dir * ((b[SessionStore.H_PHASE] == PH_IN_SET) ? (1 | ARG_MIN_STEP)
                    : (1 | (((b[SessionStore.H_UIF] & UIF_STEP_MASK) >> UIF_STEP_SHIFT) << ARG_STEP_SHIFT)));
            case A_ADJ_REPS:
                var p = SessionCore.phase();
                if (p == PH_TIMED_PAUSED || p == PH_TIMED_DONE) { return dir * TIMED_FIX_SEC; }
                if (SessionCore.targetIsTimed()) { return dir * Catalog.cycleStep(EQ_TIMED, UiState.stepIdx()); }
                return dir;
            case UiState.U_ADJUST: return dir;
            case UiState.U_MOVE:
                return UiState.overlay() == UiState.PIN ? dir : -dir;
            case UiState.U_GATE_MOVE:
            case UiState.U_HOME_MOVE: return -dir;
        }
        return 0;
    }
}
