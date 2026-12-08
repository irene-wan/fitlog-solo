// ui/mc — 오버레이 스택 · 포커스/3단 단위 · 2원화 설정 메뉴 (docs/10 v2.4 §1-2). 도메인 불변.
import Toybox.Lang;

module ViewModel {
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
    const U_COUNT = 0x8E;
    const U_ADJUST = 0x8F;
    const U_COMMIT = 0x90;

    var _stack as ByteArray = new [3]b;
    var _cursors as ByteArray = new [3]b;
    var depth = 0;
    var home = 0;
    var gate = 0;
    var pinSlot = NO_IDX;
    var pinEx = NO_IDX;
    var pinSeconds = PIN_MIN_SEC;
    var menu as ByteArray = new [8]b;
    var menuCount = 0;
    var slots as ByteArray = new [MAX_SLOTS]b;
    var slotCount = 0;
    var pinned = NO_IDX;
    var _target = NO_IDX;

    function overlay() as Number {
        return depth == 0 ? 0 : _stack[depth - 1];
    }

    function cursor() as Number {
        return depth == 0 ? 0 : _cursors[depth - 1];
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

    (:testSupport)
    function weight() as Boolean {
        return (SessionCore.buf[SessionCore.H_UIF] & UIF_WEIGHT) != 0;
    }

    function stepIdx() as Number {
        return (SessionCore.buf[SessionCore.H_UIF] & UIF_STEP_MASK) >> UIF_STEP_SHIFT;
    }

    // 3단 단위 순환 가능: 준비·휴식·시간 준비 + (중량 기구 또는 시간 종목) = 맨몸 외 전부
    // (Catalog.load 가 「초 단위 ⇔ EQ_TIMED」를 강제, 대상 없음 = 맨몸 취급).
    function canStep() as Boolean {
        var p = SessionCore.phase();
        return (p == PH_PREP || p == PH_TIMED_PREP || SessionCore.isRest(p))
            && Catalog.equip(SessionCore.targetEx()) != EQ_BODYWEIGHT;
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
                st = Catalog.defaultStepIdx(SessionCore.targetEx(), DualAnchor.kgOf(SessionCore.draft()));
            }
            SessionCore.buf[SessionCore.H_UIF] = st << UIF_STEP_SHIFT;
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

    // Each byte is an optional action, in display order. Zero skips the row.
    function _menuRows(actions as Number) as Void {
        var n = menuCount;
        for (; actions != 0; actions >>= 8) {
            var code = actions & 0xFF;
            if (code != 0) { menu[n] = code; n++; }
        }
        menuCount = n;
    }

    // 「설정」 (HOLD UP): 화면별 3~4개, 종목 전환 중복 0%. HOLD BACK 미지원이면 하단 「다른 종목 선택」 폴백.
    function openMenu() as Void {
        menuCount = 0;
        var p = SessionCore.phase();
        var rest = SessionCore.isRest(p);
        if (rest || p == PH_ALL_DONE) {
            var boost = SessionCore.undoBoosted();
            var target = SessionCore.pinTargetSlot();
            var pin = SessionCore.buf[SessionCore.H_PIN_OWNER];
            var canPin = rest && target < SessionCore.buf[SessionCore.H_NSLOTS] && !Persistence.profileLocked
                && (pin == NO_IDX || pin == SessionCore.slotByte(target, SessionCore.SR_EX));
            _menuRows((boost ? A_UNDO_LAST : 0) | (canPin ? U_PIN << 8 : 0)
                | (!boost && SessionCore.undoEligible() ? A_UNDO_LAST << 16 : 0));
        } else if (SessionCore.targetIsWarmup()) {
            _menuRows((Persistence.profileLocked ? 0 : A_PIN_WARMUP) | A_CANCEL_WARMUP << 8);
        } else {
            var canSkip = p >= PH_PREP && p <= PH_TIMED_DONE && p != PH_TIMED_RUNNING;
            _menuRows((SessionCore.canWarmup() ? A_INSERT_SET : 0) | (canSkip ? A_END_EXERCISE << 8 : 0));
        }
        var canReorder = !InputAdapter.enabled && (p >= PH_PREP && p <= PH_TIMED_PREP || rest || p == PH_ALL_DONE);
        _menuRows((SessionCore.target() != NO_IDX ? U_COUNT : 0) | U_END << 8 | (canReorder ? U_REORDER << 16 : 0));
        push(MENU);
    }

    // 종목 전환 후보: 직전 미완료 종목 ★ 1번 핀 + slotOrder 순 미완료 종목 (현재 제외).
    function openReorder() as Boolean {
        var header = SessionCore.buf;
        var store = SessionCore;
        var current = header[SessionCore.H_CURSLOT];
        var candidate = header[SessionCore.H_SWITCHED];
        var ns = header[SessionCore.H_NSLOTS];
        var out = slots;
        var n = 0;
        if (candidate < ns && candidate != current && store.firstPendingOf(candidate) != NO_IDX) {
            out[0] = candidate;
            n = 1;
        } else {
            candidate = NO_IDX;
        }
        pinned = candidate;
        for (var i = 0; i < ns; i++) {
            var s = header[SessionCore.ORDER_OFF + i];
            if (s != current && s != candidate && store.firstPendingOf(s) != NO_IDX) {
                out[n] = s;
                n++;
            }
        }
        slotCount = n;
        push(REORDER);
        return true;
    }

    function openPin() as Void {
        pinSlot = SessionCore.pinTargetSlot();
        pinEx = SessionCore.slotByte(pinSlot, SessionCore.SR_EX);
        var sec = SessionCore.slRestSec(pinSlot);
        pinSeconds = clampInt(((sec + 7) / PIN_STEP_SEC) * PIN_STEP_SEC, PIN_MIN_SEC, PIN_MAX_SEC);
        push(PIN);
    }

    function action(code as Number, arg as Number) as Number {
        // dir 부호는 ViewModel.argument 가 정한다: PIN 은 휴식초 증감, 목록은 커서 인덱스 증감.
        if (code == U_MOVE) {
            var screen = overlay();
            if (screen == PIN) {
                var sec = clampInt(pinSeconds + arg * PIN_STEP_SEC, PIN_MIN_SEC, PIN_MAX_SEC);
                if (sec == pinSeconds) { return CM_CONSUMED; }
                pinSeconds = sec;
            } else {
                var count = rowCount(screen);
                _cursors[depth - 1] = (cursor() + arg + count) % count;
            }
            return CM_UI;
        }
        if (code == U_STEP) {
            if (canStep()) {
                // 순수 UI 플래그 (단위 순환·포커스): 1.2KB 저장을 예약하지 않는다 (CM_UIF → 다음 저장·숨김에 동반, W2D).
                var b = SessionCore.buf;
                b[SessionCore.H_UIF] = (b[SessionCore.H_UIF] & ~UIF_STEP_MASK) | (((stepIdx() + 1) % 3) << UIF_STEP_SHIFT);
                return CM_UI | CM_UIF;
            }
            return CM_CONSUMED;
        }
        if (code == U_FIELD) {
            // SCR_WORK: [무게] ↔ [↕회] 1클릭 전환 (무게 기구만).
            if (SessionCore.phase() == PH_IN_SET && Catalog.usesWeight(SessionCore.targetEx())) {
                var b = SessionCore.buf;
                b[SessionCore.H_UIF] = b[SessionCore.H_UIF] ^ UIF_WEIGHT;
                return CM_UI | CM_UIF;
            }
            return CM_CONSUMED;
        }
        if (code == U_HOME_MOVE) {
            var n = Catalog.routineCount();
            if (n == 0) { return CM_CONSUMED; }
            home = (home + arg + n + 2) % (n + 2);
            return CM_UI;
        }
        if (code == U_GATE_MOVE) {
            gate = (gate + arg + 3) % 3;
            return CM_UI;
        }
        if (code == U_ADJUST) {
            var edited = SessionCore.editCount(arg);
            if (edited < 0) { return Dispatcher.discard(); }
            if ((edited & CM_UI) != 0) { depth = 0; }
            return edited;
        }
        if (code == U_SELECT) {
            return _select();
        }
        if (code == U_BACK) {
            if (overlay() == ADD || overlay() == SWAP) {
                Catalog.pruneNames();
                TextCache.clear();
            }
            pop();
            return CM_UI;
        }
        if (code == U_MENU) {
            if (SessionCore.phase() == PH_IDLE) {
                push(SETTINGS);
                _cursors[depth - 1] = DualAnchor.mode;
            } else {
                openMenu();
            }
            return CM_UI;
        }
        if (code == U_PAUSE_MENU) {
            var m = SessionCore.apply(A_TIMED_PAUSE, 0);
            openMenu();
            return m | CM_UI;
        }
        if (code == U_COMMIT) {
            return commitRoutine();
        }
        if (code == U_REORDER) {
            depth = 0;
            openReorder();
        } else if (code == U_PIN) {
            openPin();
        } else if (code == U_COUNT || code == U_END) {
            // 설정 「운동 종료」: 완료 0개여도 비파괴 종료 확인만 연다 (docs/10 §1-2).
            push(code == U_COUNT ? COUNT : CONFIRM);
        } else {
            return CM_CONSUMED;
        }
        return CM_UI;
    }

    function rowCount(screen as Number) as Number {
        if (screen == HOME_ROWS) { return Catalog.routineCount() + 2; }
        if (screen == MENU) { return menuCount; }
        if (screen == REORDER) { return slotCount + (SessionCore.target() == NO_IDX ? 1 : 2); }
        if (screen == GROUP) { return 6; }
        if (screen == SWAP || screen == ADD) { return Catalog.choiceCount; }
        return screen == SETTINGS || screen == RESUME_ROWS ? 3 : 2;
    }

    function _select() as Number {
        var screen = overlay();
        var k = cursor();
        if (screen == SETTINGS) {
            pop();
            return CM_UI | SessionCore.apply(A_SET_SETTING, (SETTING_ANCHOR << 16) | k);
        }
        if (screen == MENU) {
            var code = menu[k];
            if (code == U_END && SessionCore.buf[SessionCore.H_SEQ] == 0) {
                return Dispatcher.discard();   // 메뉴 「운동 종료」 선택 자체가 확인: 기록 0 → 저장 없이 폐기
            }
            if (code == U_END || code == U_REORDER || code == U_PIN) {
                return action(code, 0);
            }
            pop();
            return CM_UI | (code >= A_UI_BASE ? action(code, 0)
                : SessionCore.apply(code, code == A_INSERT_SET ? KIND_WARMUP : 0));
        }
        if (screen == PIN) {
            depth = 0;
            return CM_UI | SessionCore.apply(A_REST_PIN, (pinSlot << 16) | pinSeconds);
        }
        if (screen == COUNT) {
            depth = 0;
            return CM_UI;
        }
        if (screen == GROUP) {
            Catalog.group = Catalog.orderedGroup(k);
            Scheduler.queueTask(Scheduler.EDIT, Dispatcher.LOAD_GROUP);
            return CM_UI;
        }
        if (screen == SWAP || screen == ADD) {
            var job = screen == SWAP ? Dispatcher.APPLY_SWAP : Dispatcher.APPLY_ADD;
            Scheduler.queueTask(Scheduler.EDIT, job | Catalog.choices[k]);
            return CM_UI;
        }
        if (screen == REORDER) {
            if (k >= slotCount) {
                if (k == slotCount && SessionCore.target() != NO_IDX) {
                    Scheduler.queueTask(Scheduler.EDIT, Dispatcher.LOAD_SWAP);
                } else { push(GROUP); }
                return CM_UI;
            }
            depth = 0;
            return CM_UI | SessionCore.apply(A_MOVE_NEXT, slots[k]);
        }
        pop();
        return CM_UI | (k == 0 ? Dispatcher.action(A_FINISH_SESSION, 0) : 0);
    }

    const SWAP = 6;
    const GROUP = 7;
    const ADD = 8;
    const COUNT = 9;

    function commitRoutine() as Number {
        var row = SessionCore.routineCandidate;
        if (row == null || Persistence.profileLocked || Persistence.routineUpdate != null) { return CM_CONSUMED; }
        Persistence.routineUpdate = row;
        Scheduler.setEarliest(Scheduler.S_FLUSH, Scheduler.MIN_DELAY);
        SessionCore.routineCandidate = null;
        return CM_UI;
    }
}
