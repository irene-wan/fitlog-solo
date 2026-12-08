// test/TestHooks.mc — 테스트 전용 관찰 훅. 모듈을 test/ 에서 다시 열어 release 코드 크기에서 제외한다.
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

module Scheduler {
    function activeMask() as Number {
        return _active;
    }

    function dueOf(slot as Number) as Number {
        return _due[slot];
    }

    function fireNext() as Boolean {
        if (armedDelay < 0) {
            return false;
        }
        // 지연 재무장(W2D): 네이티브 Timer 는 무장 시각 기준 _armedAt 에 깬다 (이미 지났으면 즉시).
        var d = _armedAt - ms();
        advance(d > 0 ? d : 0);
        onFire();
        return true;
    }
}

module Bytes {
    function crcRange(b as ByteArray, from as Number, to as Number) as Number {
        return crc16(b, from, to, -1, 0);
    }
}

module HistoryCodec {
    function l1Flags(b as ByteArray, ex as Number) as Number {
        var o = l1Find(b, ex);
        return (o < 0) ? 0 : (b[o + E_FLAGS] & 0xFF);
    }
}

module SessionCore {
    function slBadge(s as Number) as Number {
        return readS16(buf, _so(s) + SR_BADGE);
    }

    // 슬롯 내 본세트 번호(1부터).
    function mainNo(i as Number) as Number {
        var n = 0;
        for (var k = slotByte(setByte(i, SE_SLOT), SR_FIRST); k <= i; k++) {
            if (isMain(k)) {
                n++;
            }
        }
        return n;
    }
}

module Feedback {
    function remaining() as Number {
        return _left;
    }
}

module Scheduler {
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
