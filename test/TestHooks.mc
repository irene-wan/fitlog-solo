// test/TestHooks.mc — 테스트 전용 관찰 훅. 모듈을 test/ 에서 다시 열어 release 코드 크기에서 제외한다.
import Toybox.Lang;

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
        var d = _armedAt - Clocks.ms();
        Clocks.advance(d > 0 ? d : 0);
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

module SessionStore {
    function slBadge(s as Number) as Number {
        return Bytes.s16(buf, _so(s) + SR_BADGE);
    }

    // 슬롯 내 본세트 번호(1부터).
    function mainNo(i as Number) as Number {
        var n = 0;
        for (var k = slFirst(stSlot(i)); k <= i; k++) {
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
