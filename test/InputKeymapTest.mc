import Toybox.Lang;
import Toybox.Test;
import Toybox.WatchUi;

module InputKeymapTest {
    (:test, :suiteL)
    function reservedAndHoldAlternatives(logger as Test.Logger) as Boolean {
        Fixture.reset();
        for (var phase = PH_IDLE; phase <= PH_FINISHED; phase++) {
            for (var overlay = 0; overlay <= UiState.CONFIRM; overlay++) {
                if (Keymap.action(Keymap.HOLD_DOWN, phase, overlay, false, false) != A_NONE
                    || Keymap.action(Keymap.HOLD_START, phase, overlay, false, false) != A_NONE
                    || Keymap.action(Keymap.LIGHT, phase, overlay, false, true) != A_NONE
                    || Keymap.action(Keymap.HOLD_DOWN, phase, overlay, true, true) != A_NONE) {
                    return false;
                }
            }
        }
        Fixture.start(Fixture.BAR, 900, 8, 2);
        if (RawHold.enabled || Keymap.current(Keymap.HOLD_START) != A_NONE
            || Keymap.current(Keymap.HOLD_BACK) != UiState.U_REORDER || Keymap.current(Keymap.MENU) != UiState.U_MENU) {
            return false;
        }
        UiState.openMenu();
        return UiState.menu[0] == A_INSERT_SET && UiState.menu[3] == UiState.U_END
            && UiState.menu[4] == UiState.U_REORDER && UiState.menuCount == 5;
    }

    (:test, :suiteL)
    function rawGuardsAndDuplicate(logger as Test.Logger) as Boolean {
        Fixture.reset();
        RawHold.begin(Keymap.BACK);
        Fixture.at(499);
        if (RawHold.release(Keymap.BACK) != Keymap.BACK || !RawHold.blocks(Keymap.BACK)) { return false; }
        Fixture.at(750);
        if (RawHold.blocks(Keymap.BACK)) { return false; }
        RawHold.begin(Keymap.BACK);
        RawHold.other(0);
        if (RawHold.release(Keymap.BACK) != 0) { return false; }
        RawHold.begin(Keymap.BACK);
        RawHold.cancel(); // hide or show
        if (RawHold.release(Keymap.BACK) != 0) { return false; }
        RawHold.begin(Keymap.BACK);
        Fixture.at(1300);
        if (RawHold.due() != Keymap.HOLD_BACK || RawHold.due() != 0 || !RawHold.blocks(Keymap.BACK)
            || RawHold.release(Keymap.BACK) != 0 || !RawHold.blocks(Keymap.BACK)) { return false; }
        RawHold.begin(Keymap.BACK);
        Fixture.at(4350);
        if (RawHold.due() != 0 || RawHold.key != 0 || !RawHold.blocks(Keymap.BACK)
            || RawHold.release(Keymap.BACK) != 0) { return false; }
        RawHold.begin(Keymap.BACK);
        Fixture.at(4890);   // 540ms: BACK 임계 550 미만 → 짧은 BACK (실기기 탭 최대 451ms)
        if (RawHold.release(Keymap.BACK) != Keymap.BACK) { return false; }
        RawHold.begin(Keymap.BACK);
        Fixture.at(5450);
        return RawHold.release(Keymap.BACK) == Keymap.HOLD_BACK && RawHold.blocks(Keymap.BACK);
    }

    function _ev(a as InputAdapter, k as WatchUi.Key, down as Boolean) as Boolean {
        var e = new WatchUi.KeyEvent(k, down ? WatchUi.PRESS_TYPE_DOWN : WatchUi.PRESS_TYPE_UP);
        return down ? a.onKeyPressed(e) : a.onKeyReleased(e);
    }

    // PREP 에서 raw 키 k 를 누르고 hold ms 경과 → 홀드 발화 여부 확인.
    (:suiteL)
    function _hold(k as WatchUi.Key, hold as Number, code as Number) as InputAdapter? {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        Preloader.loaded = true;
        RawHold.enabled = true;
        var a = new InputAdapter();
        Fixture.at(0);
        _ev(a, k, true);
        Fixture.at(hold);
        return RawHold.due() == code ? a : null;
    }

    // FR55 FW 11.03: HOLD BACK 뒤 onKeyReleased(5) 미전달 → 다음 BACK 탭(오버레이 닫기)이 즉시 통과.
    // v0: 300ms 뒤, v1: DOWN 뒤, v2: STUCK_MS 정리 뒤.
    (:test, :suiteL)
    function fr55HoldBackWithoutRelease(logger as Test.Logger) as Boolean {
        for (var v = 0; v < 3; v++) {
            var a = _hold(WatchUi.KEY_ESC, 560, Keymap.HOLD_BACK);
            if (a == null) { return false; }
            UiState.openMenu();   // REORDER 처럼 HOLD_BACK == A_NONE 인 오버레이
            if (v == 1) { _ev(a, WatchUi.KEY_DOWN, true); a.onNextPage(); }
            if (v == 2) { Fixture.at(3100); RawHold.due(); }
            Fixture.at(v == 2 ? 3400 : 860);
            _ev(a, WatchUi.KEY_ESC, true);
            a.onBack();
            if (UiState.overlay() != 0) { return false; }
        }
        return true;
    }

    // 시뮬레이터: 홀드 발화 뒤 늦은 onKeyReleased + 잔여 onBack/onSelect 는 짧은 입력으로 중복 발화 금지.
    // W2D: BACK 누름 즉시 U_STEP 미리보기(0→1)가 보이지만 홀드로 판명되면 원복 — 저장 표시 0.
    (:test, :suiteL)
    function lateReleaseNoDuplicate(logger as Test.Logger) as Boolean {
        var a = _hold(WatchUi.KEY_ESC, 560, Keymap.HOLD_BACK);
        if (a == null || Dispatcher.pendingKey != Keymap.BACK || UiState.stepIdx() != 1) { return false; }
        Fixture.at(900);
        if (!_ev(a, WatchUi.KEY_ESC, false)) { return false; }
        a.onBack();
        return UiState.stepIdx() == 0 && Dispatcher.pendingKey == 0 && !Persistence.uiDirty && !Persistence.dirty;
    }

    // W2D 누름 즉시 반응: UP/DOWN/BACK 은 onKeyPressed 에서 값이 바뀌고(확정 전 저장 상태 무변경),
    // behavior·짧은 뗌 = 확정(중복 0) · onMenu/behavior 없는 뗌/숨김 = 무손실 원복.
    (:suiteL)
    function _armed() as InputAdapter {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.PLATE, 1000, 10, 2);
        Preloader.loaded = true;
        RawHold.enabled = true;
        _quiet();
        return new InputAdapter();
    }

    (:suiteL)
    function _quiet() as Void {
        Persistence.dirty = false;
        Persistence.uiDirty = false;
        Scheduler.clear(Scheduler.S_FLUSH);
        SessionStore.p32(SessionStore.H_LASTMUT, 0);
    }

    (:suiteL)
    function _untouched() as Boolean {
        return !Persistence.dirty && !Persistence.uiDirty && !Scheduler.isActive(Scheduler.S_FLUSH)
            && SessionStore.h32(SessionStore.H_LASTMUT) == 0;
    }

    (:suiteL)
    function _kg() as Number {
        return DualAnchor.kgOf(SessionCore.draft());
    }

    (:test, :suiteL)
    function pressPreviewConfirmOnBehavior(logger as Test.Logger) as Boolean {
        var a = _armed();
        Fixture.at(100);
        if (_ev(a, WatchUi.KEY_UP, true)) { return false; }   // behavior 는 그대로 온다 (확정 신호)
        if (_kg() != 1100 || Dispatcher.pendingKey != Keymap.UP || !_untouched()) { return false; }
        Fixture.at(245);
        if (!a.onPreviousPage() || _kg() != 1100 || Dispatcher.pendingKey != 0) { return false; }   // 중복 적용 0
        if (!Persistence.dirty || !Scheduler.isActive(Scheduler.S_FLUSH)
            || SessionStore.h32(SessionStore.H_LASTMUT) == 0) { return false; }
        _ev(a, WatchUi.KEY_UP, false);
        // DOWN 도 같은 경로 (숫자 = UP 증가 / DOWN 감소).
        Fixture.at(400);
        _ev(a, WatchUi.KEY_DOWN, true);
        if (_kg() != 1000) { return false; }
        a.onNextPage();
        _ev(a, WatchUi.KEY_DOWN, false);
        return _kg() == 1000 && Dispatcher.pendingKey == 0;
    }

    (:test, :suiteL)
    function holdUpRollsBackThenMenu(logger as Test.Logger) as Boolean {
        var a = _armed();
        Fixture.at(100);
        _ev(a, WatchUi.KEY_UP, true);
        if (_kg() != 1100) { return false; }
        Fixture.at(722);   // FR55: HOLD UP → onMenu ~622ms
        a.onMenu();
        if (_kg() != 1000 || UiState.overlay() != UiState.MENU || !_untouched()) { return false; }
        a.onPreviousPage();   // 혹시 오는 늦은 behavior: 무시 (메뉴 커서·무게 불변)
        _ev(a, WatchUi.KEY_UP, false);
        if (_kg() != 1000 || UiState.cursor() != 0 || !_untouched()) { return false; }
        // behavior 없이 뗌 (OS 소비) → 원복.
        UiState.depth = 0;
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
        return UiState.gate == 0 && Dispatcher.pendingKey == 0 && a.onSelect() && !Persistence.discarding
            && SessionStore.kind() != SK_EMPTY;
    }

    // BACK 짧은 탭 = 누름에서 단위 순환 즉시 · 뗌에서 확정. 순수 UI 플래그 → 1.2KB 저장 예약 0 (숨김에 동반).
    // 숨김 시 미확정 누름은 원복된 값으로 저장된다.
    (:test, :suiteL)
    function backPreviewNoSaveAndHideRollback(logger as Test.Logger) as Boolean {
        var a = _armed();
        Fixture.at(100);
        if (!_ev(a, WatchUi.KEY_ESC, true) || UiState.stepIdx() != 1 || !_untouched()) { return false; }
        Fixture.at(300);
        if (!_ev(a, WatchUi.KEY_ESC, false)) { return false; }
        a.onBack();   // 중복 억제 (DUP_MS)
        if (UiState.stepIdx() != 1 || !Persistence.uiDirty || Persistence.dirty
            || Scheduler.isActive(Scheduler.S_FLUSH)) { return false; }
        // 숨김: 미확정 UP 은 원복 → UI 플래그는 이때 함께 저장.
        Dispatcher.visible = true;
        Fixture.at(1000);
        _ev(a, WatchUi.KEY_UP, true);
        if (_kg() != 1050) { return false; }   // 플레이트 stepIdx 1 = 5kg
        var writes = Persistence.fakeWrites;
        Dispatcher.hide();
        return _kg() == 1000 && Dispatcher.pendingKey == 0 && UiState.stepIdx() == 1
            && Persistence.fakeWrites > writes && !Persistence.uiDirty && !Persistence.dirty;
    }

    // HOLD START 삭제: raw START press 는 가로채지 않고(false) 홀드도 시작하지 않는다 → onSelect 즉시 1회 발화.
    (:test, :suiteL)
    function startFiresOnSelectImmediately(logger as Test.Logger) as Boolean {
        var a = _hold(WatchUi.KEY_ENTER, 620, 0);
        if (a == null || RawHold.key != 0 || _ev(a, WatchUi.KEY_ENTER, true)) { return false; }
        a.onSelect();
        if (SessionCore.phase() != PH_IN_SET || _ev(a, WatchUi.KEY_ENTER, false)) { return false; }
        return RawHold.due() == 0 && SessionCore.phase() == PH_IN_SET;
    }

    // 연타 병합: 키는 상태 + 더티 비트만, 화면 모델은 onUpdate 의 prepareFrame 1회. 운동 UP/DOWN/BACK 핫패스 fit 0회.
    // 일반 저장은 그리기 대기 · 최근 입력 1초 동안 양보한다.
    (:test, :suiteC)
    function coalescedFrameNoFitAndSaveYield(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.PLATE, 1000, 10, 2);
        Preloader.loaded = true;
        Dispatcher.visible = true;
        Dispatcher._framePending = false;
        Dispatcher._render(CM_ALL);
        Dispatcher.prepareFrame();
        Dispatcher.frameDrawn();
        var calls = TextCache.calls;
        Dispatcher.key(Keymap.UP);
        Dispatcher.key(Keymap.UP);
        Dispatcher.key(Keymap.UP);
        if (!ViewModel.value.equals("100") || !Dispatcher._framePending) { return false; }
        Dispatcher.onSlot(Scheduler.S_FLUSH);
        Dispatcher.prepareFrame();
        if (!ViewModel.value.equals("130") || Persistence.fakeWrites != 0) { return false; }
        Dispatcher.key(Keymap.BACK);
        Dispatcher.key(Keymap.DOWN);
        Dispatcher.prepareFrame();
        Dispatcher.frameDrawn();
        var ok = ViewModel.value.equals("125") && ViewModel.badge.equals("5kg") && ViewModel.stepDot == 1
            && TextCache.calls == calls && !ViewModel._stepLabel(Fixture.BAR, 0).equals("1칸");
        Fixture.at(1100);
        Dispatcher.onSlot(Scheduler.S_FLUSH);
        Dispatcher.visible = false;
        return ok && Persistence.fakeWrites == 1;
    }

    // 준비·휴식 BACK 3단 순환(●○○) + 기본 stepIdx, SCR_WORK [무게]↔[↕회] + ARG_MIN_STEP 최소단위 고정.
    (:test, :suiteM)
    function stepCycleAndWorkMinStep(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.PLATE, 1000, 10, 2);
        Preloader.loaded = true;
        if (UiState.stepIdx() != 0 || Keymap.argument(A_ADJ_WEIGHT, Keymap.UP) != 1) { return false; }
        Dispatcher.key(Keymap.UP);
        if (DualAnchor.kgOf(SessionCore.draft()) != 1100) { return false; }
        UiState.action(UiState.U_STEP, 0);
        if (UiState.stepIdx() != 1 || Keymap.argument(A_ADJ_WEIGHT, Keymap.DOWN) != -(1 | (1 << ARG_STEP_SHIFT))) { return false; }
        SessionCore.dispatch(A_ADJ_WEIGHT, Keymap.argument(A_ADJ_WEIGHT, Keymap.UP));
        UiState.action(UiState.U_STEP, 0);
        SessionCore.dispatch(A_ADJ_WEIGHT, Keymap.argument(A_ADJ_WEIGHT, Keymap.UP));
        UiState.action(UiState.U_STEP, 0);
        if (DualAnchor.kgOf(SessionCore.draft()) != 1175 || UiState.stepIdx() != 0) { return false; }
        UiState.action(UiState.U_STEP, 0);
        UiState.action(UiState.U_STEP, 0);   // stepIdx 2 (±2.5) 상태로 기록 진입
        Dispatcher.key(Keymap.START);
        if (SessionCore.phase() != PH_IN_SET || UiState.weight() || UiState.stepIdx() != 0
            || Keymap.current(Keymap.UP) != A_ADJ_REPS) { return false; }
        Dispatcher.key(Keymap.BACK);
        if (!UiState.weight() || Keymap.current(Keymap.UP) != A_ADJ_WEIGHT
            || Keymap.argument(A_ADJ_WEIGHT, Keymap.UP) != (1 | ARG_MIN_STEP)) { return false; }
        UiState.action(UiState.U_STEP, 0);   // 기록 화면은 단위 순환 없음
        Dispatcher.key(Keymap.UP);
        if (DualAnchor.kgOf(SessionCore.draft()) != 1200 || UiState.stepIdx() != 0) { return false; }
        Dispatcher.key(Keymap.BACK);
        if (UiState.weight() || Keymap.current(Keymap.UP) != A_ADJ_REPS) { return false; }
        // 탭 C 계약: 바벨 ±5→±10→±2.5 · 덤벨 ±1→±2→±5 · 핀 ±5→±10→±1 · 플레이트 ±10→±5→±2.5 (kg×10)
        if (Catalog.cycleStep(EQ_BARBELL, 0) != 50 || Catalog.cycleStep(EQ_BARBELL, 1) != 100 || Catalog.cycleStep(EQ_BARBELL, 2) != 25
            || Catalog.cycleStep(EQ_DUMBBELL, 0) != 10 || Catalog.cycleStep(EQ_DUMBBELL, 1) != 20 || Catalog.cycleStep(EQ_DUMBBELL, 2) != 50
            || Catalog.cycleStep(EQ_PIN, 0) != 50 || Catalog.cycleStep(EQ_PIN, 1) != 100 || Catalog.cycleStep(EQ_PIN, 2) != 10
            || Catalog.cycleStep(EQ_PLATE_HEAVY, 2) != 25 || Catalog.presetStep(EQ_BARBELL) != 25 || Catalog.presetStep(EQ_DUMBBELL) != 10
            || Catalog.presetStep(EQ_PIN) != 10 || !ViewModel._stepLabel(Fixture.BAR, 0).equals("5kg")) { return false; }
        // 미설정 바벨: 기본 ±10, DOWN 증가 금지, 첫 UP = 빈봉 20kg
        Fixture.reset();
        Fixture.start(Fixture.BAR, KG_UNSET, 8, 2);
        if (Catalog.cycleStep(EQ_BARBELL, UiState.stepIdx()) != 100
            || SessionCore.dispatch(A_ADJ_WEIGHT, Keymap.argument(A_ADJ_WEIGHT, Keymap.DOWN)) != CM_CONSUMED) {
            return false;
        }
        SessionCore.dispatch(A_ADJ_WEIGHT, Keymap.argument(A_ADJ_WEIGHT, Keymap.UP));
        if (DualAnchor.kgOf(SessionCore.draft()) != 200) { return false; }
        SessionCore.dispatch(A_ADJ_WEIGHT, Keymap.argument(A_ADJ_WEIGHT, Keymap.UP));
        if (DualAnchor.kgOf(SessionCore.draft()) != 300) { return false; }
        Fixture.start(Fixture.PIN, KG_UNSET, 8, 1);
        if (Catalog.cycleStep(EQ_PIN, UiState.stepIdx()) != 50) { return false; }
        Fixture.start(Fixture.BODY, 0, 12, 1);
        return Keymap.current(Keymap.UP) == A_ADJ_REPS && !UiState.canStep()
            && UiState.action(UiState.U_STEP, 0) == CM_CONSUMED && TextCache.width(34) == 138;
    }
}
