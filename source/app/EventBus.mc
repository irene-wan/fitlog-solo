import Toybox.Lang;

module EventBus {
    // SessionCore collects the events synchronously. Drain before the next action or tick.
    function drain() as Void {
        for (var i = 0; i < SessionCore.evN; i++) {
            var e = SessionCore.ev[i];
            Feedback.event(e);
            FitSink.event(e);
        }
        SessionCore.evN = 0;
    }
}
