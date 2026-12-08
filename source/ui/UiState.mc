// ui/UiState.mc — 오버레이 스택 · 포커스/3단 단위 · 2원화 설정 메뉴 (docs/10 v2.4 §1-2). 도메인 불변.
import Toybox.Lang;

module UiState {
    const MENU = 1;
    const REORDER = 2;
    const PIN = 3;
    const CONFIRM = 4;
    const SETTINGS = 5;

    const U_MENU = A_UI_BASE;
    const U_BACK = 0x81;
    const U_SELECT = 0x82;
    const U_MOVE = 0x83;
    const U_FIELD = 0x84;
    const U_STEP = 0x85;          // 준비·휴식 BACK: stepIdx = (stepIdx + 1) % 3
    const U_REORDER = 0x86;
    const U_END = 0x87;
    const U_PIN = 0x88;
    const U_PAUSE_MENU = 0x89;
    const U_HOME_MOVE = 0x8A;
    const U_GATE_MOVE = 0x8B;

    var _stack as ByteArray = new [3]b;
    var _cursors as ByteArray = new [3]b;
    var depth = 0;
    var home = 0;
    var gate = 0;
    var pinSlot = NO_IDX;
    var pinEx = NO_IDX;
    var pinSeconds = PIN_MIN_SEC;
    var menu as Array<Number> = new Array<Number>[8];
    var menuCount = 0;
    var slots as ByteArray = new [MAX_SLOTS]b;
    var slotCount = 0;
    var pinned = NO_IDX;
    var _target = NO_IDX;

    function overlay() as Number {
        return depth == 0 ? 0 : (_stack[depth - 1] & 0xFF);
    }

    function cursor() as Number {
        return depth == 0 ? 0 : (_cursors[depth - 1] & 0xFF);
    }

    function push(screen as Number) as Void {
        if (depth < 3) {
            _stack[depth] = screen;
            _cursors[depth] = 0;
            depth++;
        }
    }

    function pop() as Void {
        if (depth > 0) {
            depth--;
        }
    }

    function weight() as Boolean {
        return (SessionStore.buf[SessionStore.H_UIF] & UIF_WEIGHT) != 0;
    }

    function stepIdx() as Number {
        return (SessionStore.buf[SessionStore.H_UIF] & UIF_STEP_MASK) >> UIF_STEP_SHIFT;
    }

    // 3단 단위 순환 가능: 준비·휴식·시간 준비 + (중량 기구 또는 시간 종목).
    function canStep() as Boolean {
        var p = SessionCore.phase();
        return (p == PH_PREP || p == PH_TIMED_PREP || SessionCore.isRest(p))
            && (SessionCore.targetIsTimed() || Catalog.usesWeight(SessionCore.targetEx()));
    }

    // 화면 그룹: 준비(1) · 기록(2) · 휴식(3, RUNNING/OVERTIME/SLEEP 동일) · 기타(0).
    function _group(p as Number) as Number {
        if (p == PH_PREP || p == PH_TIMED_PREP) {
            return 1;
        }
        if (p == PH_IN_SET) {
            return 2;
        }
        return SessionCore.isRest(p) ? 3 : 0;
    }

    // 대상 세트 또는 화면 그룹이 바뀌면 포커스 해제 + 기구 기본 stepIdx (재개 직후는 저장값 유지).
    function sync(before as Number, loaded as Boolean, changed as Number) as Void {
        var p = SessionCore.phase();
        var target = SessionCore.target();
        if ((changed & (CM_PHASE | CM_CURSOR)) != 0 && !loaded && (_target != target || _group(before) != _group(p))) {
            var st = 0;
            if (target != NO_IDX) {
                st = WeightModel.defaultStepIdx(SessionCore.targetEx(), DualAnchor.kgOf(SessionCore.draft()));
            }
            SessionStore.p8(SessionStore.H_UIF, st << UIF_STEP_SHIFT);
        }
        _target = target;
        if (p == PH_IDLE || p >= PH_FINISHING) {
            depth = 0;
        }
    }

    function advanceHome(routine as Number) as Void {
        var r = Catalog.routineIndexOf(routine);
        if (r >= 0) {
            home = (r + 1) % Catalog.routineCount();
        }
    }

    function _add(code as Number) as Void {
        menu[menuCount] = code;
        menuCount++;
    }

    // 「설정」 (HOLD UP): 화면별 3~4개, 종목 전환 중복 0%. HOLD BACK 미지원이면 하단 「다른 종목 선택」 폴백.
    function openMenu() as Void {
        menuCount = 0;
        var p = SessionCore.phase();
        var rest = SessionCore.isRest(p);
        if (rest || p == PH_ALL_DONE) {
            var boost = SessionCore.undoBoosted();
            if (boost) { _add(A_UNDO_LAST); }
            var target = SessionCore.pinTargetSlot();
            var pin = SessionStore.h8(SessionStore.H_PIN_SLOT);
            if (rest && target < SessionStore.nSlots() && !Persistence.profileLocked && (pin == NO_IDX || pin == target)) {
                _add(U_PIN);
            }
            if (!boost && SessionCore.undoEligible()) { _add(A_UNDO_LAST); }
        } else if (SessionCore.targetIsWarmup()) {
            if (!Persistence.profileLocked) { _add(A_PIN_WARMUP); }
            _add(A_CANCEL_WARMUP);
        } else {
            if (SessionCore.canWarmup()) { _add(A_INSERT_SET); }
            if (p == PH_PREP || (p >= PH_IN_SET && p <= PH_TIMED_DONE && p != PH_TIMED_RUNNING)) { _add(A_END_EXERCISE); }
        }
        _add(U_END);
        if (!RawHold.enabled && (p == PH_PREP || p == PH_IN_SET || p == PH_TIMED_PREP || rest) && _collectSlots()) {
            _add(U_REORDER);
        }
        push(MENU);
    }

    // 종목 전환 후보: 직전 미완료 종목 ★ 1번 핀 + slotOrder 순 미완료 종목 (현재 제외).
    function _collectSlots() as Boolean {
        var current = SessionStore.curSlot();
        var candidate = SessionStore.h8(SessionStore.H_SWITCHED);
        slotCount = 0;
        pinned = NO_IDX;
        if (candidate < SessionStore.nSlots() && candidate != current && SessionStore.slotHasPending(candidate)) {
            pinned = candidate;
            slots[slotCount] = candidate;
            slotCount++;
        }
        for (var i = 0; i < SessionStore.nSlots(); i++) {
            var s = SessionStore.orderAt(i);
            if (s != current && s != pinned && SessionStore.slotHasPending(s)) {
                slots[slotCount] = s;
                slotCount++;
            }
        }
        return slotCount > 0;
    }

    function openReorder() as Boolean {
        if (!_collectSlots()) {
            return false;
        }
        push(REORDER);
        return true;
    }

    function openPin() as Void {
        pinSlot = SessionCore.pinTargetSlot();
        pinEx = SessionStore.slEx(pinSlot);
        var sec = SessionStore.slRestSec(pinSlot);
        pinSeconds = MathUtil.iClamp(((sec + 7) / PIN_STEP_SEC) * PIN_STEP_SEC, PIN_MIN_SEC, PIN_MAX_SEC);
        push(PIN);
    }

    function action(code as Number, arg as Number) as Number {
        switch (code) {
            case U_HOME_MOVE:
                var n = Catalog.routineCount();
                if (n == 0) { return CM_CONSUMED; }
                home = (home + arg + n) % n;
                return CM_UI;
            case U_GATE_MOVE:
                gate = (gate + arg + 3) % 3;
                return CM_UI;
            case U_MENU:
                if (SessionCore.phase() == PH_IDLE) {
                    push(SETTINGS);
                    _cursors[depth - 1] = DualAnchor.mode;
                } else {
                    openMenu();
                }
                return CM_UI;
            case U_PAUSE_MENU:
                var m = SessionCore.dispatch(A_TIMED_PAUSE, 0);
                openMenu();
                return m | CM_UI;
            case U_BACK:
                pop();
                return CM_UI;
            case U_MOVE:
                return _move(arg);
            case U_SELECT:
                return _select();
            case U_FIELD:
                // SCR_WORK: [무게] ↔ [↕회] 1클릭 전환 (무게 기구만).
                if (SessionCore.phase() == PH_IN_SET && Catalog.usesWeight(SessionCore.targetEx())) {
                    return _setFlags(SessionStore.h8(SessionStore.H_UIF) ^ UIF_WEIGHT);
                }
                return CM_CONSUMED;
            case U_STEP:
                if (canStep()) {
                    var f = SessionStore.h8(SessionStore.H_UIF);
                    return _setFlags((f & ~UIF_STEP_MASK) | (((stepIdx() + 1) % 3) << UIF_STEP_SHIFT));
                }
                return CM_CONSUMED;
            case U_REORDER:
                return openReorder() ? CM_UI : CM_CONSUMED;
            case U_PIN:
                openPin();
                return CM_UI;
            case U_END:
                // 설정 「운동 종료」: 완료 0개여도 비파괴 종료 확인만 연다 (docs/10 §1-2).
                push(CONFIRM);
                return CM_UI;
        }
        return CM_CONSUMED;
    }

    // 순수 UI 플래그 (단위 순환·포커스): 1.2KB 저장을 예약하지 않는다 (CM_UIF → 다음 저장·숨김에 동반, W2D).
    function _setFlags(flags as Number) as Number {
        if (flags == (SessionStore.buf[SessionStore.H_UIF] & 0xFF)) {
            return CM_CONSUMED;
        }
        SessionStore.buf[SessionStore.H_UIF] = flags;
        return CM_UI | CM_UIF;
    }

    // dir 부호는 Keymap.argument 가 정한다: PIN 은 휴식초 증감, 목록은 커서 인덱스 증감.
    function _move(dir as Number) as Number {
        var screen = overlay();
        if (screen == PIN) {
            var sec = MathUtil.iClamp(pinSeconds + dir * PIN_STEP_SEC, PIN_MIN_SEC, PIN_MAX_SEC);
            if (sec == pinSeconds) { return CM_CONSUMED; }
            pinSeconds = sec;
        } else {
            var count = screen == MENU ? menuCount : (screen == REORDER ? slotCount : (screen == SETTINGS ? 3 : 2));
            _cursors[depth - 1] = (cursor() + dir + count) % count;
        }
        return CM_UI;
    }

    function _select() as Number {
        var screen = overlay();
        var k = cursor();
        if (screen == SETTINGS) {
            pop();
            return CM_UI | SessionCore.dispatch(A_SET_SETTING, (SETTING_ANCHOR << 16) | k);
        }
        if (screen == MENU) {
            var code = menu[k];
            if (code == U_END && SessionStore.seq() == 0) {
                return Lifecycle.discard();   // 메뉴 「운동 종료」 선택 자체가 확인: 기록 0 → 저장 없이 폐기
            }
            if (code == U_END || code == U_REORDER || code == U_PIN) {
                return action(code, 0);
            }
            pop();
            return CM_UI | (code >= A_UI_BASE ? action(code, 0)
                : SessionCore.dispatch(code, code == A_INSERT_SET ? KIND_WARMUP : 0));
        }
        if (screen == PIN) {
            depth = 0;
            return CM_UI | SessionCore.dispatch(A_REST_PIN, (pinSlot << 16) | pinSeconds);
        }
        if (screen == REORDER) {
            depth = 0;
            return CM_UI | SessionCore.dispatch(A_MOVE_NEXT, Bytes.u8(slots, k));
        }
        pop();
        return CM_UI | (k == 0 ? Lifecycle.action(A_FINISH_SESSION, 0) : 0);
    }
}
