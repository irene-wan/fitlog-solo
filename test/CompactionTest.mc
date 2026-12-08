import Toybox.Lang;
import Toybox.Test;
import Toybox.WatchUi;

module CompactionTest {
    var polls = 0;

    function bpm() as Number {
        polls++;
        return 165;
    }

    function fitCall(raw as Number, kg as Number, amount as Number) as Boolean {
        polls++;
        return true;
    }

    (:test, :suiteC)
    function inputServicesWaitForFrame(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 500, 12, 1);
        Persistence.loaded = true;
        Dispatcher.visible = true;
        Dispatcher._services();
        HrSource.sync();
        HrSource.fakeBpm = new Method(CompactionTest, :bpm);
        polls = 0;
        Dispatcher.press(ViewModel.UP);
        Dispatcher.confirm();
        Dispatcher.onSlot(Scheduler.S_FIT);
        if (polls != 0 || !Dispatcher._framePending) { return false; }
        Dispatcher.frameDrawn();
        Dispatcher.onSlot(Scheduler.S_FIT);
        if (polls != 1) { return false; }
        Fixture.reset();
        Persistence.loaded = true;
        Dispatcher.visible = true;
        CardioEngine.open(1);
        Dispatcher.key(ViewModel.START);
        Dispatcher.onSlot(Scheduler.S_VIBE);
        if (Feedback.remaining() != 1 || !Dispatcher._framePending) { return false; }
        Dispatcher.frameDrawn();
        Dispatcher.onSlot(Scheduler.S_VIBE);
        return Feedback.remaining() == 0;
    }

    (:test, :suiteF)
    function routineUpdateWaitsForFrameAndRetries(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Persistence.loaded = true;
        Dispatcher.visible = true;
        SessionCore.finishedView = true;
        SessionCore.routineCandidate = [0, 1, Fixture.BAR, 3, 18]b;
        Dispatcher.key(ViewModel.START);
        Dispatcher.onSlot(Scheduler.S_FLUSH);
        if (ProfileStore.routineOffset(0) != -1 || Persistence.fakeWrites != 0) { return false; }
        Dispatcher.frameDrawn();
        Persistence.fakeFailKey = 5;
        Dispatcher.onSlot(Scheduler.S_FLUSH);
        if (Persistence.routineUpdate == null || !Persistence.profileDirty || Persistence.fakeWrites != 0) { return false; }
        // 실패는 상태줄 프레임을 요청한다. 재시도 쓰기도 그 프레임을 앞지르지 않는다 (실기기: MainView.onUpdate → frameDrawn).
        Persistence.fakeFailKey = -1;
        if (!Dispatcher._framePending) { return false; }
        Dispatcher.onSlot(Scheduler.S_FLUSH);
        if (Persistence.routineUpdate == null || Persistence.fakeWrites != 0) { return false; }
        Dispatcher.frameDrawn();
        Dispatcher.onSlot(Scheduler.S_FLUSH);
        if (Persistence.routineUpdate != null || Persistence.fakeWrites != 1) { return false; }
        Fixture.reload();
        return Catalog.itemCount(0) == 1 && (Catalog.item(0, 0) >> 8 & 255) == 3;
    }

    (:test, :suiteC)
    function mixedVersionSessionKeepsServicesOff(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.BAR, 500, 12, 1);
        SessionCore.seal();
        Persistence.write(1, SessionCore.buf);
        var future = Bytes.clone(SessionCore.buf);
        future[SessionCore.H_SCHEMA] = SessionCore.SCHEMA + 1;
        Persistence.write(2, future);
        Fixture.reload();
        Persistence.loaded = true;
        Dispatcher.visible = true;
        polls = 0;
        HrSource.fakeBpm = new Method(CompactionTest, :bpm);
        FitSink.fake = new Method(CompactionTest, :fitCall);
        FitSink.enabled = true;
        Dispatcher._services();
        Dispatcher.onSlot(Scheduler.S_FIT);
        FitSink.run(true);
        return polls == 0 && Persistence.sessionLocked && SessionCore.phase() == PH_PREP
            && FitSink.next == 0 && !FitSink.opened && !HrSource.wanted && !HrSource.enabled;
    }

    (:test, :suiteC)
    function unsetWorkWeightPreview(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, KG_UNSET, 8, 2);
        Persistence.loaded = true;
        SessionCore.dispatch(A_ENTER_SET, 0);
        Dispatcher.press(ViewModel.BACK);
        if (!ViewModel.refresh(CM_ALL) || !ViewModel.value.equals("미설정")
            || ViewModel.numeric || !ViewModel.unit.equals("")) { return false; }
        Dispatcher.rollback();
        ViewModel.refresh(CM_ALL);
        return ViewModel.value.equals("8") && !Persistence.uiDirty && !Persistence.dirty;
    }

    (:test, :suiteF)
    function opposingDirectionBeforeHoldUp(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 1000, 8, 2);
        Persistence.loaded = true;
        InputAdapter.enabled = true;
        var input = new InputAdapter();
        var last = readU32(SessionCore.buf, SessionCore.H_LASTMUT);
        InputKeymapTest._ev(input, WatchUi.KEY_UP, true);
        if (DualAnchor.kgOf(SessionCore.draft()) != 1050) { return false; }
        Fixture.at(100);
        InputKeymapTest._ev(input, WatchUi.KEY_DOWN, true);
        if (DualAnchor.kgOf(SessionCore.draft()) != 950) { return false; }
        Fixture.at(650);
        input.onMenu();
        input.onPreviousPage(); // Delayed behavior callbacks for both abandoned previews.
        input.onNextPage();
        return ViewModel.overlay() == ViewModel.MENU && ViewModel.cursor() == 0
            && Dispatcher.pendingKey == 0 && DualAnchor.kgOf(SessionCore.draft()) == 1000
            && !Persistence.dirty && !Scheduler.isActive(Scheduler.S_FLUSH)
            && readU32(SessionCore.buf, SessionCore.H_LASTMUT) == last;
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
        Persistence.loaded = true;
        Dispatcher.key(ViewModel.START);
        InputAdapter.enabled = true;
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
        var packed = readU32(Perf._ring, 5);
        return Perf._n == 1 && (packed & 0xFF) == A_ADJ_REPS
            && ((packed >> 8) & 0xFF) == 1 && ((packed >> 16) & 1) == 1
            && ((packed >> 17) & 0x1FFF) == logic;
    }

    (:test, :suiteE)
    function planBlocksUnreadableHistory(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Persistence.loaded = true;
        Persistence.available = true;
        var key = Persistence.L2_BASE + Fixture.TIMED;
        for (var i = 0; i < 3; i++) {
            Persistence.fakeReadFailKey = i == 0 ? key : -1;
            if (i == 1) { Persistence.write(key, [HistoryCodec.L2_SCHEMA + 1, 0]b); }
            if (i == 2) { (Persistence.fakeValues as Dictionary<Number, Object>).remove(key); }
            Dispatcher.key(ViewModel.START);
            for (var k = 0; k < 6 && Scheduler.fireNext(); k++) {}
            if (i < 2 && (SessionCore.buf[SessionCore.H_KIND] != SK_EMPTY || Persistence.pending()
                || Persistence.error != (i == 0 ? Persistence.ERR_IO : Persistence.ERR_FUTURE))) { return false; }
        }
        return SessionCore.phase() == PH_PREP && SessionCore.buf[SessionCore.H_NSLOTS] == 2;
    }

    (:test, :suiteE)
    function unknownRestRemainsAsleep(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        Fixture.doSet();
        Persistence.dirty = true;
        Persistence.step();
        Scheduler.useFake(1000, 0);
        Scheduler.sync();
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
            && ProfileStore.pinRest(Fixture.BAR) == 300 && readU32(SessionCore.buf, SessionCore.H_DUE) == 0;
    }

    (:test, :suiteF)
    function restPinCancelsExpiryPulses(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        Fixture.doSet();
        Fixture.at(150000);
        Dispatcher.drainEvents();
        Dispatcher._effects(PH_REST_RUNNING, SessionCore.normalize());
        if (Feedback.remaining() != 2 || !Scheduler.isActive(Scheduler.S_VIBE)) { return false; }
        Dispatcher._effects(PH_REST_OVERTIME, SessionCore.dispatch(A_REST_PIN, 180));
        return SessionCore.phase() == PH_REST_RUNNING && SessionCore.restRemainMs() == 30000
            && Feedback.remaining() == 0 && !Scheduler.isActive(Scheduler.S_VIBE);
    }
}
