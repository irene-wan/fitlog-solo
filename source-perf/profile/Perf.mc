// Integer-only capture. CSV formatting and log I/O are confined to cold drain calls (hide/stop only:
// 운동 중 println 은 플래시 I/O 와 입력 콜백을 교란한다, docs/12 §2).
// I 행 (형식 2.1): I,t,action,total,mem,vm,dc,taps,logic,early
//   total = 원시 콜백(누름 또는 behavior) → 그리기 끝 · logic = 병합된 입력 처리 합(콜백 진입→액션 끝)
//   vm = onUpdate 진입 → prepareFrame 끝(ViewModel) · dc = prepareFrame 끝 → clear + Wireframe.render 끝
//   total − logic − vm − dc = requestUpdate → onUpdate 대기. early = 1 이면 onKeyPressed 미리보기 경로.
//   링 레코드 19B 유지: a = action | taps<<8 | early<<16 | logic<<17, c = mem | vm<<17 (각 13bit 클램프).
import Toybox.Lang;
import Toybox.System;

module Perf {
    const ENABLED = true;
    const BUILD = "profile";
    const CAPACITY = 96;          // 19B × 96 = 1,824B. Overflow is reported by drain().
    const REC = 19;
    const INPUT = 1;
    const SAVE = 2;
    const LOAD = 3;
    const MEMORY = 4;
    const WAKE = 5;
    const ERROR = 6;

    var _ring as ByteArray = new [CAPACITY * REC]b;
    var _n = 0;
    var _lost = 0;
    var _inT0 = 0;
    var _tIn = 0;
    var _logic = 0;
    var _early = 0;
    var _tU = 0;
    var _tV = 0;
    var _pressEarly = false;
    var _taps = 0;
    var _action = 0;
    var _peak = 0;
    var _lastMem = 0;
    var _wakes = 0;
    var _wakeStart = 0;
    var _ioT0 = 0;

    function _push(kind as Number, t as Number, a as Number, b as Number, c as Number, d as Number) as Void {
        if (_n == CAPACITY) {
            _lost++;
            return;
        }
        var o = _n * REC;
        _ring[o] = kind;
        writeU32(_ring, o + 1, t);
        writeU32(_ring, o + 5, a);
        writeU32(_ring, o + 9, b);
        writeU32(_ring, o + 13, c);
        writeU16(_ring, o + 17, d);
        _n++;
    }

    function boot() as Void {
        var stats = System.getSystemStats();
        System.println("B," + Scheduler.ep() + ",2.1," + SeedMeta.SEED_REV + "," + stats.totalMemory);
        _wakeStart = System.getTimer();
    }

    function inputBegin(early as Boolean) as Void {
        _tIn = System.getTimer();
        _pressEarly = early;
    }

    function inputEnd(code as Number) as Void {
        var at = System.getTimer();
        if (_taps == 0) {
            _inT0 = _tIn;
            _early = _pressEarly ? 1 : 0;
            _logic = 0;
        }
        _action = code;
        _logic += at - _tIn;
        _taps++;
    }

    function inputCancel() as Void {}

    function frameBegin() as Void { _tU = System.getTimer(); }

    function frameMid() as Void { _tV = System.getTimer(); }

    function frameEnd() as Void {
        if (_taps != 0) {
            var t = System.getTimer();
            _push(INPUT, t, _action | (minInt(_taps, 255) << 8) | (_early << 16)
                    | (clampInt(_logic, 0, 0x1FFF) << 17),
                t - _inT0, (_lastMem & 0x1FFFF) | (clampInt(_tV - _tU, 0, 0x1FFF) << 17),
                clampInt(t - _tV, 0, 0xFFFF));
            _taps = 0;
        }
    }

    function ioBegin() as Void { _ioT0 = System.getTimer(); }

    function ioEnd(write as Boolean, key as Number, bytes as Number, checksum as Number) as Void {
        var t = System.getTimer();
        var elapsed = t - _ioT0;
        _push(write ? SAVE : LOAD, t, key, write ? bytes : elapsed, write ? elapsed : bytes, write ? checksum : 0);
    }

    function mem(tag as Number) as Void {
        _lastMem = System.getSystemStats().usedMemory;
        _peak = maxInt(_peak, _lastMem);
        _push(MEMORY, System.getTimer(), tag, _lastMem, _peak, 0);
    }

    function wake() as Void {
        var t = System.getTimer();
        _wakes++;
        if (t - _wakeStart >= 60000) {
            _push(WAKE, t, _wakes, SessionCore.phase(), 0, 0);
            _wakeStart = t;
            _wakes = 0;
        }
    }

    function invariant(ok as Boolean, code as Number) as Void {
        if (!ok) { event(code, 0); }
    }

    function event(code as Number, detail as Number) as Void {
        _push(ERROR, System.getTimer(), code, detail, 0, 0);
    }

    function drain() as Void {
        for (var i = 0; i < _n; i++) {
            var o = i * REC;
            var kind = _ring[o];
            var t = readU32(_ring, o + 1);
            var a = readU32(_ring, o + 5);
            var b = readU32(_ring, o + 9);
            var c = readU32(_ring, o + 13);
            if (kind == INPUT) {
                System.println("I," + t + "," + (a & 0xFF) + "," + b + "," + (c & 0x1FFFF) + "," + ((c >> 17) & 0x1FFF)
                    + "," + readU16(_ring, o + 17) + "," + ((a >> 8) & 0xFF) + "," + ((a >> 17) & 0x1FFF) + "," + ((a >> 16) & 1));
            } else {
                var prefix = kind == SAVE ? "S," : kind == LOAD ? "L," : kind == MEMORY ? "M," : kind == WAKE ? "W," : "E,";
                var line = prefix + t + "," + a + "," + b;
                if (kind <= MEMORY) { line += "," + c; }
                if (kind == SAVE) { line += "," + readU16(_ring, o + 17); }
                System.println(line);
            }
        }
        if (_lost != 0) { System.println("E," + System.getTimer() + ",lost," + _lost); }
        _n = 0;
        _lost = 0;
    }
}
