// source-perf/debug/Perf.mc — debug/test 빌드: 계측 카운터 + 불변식 위반 기록 (println 은 drain 에서만).
import Toybox.Lang;
import Toybox.System;

module Perf {
    const ENABLED = true;
    const BUILD = "debug";

    var inputs as Number = 0;
    var frames as Number = 0;
    var writes as Number = 0;
    var reads as Number = 0;
    var wakes as Number = 0;
    var violations as Number = 0;
    var lastViolation as Number = 0;
    var memPeak as Number = 0;
    var _ioT0 as Number = 0;
    var ioMaxMs as Number = 0;

    function boot() as Void {}

    function event(code as Number, detail as Number) as Void {
        invariant(false, code);
    }

    var early as Number = 0;

    function inputBegin(e as Boolean) as Void {
        inputs++;
        if (e) {
            early++;
        }
    }

    function inputEnd() as Void {
    }

    function inputCancel() as Void {
    }

    function inputAction(code as Number) as Void {
    }

    function frameBegin() as Void {
    }

    function frameMid() as Void {
    }

    function frameEnd() as Void {
        frames++;
    }

    function ioBegin() as Void {
        _ioT0 = System.getTimer();
    }

    function ioEnd(write as Boolean, key as Number, bytes as Number, checksum as Number) as Void {
        if (write) {
            writes++;
        } else {
            reads++;
        }
        var d = System.getTimer() - _ioT0;
        if (d > ioMaxMs) {
            ioMaxMs = d;
        }
    }

    function mem(tag as Number) as Void {
        var u = System.getSystemStats().usedMemory;
        if (u > memPeak) {
            memPeak = u;
        }
    }

    function wake() as Void {
        wakes++;
    }

    function invariant(ok as Boolean, code as Number) as Void {
        if (!ok) {
            violations++;
            lastViolation = code;
        }
    }

    function drain() as Void {
        if (violations > 0) {
            System.println("INVARIANT " + violations + " last=" + lastViolation);
            violations = 0;
        }
    }
}
