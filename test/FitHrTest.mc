import Toybox.Lang;
import Toybox.Test;

module FitHrTest {
    var events as Array<Array<Number>> = [];

    function event(raw as Number, kg as Number, amount as Number) as Boolean {
        events.add([raw, kg, amount, Scheduler.ms()]);
        return true;
    }

    function setup() as Void {
        Fixture.reset();
        events = [];
        Fixture.start(Fixture.BAR, 500, 12, 3);
        Dispatcher.drainEvents();
        FitSink.fake = new Method(FitHrTest, :event);
        FitSink.enabled = true;
        FitSink.request();
        FitSink.run(false);
    }

    var faultMask = 0;
    (:suiteD) var recordingCalls = 0;

    function allow(op as Number) as Boolean {
        if ((faultMask & 4) != 0 && op == 2) { throw new Lang.Exception(); }
        return (faultMask & (1 << op)) == 0;
    }

    (:suiteD)
    function countRecordingCall(op as Number) as Boolean {
        recordingCalls++;
        return true;
    }

    (:test, :suiteD)
    function fitDisabledByDefault(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        FitSink.loadSetting();
        recordingCalls = 0;
        FitSink.fakeFault = new Method(FitHrTest, :countRecordingCall);
        Persistence.loaded = true;
        Dispatcher.visible = true;
        Fixture.start(Fixture.BAR, 500, 12, 2);
        Dispatcher._services();
        Dispatcher.key(ViewModel.START);
        if (SessionCore.phase() != PH_IN_SET) { return false; }
        Dispatcher.frameDrawn();
        Dispatcher.onSlot(Scheduler.S_FIT);
        Dispatcher.key(ViewModel.START);
        if (SessionCore.phase() != PH_REST_RUNNING) { return false; }
        Fixture.at(10000);
        Dispatcher.frameDrawn();
        Dispatcher.onSlot(Scheduler.S_FIT);
        Dispatcher.key(ViewModel.START);
        Dispatcher.key(ViewModel.START);
        if (SessionCore.phase() != PH_ALL_DONE) { return false; }
        Dispatcher.key(ViewModel.START);
        if (SessionCore.phase() != PH_FINISHING) { return false; }
        Dispatcher.frameDrawn();
        Dispatcher.onSlot(Scheduler.S_FIT);
        for (var i = 0; i < 8 && Persistence.busy(); i++) { Persistence.step(); }
        return SessionCore.phase() == PH_FINISHED && Persistence.fakeWrites > 0
            && recordingCalls == 0 && !FitSink.enabled && !FitSink.fitWarn;
    }

    (:test, :suiteA)
    function fitRetryKeepsLapAndTombstone(logger as Test.Logger) as Boolean {
        Fixture.reset();
        events = [];
        Fixture.start(Fixture.BAR, 500, 12, 2);
        FitSink.fake = new Method(FitHrTest, :event);
        FitSink.fakeFault = new Method(FitHrTest, :allow);
        FitSink.enabled = true;
        FitSink.request();
        Fixture.doSet();
        Dispatcher.drainEvents();
        faultMask = 1;
        FitSink.run(false);
        if (!FitSink.fitWarn || FitSink.next != 1 || events.size() != 0) { return false; }
        Fixture.at(10000);
        faultMask = 2;
        FitSink.run(false);
        if (FitSink.next != 1 || events.size() != 1) { return false; }
        faultMask = 0;
        FitSink.run(false);
        SessionCore.apply(A_UNDO_LAST, 0);
        Dispatcher.drainEvents();
        SessionCore.apply(A_COMPLETE_SET, 0);
        Dispatcher.drainEvents();
        Fixture.at(11500);
        faultMask = 2;
        FitSink.run(false);
        if (FitSink.tomb == 0 || FitSink.next != 1 || events.size() != 2) { return false; }
        faultMask = 0;
        FitSink.run(false);
        Fixture.at(21500);
        FitSink.run(false);
        return events.size() == 4 && events[2][0] == events[1][0]
            && events[2][2] == 0xFFFF && events[3][0] == events[1][0] && events[3][2] == 12;
    }

    (:test, :suiteA)
    function fitCloseFailureReleasesLocalFinish(logger as Test.Logger) as Boolean {
        setup();
        Fixture.fakeStorage();
        Fixture.doSet();
        Dispatcher._effects(SessionCore.phase(), SessionCore.apply(A_FINISH_SESSION, 0));
        faultMask = 12;
        FitSink.fakeFault = new Method(FitHrTest, :allow);
        FitSink.run(false);
        if (!FitSink.fitWarn || !FitSink._releasePending || FitSink.close != 0) { return false; }
        for (var i = 0; i < 8 && Persistence.busy(); i++) { Persistence.step(); }
        if (SessionCore.phase() != PH_FINISHED) { return false; }
        var n = events.size();
        FitSink.request();
        FitSink.run(false);
        if (FitSink.opened || events.size() != n) { return false; }
        faultMask = 0;
        FitSink.run(false);
        return FitSink.opened && !FitSink._releasePending;
    }

    (:test, :suiteA)
    function appendedTimedStartReleasesFitDelay(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 500, 12, 1);
        FitSink.enabled = true;
        FitSink.request();
        FitSink.run(false);
        Fixture.doSet();
        Dispatcher.drainEvents();
        if (!FitSink.waiting || SessionCore.phase() != PH_ALL_DONE) { return false; }
        SessionCore.editExercise(Fixture.TIMED, false, null);
        var fresh = SessionCore.apply(A_TIMED_START, 0);
        Dispatcher.drainEvents();
        FitSink.run(false);
        if ((fresh & CM_EVENTS) == 0 || FitSink.next != 2) { return false; }
        SessionCore.apply(A_TIMED_PAUSE, 0);
        return (SessionCore.apply(A_TIMED_START, 0) & CM_EVENTS) == 0;
    }

    (:test, :suiteD)
    function fitDelayUndoAndResume(logger as Test.Logger) as Boolean {
        setup();
        Fixture.doSet();
        Dispatcher.drainEvents();
        Fixture.at(9999);
        FitSink.run(false);
        if (events.size() != 1 || events[0][1] != Fixture.EPOCH) { return false; }
        SessionCore.apply(A_UNDO_LAST, 0);
        Dispatcher.drainEvents();
        FitSink.run(false);
        if (events.size() != 1) { return false; }
        SessionCore.apply(A_COMPLETE_SET, 0);
        Dispatcher.drainEvents();
        Fixture.at(19999);
        FitSink.run(false);
        FitSink.run(true);
        FitSink.request();
        FitSink.run(false);
        if (events.size() != 4 || events[3][1] != Fixture.EPOCH || events[1][2] != 12) { return false; }
        SessionCore.apply(A_UNDO_LAST, 0);
        Dispatcher.drainEvents();
        FitSink.run(false);
        return events.size() == 5 && events[4][0] == events[1][0]
            && events[4][1] == KG_UNSET && events[4][2] == 0xFFFF;
    }

    (:test, :suiteD)
    function fitGapAndDiscard(logger as Test.Logger) as Boolean {
        setup();
        Fixture.doSet();
        Dispatcher.drainEvents();
        Fixture.at(10000);
        FitSink.run(false);
        SessionCore.apply(A_UNDO_LAST, 0);
        Dispatcher.drainEvents();
        SessionCore.apply(A_COMPLETE_SET, 0);
        Dispatcher.drainEvents();
        FitSink.run(false);
        if (events.size() != 2) { return false; }
        Fixture.at(11500);
        FitSink.run(false);
        if (events.size() != 3 || events[2][2] != 0xFFFF) { return false; }
        SessionCore.apply(A_ENTER_SET, 0);
        Dispatcher.drainEvents();
        Fixture.at(12999);
        FitSink.run(false);
        if (events.size() != 3) { return false; }
        Fixture.at(13000);
        FitSink.run(false);
        if (events.size() != 4 || events[3][0] != events[2][0] || events[3][2] != 12) { return false; }
        Dispatcher.discard();
        Dispatcher.drainEvents();
        FitSink.run(false);
        return events.size() == 5 && events[4][1] == 0 && !FitSink.opened;
    }

    (:test, :suiteE)
    function fitTimedAmountAndFinish(logger as Test.Logger) as Boolean {
        Fixture.reset();
        events = [];
        Fixture.start(Fixture.TIMED, 0, 300, 2);
        FitSink.fake = new Method(FitHrTest, :event);
        FitSink.enabled = true;
        FitSink.request();
        FitSink.run(false);
        SessionCore.apply(A_TIMED_START, 0);
        Fixture.at(300000);
        SessionCore.normalize();
        SessionCore.apply(A_COMPLETE_SET, 0);
        Dispatcher.drainEvents();
        SessionCore.apply(A_ENTER_SET, 0);
        Dispatcher.drainEvents();
        FitSink.run(false);
        if (events.size() != 2 || events[1][0] != ((Fixture.TIMED << 8) | 1)
            || events[1][1] != KG_UNSET || events[1][2] != 300) { return false; }
        SessionCore.apply(A_TIMED_START, 0);
        Fixture.at(300500);
        SessionCore.apply(A_TIMED_PAUSE, 0);
        SessionCore.apply(A_TIMED_FINISH, 0);
        SessionCore.apply(A_FINISH_SESSION, 0);
        Dispatcher.drainEvents();
        FitSink.run(false);
        if (events.size() != 2 || FitSink.close != FitSink.FINISH) { return false; }
        Fixture.at(301500);
        FitSink.run(false);
        return events.size() == 4 && events[2][0] == ((Fixture.TIMED << 8) | 2)
            && events[3][0] == -1 && events[3][1] == 1;
    }

    (:test, :suiteD)
    function hrHysteresis(logger as Test.Logger) as Boolean {
        Fixture.reset();
        return HrSource.sample(164, false) == 0 && HrSource.sample(165, false) == CM_HR
            && HrSource.hrAlert && HrSource.sample(165, false) == 0
            && HrSource.sample(161, false) == CM_HR && HrSource.hrAlert
            && HrSource.sample(160, false) == CM_HR && !HrSource.hrAlert
            && HrSource.sample(158, false) == 0 && HrSource.sample(157, true) == CM_HR;
    }
}
