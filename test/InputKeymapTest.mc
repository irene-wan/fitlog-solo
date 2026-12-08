import Toybox.Lang;
import Toybox.Test;
import Toybox.WatchUi;

module InputKeymapTest {
    (:test, :suiteF)
    function reservedAndHoldAlternatives(logger as Test.Logger) as Boolean {
        Fixture.reset();
        for (var phase = PH_IDLE; phase <= PH_FINISHED; phase++) {
            for (var overlay = 0; overlay <= ViewModel.CONFIRM; overlay++) {
                if (ViewModel.keyAction(ViewModel.HOLD_DOWN, phase, overlay, false, false) != A_NONE
                    || ViewModel.keyAction(ViewModel.HOLD_START, phase, overlay, false, false) != A_NONE
                    || ViewModel.keyAction(ViewModel.LIGHT, phase, overlay, false, true) != A_NONE
                    || ViewModel.keyAction(ViewModel.HOLD_DOWN, phase, overlay, true, true) != A_NONE) {
                    return false;
                }
            }
        }
        Fixture.start(Fixture.BAR, 900, 8, 2);
        if (InputAdapter.enabled || ViewModel.current(ViewModel.HOLD_START) != A_NONE
            || ViewModel.current(ViewModel.HOLD_BACK) != ViewModel.U_REORDER || ViewModel.current(ViewModel.MENU_KEY) != ViewModel.U_MENU) {
            return false;
        }
        ViewModel.openMenu();
        return ViewModel.menu[0] == A_INSERT_SET && ViewModel.menu[3] == ViewModel.U_END
            && ViewModel.menu[4] == ViewModel.U_REORDER && ViewModel.menuCount == 5;
    }

    (:test, :suiteF)
    function rawGuardsAndDuplicate(logger as Test.Logger) as Boolean {
        Fixture.reset();
        InputAdapter.begin(ViewModel.BACK);
        Fixture.at(499);
        if (InputAdapter.release(ViewModel.BACK) != ViewModel.BACK || !InputAdapter.blocks(ViewModel.BACK)) { return false; }
        Fixture.at(750);
        if (InputAdapter.blocks(ViewModel.BACK)) { return false; }
        InputAdapter.begin(ViewModel.BACK);
        InputAdapter.other(0);
        if (InputAdapter.release(ViewModel.BACK) != 0) { return false; }
        InputAdapter.begin(ViewModel.BACK);
        InputAdapter.cancel(); // hide or show
        if (InputAdapter.release(ViewModel.BACK) != 0) { return false; }
        InputAdapter.begin(ViewModel.BACK);
        Fixture.at(1300);
        if (InputAdapter.due() != ViewModel.HOLD_BACK || InputAdapter.due() != 0 || !InputAdapter.blocks(ViewModel.BACK)
            || InputAdapter.release(ViewModel.BACK) != 0 || !InputAdapter.blocks(ViewModel.BACK)) { return false; }
        InputAdapter.begin(ViewModel.BACK);
        Fixture.at(4350);
        if (InputAdapter.due() != 0 || InputAdapter.key != 0 || !InputAdapter.blocks(ViewModel.BACK)
            || InputAdapter.release(ViewModel.BACK) != 0) { return false; }
        InputAdapter.begin(ViewModel.BACK);
        Fixture.at(4890);   // 540ms: BACK 임계 550 미만 → 짧은 BACK (실기기 탭 최대 451ms)
        if (InputAdapter.release(ViewModel.BACK) != ViewModel.BACK) { return false; }
        InputAdapter.begin(ViewModel.BACK);
        Fixture.at(5450);
        return InputAdapter.release(ViewModel.BACK) == ViewModel.HOLD_BACK && InputAdapter.blocks(ViewModel.BACK);
    }

    function _ev(a as InputAdapter, k as WatchUi.Key, down as Boolean) as Boolean {
        var e = new WatchUi.KeyEvent(k, down ? WatchUi.PRESS_TYPE_DOWN : WatchUi.PRESS_TYPE_UP);
        return down ? a.onKeyPressed(e) : a.onKeyReleased(e);
    }

    // PREP 에서 raw 키 k 를 누르고 hold ms 경과 → 홀드 발화 여부 확인.
    (:suiteF)
    function _hold(k as WatchUi.Key, hold as Number, code as Number) as InputAdapter? {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        Persistence.loaded = true;
        InputAdapter.enabled = true;
        var a = new InputAdapter();
        Fixture.at(0);
        _ev(a, k, true);
        Fixture.at(hold);
        return InputAdapter.due() == code ? a : null;
    }

    // FR55 FW 11.03: HOLD BACK 뒤 onKeyReleased(5) 미전달 → 다음 BACK 탭(오버레이 닫기)이 즉시 통과.
    // v0: 300ms 뒤, v1: DOWN 뒤, v2: STUCK_MS 정리 뒤.
    (:test, :suiteF)
    function fr55HoldBackWithoutRelease(logger as Test.Logger) as Boolean {
        for (var v = 0; v < 3; v++) {
            var a = _hold(WatchUi.KEY_ESC, 560, ViewModel.HOLD_BACK);
            if (a == null) { return false; }
            ViewModel.openMenu();   // REORDER 처럼 HOLD_BACK == A_NONE 인 오버레이
            if (v == 1) { _ev(a, WatchUi.KEY_DOWN, true); a.onNextPage(); }
            if (v == 2) { Fixture.at(3100); InputAdapter.due(); }
            Fixture.at(v == 2 ? 3400 : 860);
            _ev(a, WatchUi.KEY_ESC, true);
            a.onBack();
            if (ViewModel.overlay() != 0) { return false; }
        }
        return true;
    }

    // 시뮬레이터: 홀드 발화 뒤 늦은 onKeyReleased + 잔여 onBack/onSelect 는 짧은 입력으로 중복 발화 금지.
    // W2D: BACK 누름 즉시 U_STEP 미리보기(0→1)가 보이지만 홀드로 판명되면 원복 — 저장 표시 0.
    (:test, :suiteF)
    function lateReleaseNoDuplicate(logger as Test.Logger) as Boolean {
        var a = _hold(WatchUi.KEY_ESC, 560, ViewModel.HOLD_BACK);
        if (a == null || Dispatcher.pendingKey != ViewModel.BACK || ViewModel.stepIdx() != 1) { return false; }
        Fixture.at(900);
        if (!_ev(a, WatchUi.KEY_ESC, false)) { return false; }
        a.onBack();
        return ViewModel.stepIdx() == 0 && Dispatcher.pendingKey == 0 && !Persistence.uiDirty && !Persistence.dirty;
    }

    // W2D 누름 즉시 반응: UP/DOWN/BACK 은 onKeyPressed 에서 값이 바뀌고(확정 전 저장 상태 무변경),
    // behavior·짧은 뗌 = 확정(중복 0) · onMenu/behavior 없는 뗌/숨김 = 무손실 원복.
    (:suiteF)
    function _armed() as InputAdapter {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.PLATE, 1000, 10, 2);
        Persistence.loaded = true;
        InputAdapter.enabled = true;
        _quiet();
        return new InputAdapter();
    }

    (:suiteF)
    function _quiet() as Void {
        Persistence.dirty = false;
        Persistence.uiDirty = false;
        Scheduler.clear(Scheduler.S_FLUSH);
        writeU32(SessionCore.buf, SessionCore.H_LASTMUT, 0);
    }

    (:suiteF)
    function _untouched() as Boolean {
        return !Persistence.dirty && !Persistence.uiDirty && !Scheduler.isActive(Scheduler.S_FLUSH)
            && readU32(SessionCore.buf, SessionCore.H_LASTMUT) == 0;
    }

    (:suiteF)
    function _kg() as Number {
        return DualAnchor.kgOf(SessionCore.draft());
    }

    (:test, :suiteF)
    function pressPreviewConfirmOnBehavior(logger as Test.Logger) as Boolean {
        var a = _armed();
        Fixture.at(100);
        if (_ev(a, WatchUi.KEY_UP, true)) { return false; }   // behavior 는 그대로 온다 (확정 신호)
        if (_kg() != 1100 || Dispatcher.pendingKey != ViewModel.UP || !_untouched()) { return false; }
        Fixture.at(245);
        if (!a.onPreviousPage() || _kg() != 1100 || Dispatcher.pendingKey != 0) { return false; }   // 중복 적용 0
        if (!Persistence.dirty || !Scheduler.isActive(Scheduler.S_FLUSH)
            || readU32(SessionCore.buf, SessionCore.H_LASTMUT) == 0) { return false; }
        _ev(a, WatchUi.KEY_UP, false);
        // DOWN 도 같은 경로 (숫자 = UP 증가 / DOWN 감소).
        Fixture.at(400);
        _ev(a, WatchUi.KEY_DOWN, true);
        if (_kg() != 1000) { return false; }
        a.onNextPage();
        _ev(a, WatchUi.KEY_DOWN, false);
        return _kg() == 1000 && Dispatcher.pendingKey == 0;
    }

    (:test, :suiteF)
    function holdUpRollsBackThenMenu(logger as Test.Logger) as Boolean {
        var a = _armed();
        Fixture.at(100);
        _ev(a, WatchUi.KEY_UP, true);
        if (_kg() != 1100) { return false; }
        Fixture.at(722);   // FR55: HOLD UP → onMenu ~622ms
        a.onMenu();
        if (_kg() != 1000 || ViewModel.overlay() != ViewModel.MENU || !_untouched()) { return false; }
        a.onPreviousPage();   // 혹시 오는 늦은 behavior: 무시 (메뉴 커서·무게 불변)
        _ev(a, WatchUi.KEY_UP, false);
        if (_kg() != 1000 || ViewModel.cursor() != 0 || !_untouched()) { return false; }
        // behavior 없이 뗌 (OS 소비) → 원복.
        ViewModel.depth = 0;
        Fixture.at(2000);
        _ev(a, WatchUi.KEY_DOWN, true);
        if (_kg() != 900) { return false; }
        _ev(a, WatchUi.KEY_DOWN, false);
        if (_kg() != 1000 || Dispatcher.pendingKey != 0 || !_untouched()) { return false; }
        // 결정 키는 확정값만 본다: 홀드 UP 미리보기 중 START 누름 → 원복 + 늦은 onPreviousPage 무시.
        Fixture.at(2200);
        _ev(a, WatchUi.KEY_UP, true);
        _ev(a, WatchUi.KEY_ENTER, true);
        if (_kg() != 1000 || Dispatcher.pendingKey != 0 || !a.onPreviousPage() || _kg() != 1000) { return false; }
        // Codex P0: 이어하기 게이트(UP 1칸 = 이어하기→폐기)에서 홀드 UP + START → 폐기 절대 불가 (게이트는 미리보기 금지).
        SessionCore.gatePending = true;
        _ev(a, WatchUi.KEY_UP, true);
        _ev(a, WatchUi.KEY_ENTER, true);
        return ViewModel.gate == 0 && Dispatcher.pendingKey == 0 && a.onSelect() && !Persistence.discarding
            && SessionCore.buf[SessionCore.H_KIND] != SK_EMPTY;
    }

    // BACK 짧은 탭 = 누름에서 단위 순환 즉시 · 뗌에서 확정. 순수 UI 플래그 → 1.2KB 저장 예약 0 (숨김에 동반).
    // 숨김 시 미확정 누름은 원복된 값으로 저장된다.
    (:test, :suiteF)
    function backPreviewNoSaveAndHideRollback(logger as Test.Logger) as Boolean {
        var a = _armed();
        Fixture.at(100);
        if (!_ev(a, WatchUi.KEY_ESC, true) || ViewModel.stepIdx() != 1 || !_untouched()) { return false; }
        Fixture.at(300);
        if (!_ev(a, WatchUi.KEY_ESC, false)) { return false; }
        a.onBack();   // 중복 억제 (DUP_MS)
        if (ViewModel.stepIdx() != 1 || !Persistence.uiDirty || Persistence.dirty
            || Scheduler.isActive(Scheduler.S_FLUSH)) { return false; }
        // 숨김: 미확정 UP 은 원복 → UI 플래그는 이때 함께 저장.
        Dispatcher.visible = true;
        Fixture.at(1000);
        _ev(a, WatchUi.KEY_UP, true);
        if (_kg() != 1050) { return false; }   // 플레이트 stepIdx 1 = 5kg
        var writes = Persistence.fakeWrites;
        Dispatcher.hide();
        return _kg() == 1000 && Dispatcher.pendingKey == 0 && ViewModel.stepIdx() == 1
            && Persistence.fakeWrites > writes && !Persistence.uiDirty && !Persistence.dirty;
    }

    // HOLD START 삭제: raw START press 는 가로채지 않고(false) 홀드도 시작하지 않는다 → onSelect 즉시 1회 발화.
    (:test, :suiteF)
    function startFiresOnSelectImmediately(logger as Test.Logger) as Boolean {
        var a = _hold(WatchUi.KEY_ENTER, 620, 0);
        if (a == null || InputAdapter.key != 0 || _ev(a, WatchUi.KEY_ENTER, true)) { return false; }
        a.onSelect();
        if (SessionCore.phase() != PH_IN_SET || _ev(a, WatchUi.KEY_ENTER, false)) { return false; }
        return InputAdapter.due() == 0 && SessionCore.phase() == PH_IN_SET;
    }

    // 연타 병합: 키는 상태 + 더티 비트만, 화면 모델은 onUpdate 의 prepareFrame 1회. 운동 UP/DOWN/BACK 핫패스 fit 0회.
    // 일반 저장은 그리기 대기 · 최근 입력 1초 동안 양보한다.
    (:test, :suiteC)
    function coalescedFrameNoFitAndSaveYield(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.PLATE, 1000, 10, 2);
        Persistence.loaded = true;
        Dispatcher.visible = true;
        Dispatcher._framePending = false;
        Dispatcher._render(CM_ALL);
        Dispatcher.prepareFrame();
        Dispatcher.frameDrawn();
        var calls = TextCache.calls;
        Dispatcher.key(ViewModel.UP);
        Dispatcher.key(ViewModel.UP);
        Dispatcher.key(ViewModel.UP);
        if (!ViewModel.value.equals("100") || !Dispatcher._framePending) { return false; }
        Dispatcher.onSlot(Scheduler.S_FLUSH);
        Dispatcher.prepareFrame();
        if (!ViewModel.value.equals("130") || Persistence.fakeWrites != 0) { return false; }
        Dispatcher.key(ViewModel.BACK);
        Dispatcher.key(ViewModel.DOWN);
        Dispatcher.prepareFrame();
        Dispatcher.frameDrawn();
        var ok = ViewModel.value.equals("125") && ViewModel.badge.equals("5kg")
            && ViewModel.badgePill == ((64 << ViewModel.PILL_WIDTH_SHIFT) | PAL_FOCUS)
            && TextCache.calls == calls && !ViewModel._stepLabel(Fixture.BAR, 0).equals("1칸");
        Fixture.at(1100);
        Dispatcher.onSlot(Scheduler.S_FLUSH);
        Dispatcher.visible = false;
        return ok && Persistence.fakeWrites == 1;
    }

    // 준비·휴식 BACK 3단 순환(●○○) + 기본 stepIdx, SCR_WORK [무게]↔[↕회] + ARG_MIN_STEP 최소단위 고정.
    (:test, :suiteA)
    function stepCycleAndWorkMinStep(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.PLATE, 1000, 10, 2);
        Persistence.loaded = true;
        if (ViewModel.stepIdx() != 0 || ViewModel.argument(A_ADJ_WEIGHT, ViewModel.UP) != 1) { return false; }
        Dispatcher.key(ViewModel.UP);
        if (DualAnchor.kgOf(SessionCore.draft()) != 1100) { return false; }
        ViewModel.action(ViewModel.U_STEP, 0);
        if (ViewModel.stepIdx() != 1 || ViewModel.argument(A_ADJ_WEIGHT, ViewModel.DOWN) != -(1 | (1 << ARG_STEP_SHIFT))) { return false; }
        SessionCore.dispatch(A_ADJ_WEIGHT, ViewModel.argument(A_ADJ_WEIGHT, ViewModel.UP));
        ViewModel.action(ViewModel.U_STEP, 0);
        SessionCore.dispatch(A_ADJ_WEIGHT, ViewModel.argument(A_ADJ_WEIGHT, ViewModel.UP));
        ViewModel.action(ViewModel.U_STEP, 0);
        if (DualAnchor.kgOf(SessionCore.draft()) != 1175 || ViewModel.stepIdx() != 0) { return false; }
        ViewModel.action(ViewModel.U_STEP, 0);
        ViewModel.action(ViewModel.U_STEP, 0);   // stepIdx 2 (±2.5) 상태로 기록 진입
        Dispatcher.key(ViewModel.START);
        if (SessionCore.phase() != PH_IN_SET || ViewModel.weight() || ViewModel.stepIdx() != 0
            || ViewModel.current(ViewModel.UP) != A_ADJ_REPS) { return false; }
        Dispatcher.key(ViewModel.BACK);
        if (!ViewModel.weight() || ViewModel.current(ViewModel.UP) != A_ADJ_WEIGHT
            || ViewModel.argument(A_ADJ_WEIGHT, ViewModel.UP) != (1 | ARG_MIN_STEP)) { return false; }
        ViewModel.action(ViewModel.U_STEP, 0);   // 기록 화면은 단위 순환 없음
        Dispatcher.key(ViewModel.UP);
        if (DualAnchor.kgOf(SessionCore.draft()) != 1200 || ViewModel.stepIdx() != 0) { return false; }
        Dispatcher.key(ViewModel.BACK);
        if (ViewModel.weight() || ViewModel.current(ViewModel.UP) != A_ADJ_REPS) { return false; }
        // 탭 C 계약: 바벨 ±5→±10→±2.5 · 덤벨 ±1→±2→±5 · 핀 ±5→±10→±1 · 플레이트 ±10→±5→±2.5 (kg×10)
        if (Catalog.cycleStep(EQ_BARBELL, 0) != 50 || Catalog.cycleStep(EQ_BARBELL, 1) != 100 || Catalog.cycleStep(EQ_BARBELL, 2) != 25
            || Catalog.cycleStep(EQ_DUMBBELL, 0) != 10 || Catalog.cycleStep(EQ_DUMBBELL, 1) != 20 || Catalog.cycleStep(EQ_DUMBBELL, 2) != 50
            || Catalog.cycleStep(EQ_PIN, 0) != 50 || Catalog.cycleStep(EQ_PIN, 1) != 100 || Catalog.cycleStep(EQ_PIN, 2) != 10
            || Catalog.cycleStep(EQ_PLATE_HEAVY, 2) != 25 || Catalog.presetStep(EQ_BARBELL) != 25 || Catalog.presetStep(EQ_DUMBBELL) != 10
            || Catalog.presetStep(EQ_PIN) != 10 || !ViewModel._stepLabel(Fixture.BAR, 0).equals("5kg")) { return false; }
        // 미설정 바벨: 기본 ±10, DOWN 증가 금지, 첫 UP = 빈봉 20kg
        Fixture.reset();
        Fixture.start(Fixture.BAR, KG_UNSET, 8, 2);
        if (Catalog.cycleStep(EQ_BARBELL, ViewModel.stepIdx()) != 100
            || SessionCore.dispatch(A_ADJ_WEIGHT, ViewModel.argument(A_ADJ_WEIGHT, ViewModel.DOWN)) != CM_CONSUMED) {
            return false;
        }
        SessionCore.dispatch(A_ADJ_WEIGHT, ViewModel.argument(A_ADJ_WEIGHT, ViewModel.UP));
        if (DualAnchor.kgOf(SessionCore.draft()) != 200) { return false; }
        SessionCore.dispatch(A_ADJ_WEIGHT, ViewModel.argument(A_ADJ_WEIGHT, ViewModel.UP));
        if (DualAnchor.kgOf(SessionCore.draft()) != 300) { return false; }
        Fixture.start(Fixture.PIN, KG_UNSET, 8, 1);
        if (Catalog.cycleStep(EQ_PIN, ViewModel.stepIdx()) != 50) { return false; }
        Fixture.start(Fixture.BODY, 0, 12, 1);
        return ViewModel.current(ViewModel.UP) == A_ADJ_REPS && !ViewModel.canStep()
            && ViewModel.action(ViewModel.U_STEP, 0) == CM_CONSUMED && _splitX(3005, true) == 174
            && _splitX(400, true) == 129 && _splitX(8, false) == 113 && ViewModel._stepLabel(Fixture.BAR, -1).equals("2.5kg");
    }

    // docs/15 §1-2 splitX (O(1) 정수식): 숫자 RIGHT 경계. 「300.5」 158px 은 174 로 고정, 「40 kg」 129, 「8 회」 113.
    (:suiteA)
    function _splitX(v as Number, weight as Boolean) as Number {
        ViewModel._bigNumber(v, weight);
        return ViewModel.unitX;
    }
}
