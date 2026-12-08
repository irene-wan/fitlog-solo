import Toybox.Lang;

module EventBus {
    // SessionCore collects the events synchronously. Drain before the next action or tick.
    function drain() as Void {
        for (var i = 0; i < SessionCore.evN; i++) {
            Feedback.event(SessionCore.ev[i] & 0xFF);
        }
        SessionCore.evN = 0;
    }
}
