// The FR55 motor runs at a fixed duty cycle. Short pulses keep the taps gentle.
// Scheduler.S_VIBE spaces individual pulses without a separate timer.
import Toybox.Attention;
import Toybox.Lang;

module Feedback {
    const REST_ON_MS = 160;
    const TIMED_ON_MS = 180;
    const COMPLETION_PERIOD_MS = 550;

    var _left = 0;
    var _on = REST_ON_MS;
    var _period = COMPLETION_PERIOD_MS;
    var _pattern as Array<Attention.VibeProfile>? = null;

    function cancel() as Void {
        _left = 0;
        Scheduler.clear(Scheduler.S_VIBE);
    }

    function event(e as Number) as Void {
        if (e == EV_ENTER_SET || e == EV_SET_DONE || e == EV_LEAVE || e == EV_SET_UNDONE) {
            cancel();
        } else if (e == EV_REST_DUE || e == EV_TIMED_DONE) {
            var rest = e == EV_REST_DUE;
            _prepare(rest ? 3 : 2, rest ? REST_ON_MS : TIMED_ON_MS, COMPLETION_PERIOD_MS);
            pulse();
        }
    }

    function start(n as Number, duration as Number, period as Number) as Void {
        _prepare(n, duration, period);
        Scheduler.set(Scheduler.S_VIBE, Scheduler.MIN_DELAY);
    }

    function _prepare(n as Number, duration as Number, period as Number) as Void {
        cancel();
        _left = n;
        _period = period;
        if (_on != duration) { _on = duration; _pattern = null; }
    }

    (:testSupport)
    function onMs() as Number {
        return _on;
    }

    (:testSupport)
    function periodMs() as Number {
        return _period;
    }

    function pulse() as Void {
        if (_left == 0) {
            return;
        }
        if (Attention has :vibrate) {
            if (_pattern == null) {
                _pattern = [new Attention.VibeProfile(100, _on)];
            }
            Attention.vibrate(_pattern as Array<Attention.VibeProfile>);
        }
        _left--;
        if (_left > 0) {
            Scheduler.set(Scheduler.S_VIBE, _period);
        }
    }
}
