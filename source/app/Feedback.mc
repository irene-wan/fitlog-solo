// app/Feedback.mc — 진동 (docs/10 v2.4 §1-1).
//   EV_REST_DUE   : 여유 5회 VibeProfile(100, 600), 주기 1100ms (600 ON / 500 OFF)
//   EV_TIMED_DONE : 차분 2회 VibeProfile(100, 500), 주기 900ms
//   EV_SET_DONE   : 무진동 (마지막 세트 수동 완료 포함). ENTER_SET·이탈·Undo 는 남은 펄스 취소.
// 펄스 간격은 단일 Scheduler S_VIBE 슬롯 (별도 Timer 0).
import Toybox.Attention;
import Toybox.Lang;

module Feedback {
    const REST_ON_MS = 600;
    const REST_PERIOD_MS = 1100;
    const TIMED_ON_MS = 500;
    const TIMED_PERIOD_MS = 900;

    var _left = 0;
    var _on = REST_ON_MS;
    var _period = REST_PERIOD_MS;
    var _pattern as Array<Attention.VibeProfile>? = null;

    function cancel() as Void {
        _left = 0;
        Scheduler.clear(Scheduler.S_VIBE);
    }

    function event(e as Number) as Void {
        if (e == EV_ENTER_SET || e == EV_LEAVE || e == EV_SET_UNDONE) {
            cancel();
        } else if (e == EV_REST_DUE || e == EV_TIMED_DONE) {
            var rest = e == EV_REST_DUE;
            _prepare(rest ? 5 : 2, rest ? REST_ON_MS : TIMED_ON_MS, rest ? REST_PERIOD_MS : TIMED_PERIOD_MS);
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
