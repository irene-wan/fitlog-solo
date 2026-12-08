// app/Clocks.mc — 시계 단일 출처. getTimer(ms, 모듈러 비교 전용) + epoch(초).
// Hot 경로 할당 0: epoch 는 부팅/복귀 시 1회 Time.now() 로 기준을 잡고 getTimer 차분으로 계산한다.
// 테스트는 fake 모드로 ms/epoch 를 직접 제어한다.
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

module Clocks {
    var fake as Boolean = false;
    var fakeMs as Number = 0;
    var fakeEp as Number = 0;
    var _fakeSub = 0;
    var _ep0 as Number = 0;
    var _t0 as Number = 0;

    function resync() as Void {
        if (fake) {
            return;
        }
        _t0 = System.getTimer();
        _ep0 = Time.now().value();
    }

    function ms() as Number {
        return fake ? fakeMs : System.getTimer();
    }

    function ep() as Number {
        if (fake) {
            return fakeEp;
        }
        return _ep0 + (System.getTimer() - _t0) / 1000;
    }

    // SessionCore 에 현재 시각 주입 (dispatch/tick 직전).
    function sync() as Void {
        var now = ms();
        var elapsed = now - _t0;
        SessionCore.setClock(now, fake ? fakeEp : _ep0 + elapsed / 1000);
        SessionCore.nowSubMs = fake ? _fakeSub : elapsed % 1000;
    }

    // ---- 테스트 전용 -------------------------------------------------------------------
    function useFake(msV as Number, epV as Number) as Void {
        fake = true;
        fakeMs = msV;
        fakeEp = epV;
        _fakeSub = ((msV % 1000) + 1000) % 1000;
    }

    function advance(d as Number) as Void {
        fakeMs += d;
        _fakeSub += d;
        fakeEp += _fakeSub / 1000;
        _fakeSub %= 1000;
    }
}
