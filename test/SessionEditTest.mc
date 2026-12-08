import Toybox.Lang;
import Toybox.Test;

module SessionEditTest {
    (:test, :suiteE)
    function editNewSlotHonorsWarmupPin(logger as Test.Logger) as Boolean {
        for (var swap = 0; swap < 2; swap++) {
            Fixture.reset();
            Fixture.start(Fixture.BAR, 400, 8, 2);
            ProfileStore.setWarmPin(Fixture.DB, 100, 10);
            SessionCore.editExercise(Fixture.DB, swap == 1, null);
            var slot = SessionCore.slotOf(Fixture.DB);
            if (slot < 0) { return false; }
            var i = SessionCore.slotByte(slot, SessionCore.SR_FIRST);
            if (SessionCore.stKind(i) != KIND_WARMUP || SessionCore.setWord(i, SessionCore.SE_PKG) != 100
                || SessionCore.setWord(i, SessionCore.SE_PREPS) != 10) { return false; }
            var n = SessionCore.buf[SessionCore.H_NSETS];
            SessionCore.editExercise(Fixture.DB, false, null);
            if (SessionCore.buf[SessionCore.H_NSETS] != n + 1 || SessionCore.stKind(i) != KIND_WARMUP) { return false; }
        }
        Fixture.reset();
        SessionCore.beginPrep(0, Fixture.EPOCH);
        Fixture.slot(Fixture.BAR, 400, 8, 20);
        Fixture.slot(Fixture.PIN, 400, 8, 20);
        Fixture.slot(Fixture.ASSIST, 400, 8, 19);
        Fixture.ready();
        ProfileStore.setWarmPin(Fixture.DB, 100, 10);
        SessionCore.editExercise(Fixture.DB, false, null);
        return SessionCore.buf[SessionCore.H_NSETS] == MAX_SETS
            && SessionCore.stKind(MAX_SETS - 1) == KIND_MAIN;
    }

    (:test, :suiteE)
    function removedSlotRestPinReplaysByExercise(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        SessionCore.beginPrep(0, Fixture.EPOCH);
        Fixture.slot(Fixture.DB, 200, 8, 1);
        Fixture.slot(Fixture.BAR, 400, 8, 2);
        Fixture.ready();
        Fixture.doSet();
        var phase = SessionCore.phase();
        Dispatcher._effects(phase, SessionCore.apply(A_REST_PIN, 90));
        Persistence.step();
        Persistence.fakeFailKey = 5;
        Persistence.step();
        Dispatcher._effects(phase, SessionCore.apply(A_UNDO_LAST, 0));
        Dispatcher._effects(SessionCore.phase(), SessionCore.editCount(-1));
        Persistence.step();
        if (SessionCore.slotOf(Fixture.DB) >= 0) { return false; }
        Fixture.reload();
        if (SessionCore.slotOf(Fixture.DB) >= 0 || SessionCore.buf[SessionCore.H_PIN_OWNER] != Fixture.DB) { return false; }
        Persistence.fakeFailKey = -1;
        Persistence.step();
        Persistence.step();
        Fixture.reload();
        return ProfileStore.pinRest(Fixture.DB) == 90 && ProfileStore.pinRest(Fixture.BAR) == 0;
    }

    (:test, :suiteD)
    function editSwapAndCommit(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 400, 8, 3);
        Fixture.doSet();
        var raw = FitSink.key(0);
        if ((SessionCore.editExercise(Fixture.DB, true, null) & CM_PERSIST) == 0 || SessionCore.buf[SessionCore.H_NSLOTS] != 2
            || SessionCore.countMain(0, -1) != 1 || SessionCore.countMain(1, -1) != 2
            || SessionCore.stStatus(0) != ST_DONE || FitSink.key(0) != raw
            || SessionCore.targetEx() != Fixture.DB || SessionCore.buf[SessionCore.H_RESTOWNER] != 0) { return false; }
        SessionCore.captureRoutine();
        Fixture.fakeStorage();
        if (ViewModel.commitRoutine() != CM_UI || Catalog.itemEx(0, 1) != Fixture.TIMED) { return false; }
        Persistence.step();
        Fixture.reload();
        SessionCore.beginPrep(0, Fixture.EPOCH + 1);
        return Catalog.itemCount(0) == 2 && Catalog.itemEx(0, 1) == Fixture.DB
            && Catalog.planItem(0, 0, null) == 0 && Catalog.planItem(0, 1, null) == 1
            && SessionCore.countMain(1, -1) == 2 && SessionCore.setWord(1, SessionCore.SE_PREPS) == 8;
    }

    (:test, :suiteD)
    function editMergeAndCaps(logger as Test.Logger) as Boolean {
        Fixture.reset();
        SessionCore.beginPrep(0, Fixture.EPOCH);
        Fixture.slot(Fixture.BAR, 400, 8, 2);
        Fixture.slot(Fixture.DB, 200, 8, 17);
        Fixture.ready();
        if ((SessionCore.editExercise(Fixture.DB, true, null) & CM_PERSIST) == 0
            || SessionCore.buf[SessionCore.H_NSLOTS] != 1 || SessionCore.buf[SessionCore.H_NSETS] != 19 || SessionCore.setByte(0, SessionCore.SE_SLOT) != 0) { return false; }
        SessionCore.editExercise(Fixture.DB, false, null);
        if (SessionCore.buf[SessionCore.H_NSETS] != 20 || SessionCore.editCount(1) != CM_CONSUMED) { return false; }
        SessionCore.editCount(-1);
        SessionCore.seal();
        return SessionCore.countMain(0, -1) == 19 && SessionCore.validate(SessionCore.buf, 0) == SessionCore.V_OK;
    }
}
