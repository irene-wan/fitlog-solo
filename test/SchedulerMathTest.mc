import Toybox.Lang;
import Toybox.Test;

(:suiteB)
class TimerCallbacks {
    var calls = 0;
    var order = 0;
    var edit as Boolean;

    function initialize(change as Boolean) { edit = change; }

    function fire(slot as Number) as Void {
        calls++;
        order = order * 10 + slot + 1;
        if (edit && slot == Scheduler.S_TICK) {
            Scheduler.set(Scheduler.S_TICK, 1000);
            Scheduler.clear(Scheduler.S_VIBE);
            Scheduler.set(Scheduler.S_TASK, 90);
        }
    }
}

module SchedulerMathTest {
    (:test, :suiteB)
    function snapshotAndSingleRearm(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var cb = new TimerCallbacks(true);
        Scheduler.onTestSlot = new Lang.Method(cb, :fire);
        Scheduler.set(Scheduler.S_TICK, 50);
        Scheduler.set(Scheduler.S_VIBE, 50);
        Scheduler.set(Scheduler.S_FLUSH, 50);
        var armed = Scheduler.armCount;
        Scheduler.fireNext();
        if (cb.calls != 1 || cb.order != 1 || Scheduler.armCount != armed + 1 || Scheduler.armedDelay != 50
            || !Scheduler.isActive(Scheduler.S_FLUSH)) { return false; }
        Scheduler.fireNext();
        if (cb.order != 12 || !Scheduler.isActive(Scheduler.S_TASK)) { return false; }
        Scheduler.fireNext();
        for (var i = 0; i < Scheduler.N_SLOTS; i++) { Scheduler.clear(i); }
        return cb.order == 124 && Scheduler.activeMask() == 0 && Scheduler.armedDelay == -1
            && !Scheduler.fireNext();
    }

    // W2D 지연 재무장: 더 늦은 예약(markDirty 연타)은 Timer stop/start 0회 · due 만 이동.
    // 더 이른 예약은 즉시 재무장, 일찍 깬 발화는 콜백 없이 남은 시간으로 1회 재무장.
    (:test, :suiteB)
    function lazyRearmOnLaterDue(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var cb = new TimerCallbacks(false);
        Scheduler.onTestSlot = new Lang.Method(cb, :fire);
        Scheduler.set(Scheduler.S_FLUSH, 2500);
        var armed = Scheduler.armCount;
        for (var i = 0; i < 10; i++) {
            Scheduler.advance(100);
            Scheduler.set(Scheduler.S_FLUSH, 2500);
        }
        if (Scheduler.armCount != armed || Scheduler.dueOf(Scheduler.S_FLUSH) != 3500) { return false; }
        Scheduler.set(Scheduler.S_HOLD, 550);
        if (Scheduler.armCount != armed + 1 || Scheduler.armedDelay != 550) { return false; }
        Scheduler.clear(Scheduler.S_HOLD);
        if (Scheduler.armCount != armed + 1) { return false; }
        Scheduler.fireNext();
        if (cb.calls != 0 || Scheduler.armCount != armed + 2 || Scheduler.armedDelay != 1950) { return false; }
        Scheduler.fireNext();
        return cb.calls == 1 && cb.order == Scheduler.S_FLUSH + 1 && Scheduler.armedDelay == -1;
    }

    (:test, :suiteB)
    function wrapAndDelayedTick(logger as Test.Logger) as Boolean {
        Fixture.reset();
        if (!Bytes.before(0x7FFFFFF0, 0x80000010) || !Bytes.before(0xFFFFFFF0, 0x10)
            || Bytes.before(0x10, 0xFFFFFFF0)) { return false; }
        var cb = new TimerCallbacks(true);
        Scheduler.onTestSlot = new Lang.Method(cb, :fire);
        Scheduler.useFake(0x7FFFFFF0, Fixture.EPOCH);
        Scheduler.set(Scheduler.S_TICK, 32);
        if (Scheduler.armedDelay != 50 || Scheduler.dueOf(Scheduler.S_TICK) != 0x80000010) { return false; }
        Scheduler.useFake(0x80001010, Fixture.EPOCH + 4);
        Scheduler.onFire();
        var next = Scheduler.ms() + 1000;
        Scheduler.onFire(); // a stale/duplicate callback must not repeat the tick
        return cb.calls == 1 && Scheduler.dueOf(Scheduler.S_TICK) == next;
    }
}
