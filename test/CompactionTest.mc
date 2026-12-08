import Toybox.Lang;
import Toybox.Test;
import Toybox.WatchUi;

module CompactionTest {
    (:test, :suiteC)
    function unsetWorkWeightPreview(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, KG_UNSET, 8, 2);
        Preloader.loaded = true;
        SessionCore.dispatch(A_ENTER_SET, 0);
        Dispatcher.press(Keymap.BACK);
        if (!ViewModel.refresh(CM_ALL) || !ViewModel.value.equals("미설정")
            || ViewModel.numeric || !ViewModel.unit.equals("")) { return false; }
        Dispatcher.rollback();
        ViewModel.refresh(CM_ALL);
        return ViewModel.value.equals("8") && !Persistence.uiDirty && !Persistence.dirty;
    }

    (:test, :suiteC)
    function opposingDirectionBeforeHoldUp(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 1000, 8, 2);
        Preloader.loaded = true;
        RawHold.enabled = true;
        var input = new InputAdapter();
        var last = SessionStore.h32(SessionStore.H_LASTMUT);
        InputKeymapTest._ev(input, WatchUi.KEY_UP, true);
        if (DualAnchor.kgOf(SessionCore.draft()) != 1050) { return false; }
        Fixture.at(100);
        InputKeymapTest._ev(input, WatchUi.KEY_DOWN, true);
        if (DualAnchor.kgOf(SessionCore.draft()) != 950) { return false; }
        Fixture.at(650);
        input.onMenu();
        input.onPreviousPage(); // Delayed behavior callbacks for both abandoned previews.
        input.onNextPage();
        return UiState.overlay() == UiState.MENU && UiState.cursor() == 0
            && Dispatcher.pendingKey == 0 && DualAnchor.kgOf(SessionCore.draft()) == 1000
            && !Persistence.dirty && !Scheduler.isActive(Scheduler.S_FLUSH)
            && SessionStore.h32(SessionStore.H_LASTMUT) == last;
    }

    (:test, :suiteC)
    function profileCancelsNoOpInput(logger as Test.Logger) as Boolean {
        Perf._n = 0;
        Perf._taps = 0;
        Perf.inputBegin(false);
        Perf.inputCancel();
        Perf.frameEnd();
        if (Perf._n != 0) { return false; }
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 98, 2);
        Preloader.loaded = true;
        Dispatcher.key(Keymap.START);
        RawHold.enabled = true;
        Perf._n = 0;
        Perf._taps = 0;
        var input = new InputAdapter();
        InputKeymapTest._ev(input, WatchUi.KEY_UP, true); // 98 → 99
        input.onPreviousPage();
        var logic = Perf._logic;
        var first = Perf._inT0;
        InputKeymapTest._ev(input, WatchUi.KEY_UP, true); // boundary, 99 → 99
        input.onPreviousPage();
        if (Perf._inT0 != first || DualAnchor.repsOf(SessionCore.draft()) != 99) { return false; }
        Perf.frameBegin();
        Perf.frameMid();
        Perf.frameEnd();
        var packed = Bytes.u32(Perf._ring, 5);
        return Perf._n == 1 && (packed & 0xFF) == A_ADJ_REPS
            && ((packed >> 8) & 0xFF) == 1 && ((packed >> 16) & 1) == 1
            && ((packed >> 17) & 0x1FFF) == logic;
    }

    (:test, :suiteB)
    function planBlocksUnreadableHistory(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Preloader.loaded = true;
        Preloader.available = true;
        var key = Persistence.L2_BASE + Fixture.TIMED;
        for (var i = 0; i < 3; i++) {
            Preloader.fakeReadFailKey = i == 0 ? key : -1;
            if (i == 1) { Persistence.write(key, [HistoryCodec.L2_SCHEMA + 1, 0]b); }
            if (i == 2) { (Persistence.fakeValues as Dictionary<Number, Object>).remove(key); }
            Dispatcher.key(Keymap.START);
            for (var k = 0; k < 6 && Scheduler.fireNext(); k++) {}
            if (i < 2 && (SessionStore.kind() != SK_EMPTY || Persistence.pending()
                || Persistence.error != (i == 0 ? Persistence.ERR_IO : Persistence.ERR_FUTURE))) { return false; }
        }
        return SessionCore.phase() == PH_PREP && SessionStore.nSlots() == 2;
    }

    (:test, :suiteB)
    function unknownRestRemainsAsleep(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        Fixture.doSet();
        Persistence.dirty = true;
        Persistence.step();
        Clocks.useFake(1000, 0);
        Clocks.sync();
        Fixture.reload();
        if (!SessionCore.gatePending || SessionCore.phase() != PH_REST_OVERTIME_SLEEP) { return false; }
        SessionCore.resume(RESUME_CONTINUE);
        Dispatcher.visible = true;
        Dispatcher._effects(PH_REST_OVERTIME_SLEEP, SessionCore.dispatch(A_REST_PIN, 300));
        if (SessionCore.phase() != PH_REST_OVERTIME_SLEEP || Scheduler.isActive(Scheduler.S_TICK)) { return false; }
        Persistence.step();
        Persistence.step();
        Persistence.step();
        Fixture.at(5000);
        Fixture.reload();
        return SessionCore.phase() == PH_REST_OVERTIME_SLEEP && !SessionCore.needsTick()
            && ProfileStore.pinRest(Fixture.BAR) == 300 && SessionStore.h32(SessionStore.H_DUE) == 0;
    }

    (:test, :suiteC)
    function restPinCancelsExpiryPulses(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        Fixture.doSet();
        Fixture.at(150000);
        EventBus.drain();
        Dispatcher._effects(PH_REST_RUNNING, SessionCore.normalize());
        if (Feedback.remaining() != 4 || !Scheduler.isActive(Scheduler.S_VIBE)) { return false; }
        Dispatcher._effects(PH_REST_OVERTIME, SessionCore.dispatch(A_REST_PIN, 180));
        return SessionCore.phase() == PH_REST_RUNNING && SessionCore.restRemainMs() == 30000
            && Feedback.remaining() == 0 && !Scheduler.isActive(Scheduler.S_VIBE);
    }
}
