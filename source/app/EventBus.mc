import Toybox.Lang;

module EventBus {
    const SIZE = 8;
    var _events as ByteArray = new [SIZE]b;
    var _head = 0;
    var _count = 0;

    function collect() as Void {
        for (var i = 0; i < SessionCore.evN; i++) {
            // Drain at capacity before enqueueing. Control events never get dropped.
            if (_count == SIZE) {
                drain();
            }
            _events[(_head + _count) % SIZE] = SessionCore.ev[i];
            _count++;
        }
        SessionCore.evN = 0;
    }

    function drain() as Void {
        while (_count > 0) {
            Feedback.event(Bytes.u8(_events, _head));
            _head = (_head + 1) % SIZE;
            _count--;
        }
    }
}
