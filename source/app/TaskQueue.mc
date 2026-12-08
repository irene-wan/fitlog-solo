// Cold jobs run one per timer pass. A popped job can enqueue its continuation.
import Toybox.Lang;

module TaskQueue {
    const BOOT = 1;
    const PLAN = 2;
    const SIZE = 8;
    var _job as ByteArray = new [SIZE]b;
    var _arg as ByteArray = new [SIZE]b;
    var _rev as Array<Number> = new Array<Number>[SIZE];
    var _slotRev as Array<Number> = new Array<Number>[SIZE];
    var _head = 0;
    var _count = 0;
    var sessionRevision = 0;
    var slotRevision = 0;

    function clear() as Void {
        _head = 0;
        _count = 0;
        Scheduler.clear(Scheduler.S_TASK);
    }

    function push(job as Number, arg as Number) as Boolean {
        if (_count == SIZE) {
            return false;
        }
        var i = (_head + _count) % SIZE;
        _job[i] = job;
        _arg[i] = arg;
        _rev[i] = sessionRevision;
        _slotRev[i] = slotRevision;
        _count++;
        Scheduler.setEarliest(Scheduler.S_TASK, Scheduler.MIN_DELAY);
        return true;
    }

    function run() as Number {
        if (_count == 0) {
            return 0;
        }
        var i = _head;
        _head = (_head + 1) % SIZE;
        _count--;
        var mask = 0;
        if (_rev[i] == sessionRevision && _slotRev[i] == slotRevision) {
            var arg = Bytes.u8(_arg, i);
            mask = _job[i] == BOOT ? Preloader.bootStep(arg) : Preloader.planStep(arg);
        }
        if (_count > 0) {
            Scheduler.setEarliest(Scheduler.S_TASK, Scheduler.MIN_DELAY);
        }
        return mask;
    }
}
