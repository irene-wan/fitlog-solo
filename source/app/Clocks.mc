// app/Clocks.mc — 시계 단일 출처. getTimer(ms, 모듈러 비교 전용) + epoch(초).
// Hot 경로 할당 0: epoch 는 부팅/복귀 시 1회 Time.now() 로 기준을 잡고 getTimer 차분으로 계산한다.
// 테스트는 fake 모드로 ms/epoch 를 직접 제어한다.
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

(:device)
module Clocks {
    var _ep0 as Number = 0;
    var _t0 as Number = 0;

    function resync() as Void {
        _t0 = System.getTimer();
        _ep0 = Time.now().value();
    }

    function ms() as Number {
        return System.getTimer();
    }

    function ep() as Number {
        return _ep0 + (System.getTimer() - _t0) / 1000;
    }

    // SessionCore 에 현재 시각 주입 (dispatch/tick 직전).
    function sync() as Void {
        var now = System.getTimer();
        var elapsed = now - _t0;
        var core = SessionCore;
        core.nowMs = now;
        core.nowEp = _ep0 + elapsed / 1000;
        core.nowSubMs = elapsed % 1000;
    }
}
