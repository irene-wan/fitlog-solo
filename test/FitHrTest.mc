import Toybox.Lang;
import Toybox.Test;

module FitHrTest {
    var events as Array<Array<Number>> = [];

    function event(raw as Number, kg as Number, amount as Number) as Boolean {
        events.add([raw, kg, amount, Clocks.ms()]);
        return true;
    }

    function setup() as Void {
        Fixture.reset();
        events = [];
        Fixture.start(Fixture.BAR, 500, 12, 3);
        EventBus.drain();
        FitSink.fake = new Method(FitHrTest, :event);
        FitSink.request();
        FitSink.run(false);
    }

    (:test, :suiteD)
    function fitDelayUndoAndResume(logger as Test.Logger) as Boolean {
        setup();
        Fixture.doSet();
        EventBus.drain();
        Fixture.at(9999);
        FitSink.run(false);
        if (events.size() != 1 || events[0][1] != Fixture.EPOCH) { return false; }
        SessionCore.apply(A_UNDO_LAST, 0);
        EventBus.drain();
        FitSink.run(false);
        if (events.size() != 1) { return false; }
        SessionCore.apply(A_COMPLETE_SET, 0);
        EventBus.drain();
        Fixture.at(19999);
        FitSink.run(false);
        FitSink.run(true);
        FitSink.request();
        FitSink.run(false);
        if (events.size() != 4 || events[3][1] != Fixture.EPOCH || events[1][2] != 12) { return false; }
        SessionCore.apply(A_UNDO_LAST, 0);
        EventBus.drain();
        FitSink.run(false);
        return events.size() == 5 && events[4][0] == events[1][0]
            && events[4][1] == KG_UNSET && events[4][2] == 0xFFFF;
    }

    (:test, :suiteD)
    function fitGapAndDiscard(logger as Test.Logger) as Boolean {
        setup();
        Fixture.doSet();
        EventBus.drain();
        Fixture.at(10000);
        FitSink.run(false);
        SessionCore.apply(A_UNDO_LAST, 0);
        EventBus.drain();
        SessionCore.apply(A_COMPLETE_SET, 0);
        EventBus.drain();
        FitSink.run(false);
        if (events.size() != 2) { return false; }
        Fixture.at(11500);
        FitSink.run(false);
        if (events.size() != 3 || events[2][2] != 0xFFFF) { return false; }
        SessionCore.apply(A_ENTER_SET, 0);
        EventBus.drain();
        Fixture.at(12999);
        FitSink.run(false);
        if (events.size() != 3) { return false; }
        Fixture.at(13000);
        FitSink.run(false);
        if (events.size() != 4 || events[3][0] != events[2][0] || events[3][2] != 12) { return false; }
        Lifecycle.discard();
        EventBus.drain();
        FitSink.run(false);
        return events.size() == 5 && events[4][1] == 0 && !FitSink.opened;
    }

    (:test, :suiteI)
    function fitTimedAmountAndFinish(logger as Test.Logger) as Boolean {
        Fixture.reset();
        events = [];
        Fixture.start(Fixture.TIMED, 0, 300, 2);
        FitSink.fake = new Method(FitHrTest, :event);
        FitSink.request();
        FitSink.run(false);
        SessionCore.apply(A_TIMED_START, 0);
        Fixture.at(300000);
        SessionCore.normalize();
        SessionCore.apply(A_COMPLETE_SET, 0);
        EventBus.drain();
        SessionCore.apply(A_ENTER_SET, 0);
        EventBus.drain();
        FitSink.run(false);
        if (events.size() != 2 || events[1][0] != ((Fixture.TIMED << 8) | 1)
            || events[1][1] != KG_UNSET || events[1][2] != 300) { return false; }
        SessionCore.apply(A_TIMED_START, 0);
        Fixture.at(300500);
        SessionCore.apply(A_TIMED_PAUSE, 0);
        SessionCore.apply(A_TIMED_FINISH, 0);
        SessionCore.apply(A_FINISH_SESSION, 0);
        EventBus.drain();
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
