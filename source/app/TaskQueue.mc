// Boot and routine planning each schedule one continuation per cold timer pass.
import Toybox.Lang;

module TaskQueue {
    const BOOT = 1;
    const PLAN = 2;
    const EDIT = 3;
    var _job = 0;
    var _arg = 0;

    function clear() as Void {
        _job = 0;
        Scheduler.clear(Scheduler.S_TASK);
    }

    function push(job as Number, arg as Number) as Boolean {
        if (_job != 0) { return false; }
        _job = job;
        _arg = arg;
        Scheduler.setEarliest(Scheduler.S_TASK, Scheduler.MIN_DELAY);
        return true;
    }

    function run() as Number {
        var job = _job;
        _job = 0;
        if (job == 0) { return 0; }
        return job == BOOT ? Preloader.bootStep(_arg) : (job == EDIT ? SessionEdit.step(_arg) : Preloader.planStep(_arg));
    }
}
