// app/Scheduler.mc — 앱 전체 단일 Timer (docs/10 §1-5.1).
// onFire(): 만료 슬롯 스냅샷 → 콜백 중 set/clear 는 _due/_active 만 갱신 → 단일 출구에서 1회 재무장.
// _active == 0 이면 Timer.stop() (완전 0Hz). 시각 비교는 getTimer 모듈러 (a-b)<0 전용.
import Toybox.Lang;
import Toybox.Timer;
import Toybox.System;
import Toybox.Time;

module Scheduler {
    const S_TICK = 0;     // 1Hz 표시 틱 (휴식·시간 운동 진행 중만)
    const S_FLUSH = 1;    // 디바운스 저장
    const S_VIBE = 2;     // 진동 펄스 간격
    const S_TASK = 3;     // Cold 작업 큐
    const S_HOLD = 4;     // 키 가드 (Phase 1 비활성 예약)
    const S_FIT = 5;
    const N_SLOTS = 6;
    const MIN_DELAY = 50; // Connect IQ Timer 하한

    (:testSupport) var onTestSlot as Method? = null;
    (:testSupport) var armCount as Number = 0;
    (:testSupport) var stopCount as Number = 0;
    var armedDelay as Number = -1;     // 마지막 무장 지연 (-1 = 정지)
    var _armedAt as Number = 0;        // 네이티브 Timer 발화 예정 시각 (armedDelay >= 0 일 때만 유효)
    var _due as Array<Number> = new Array<Number>[N_SLOTS];
    var _active as Number = 0;
    var _inFire as Boolean = false;
    var _edited = 0;
    var _timer as Timer.Timer? = null;
    var _cb as Method? = null;

    function reset() as Void {
        _active = 0;
        _inFire = false;
        _resetCounts();
        armedDelay = -1;
        if (_timer != null) {
            (_timer as Timer.Timer).stop();
        }
    }

    (:testSupport)
    function isActive(slot as Number) as Boolean {
        return (_active & (1 << slot)) != 0;
    }

    // 지연 재무장 (W2D): 이미 같거나 더 이른 발화가 무장돼 있으면 due 만 갱신하고 Timer.stop/start 0회.
    // 일찍 깬 onFire 는 아직 due 가 아닌 슬롯을 건너뛰고 남은 시간으로 1회 재무장한다 (입력마다 재무장 제거).
    function set(slot as Number, delayMs as Number) as Void {
        var due = ms() + ((delayMs < 0) ? 0 : delayMs);
        _due[slot] = due;
        _active |= (1 << slot);
        if (_inFire) {
            _edited |= 1 << slot;
        } else if (armedDelay < 0 || due - _armedAt < 0) {
            _arm();
        }
    }

    // 이미 더 이른 예약이 있으면 유지 (병합).
    function setEarliest(slot as Number, delayMs as Number) as Void {
        var at = ms() + ((delayMs < 0) ? 0 : delayMs);
        if ((_active & (1 << slot)) != 0 && at - _due[slot] >= 0) {
            return;
        }
        set(slot, delayMs);
    }

    // 마지막 슬롯이 꺼질 때만 Timer 를 멈춘다 (완전 0Hz). 남은 슬롯이 있으면 무장 유지 → 일찍 깨면 재무장.
    function clear(slot as Number) as Void {
        var bit = 1 << slot;
        if (_inFire) {
            _edited |= bit;
            _active &= ~bit;
        } else if ((_active & bit) != 0) {
            _active &= ~bit;
            if (_active == 0) {
                _arm();
            }
        }
    }

    function onFire() as Void {
        Perf.wake();
        _inFire = true;
        _edited = 0;
        var now = ms();
        var snap = 0;
        for (var s = 0; s < N_SLOTS; s++) {
            if ((_active & (1 << s)) != 0 && now - _due[s] >= 0) {
                snap |= (1 << s);
            }
        }
        // Flash work gets a fresh timer turn after any due display or haptic work.
        if ((snap & ((1 << S_TICK) | (1 << S_VIBE) | (1 << S_HOLD))) != 0) {
            snap &= ~((1 << S_FLUSH) | (1 << S_TASK) | (1 << S_FIT));
        } else if ((snap & (1 << S_FIT)) != 0) {
            snap &= ~((1 << S_FLUSH) | (1 << S_TASK));
        } else if ((snap & (1 << S_FLUSH)) != 0) {
            snap &= ~(1 << S_TASK);
        }
        _active &= ~snap;
        for (var s2 = 0; s2 < N_SLOTS; s2++) {
            if ((snap & ~_edited & (1 << s2)) != 0) {
                _deliver(s2);
            }
        }
        _inFire = false;
        _arm();
    }

    // 단일 출구: 최신 시각 기준 최소 deadline 으로 1회만 stop/start.
    function _arm() as Void {
        if (_active == 0) {
            _stop();
            armedDelay = -1;
            return;
        }
        var now = ms();
        var best = 0;
        var found = false;
        for (var s = 0; s < N_SLOTS; s++) {
            if ((_active & (1 << s)) != 0) {
                var d = _due[s] - now;
                if (!found || d < best) {
                    best = d;
                    found = true;
                }
            }
        }
        if (best < MIN_DELAY) {
            best = MIN_DELAY;
        }
        armedDelay = best;
        _armedAt = now + best;
        _start(best);
    }

    (:device)
    function _resetCounts() as Void {}

    (:testSupport)
    function _resetCounts() as Void {
        armCount = 0;
        stopCount = 0;
    }

    (:device)
    function _deliver(slot as Number) as Void { Dispatcher.onSlot(slot); }

    (:testSupport)
    function _deliver(slot as Number) as Void {
        var cb = onTestSlot;
        if (cb == null) { Dispatcher.onSlot(slot); } else { cb.invoke(slot); }
    }

    (:device)
    function _stop() as Void {
        if (_timer != null) { (_timer as Timer.Timer).stop(); }
    }

    (:testSupport)
    function _stop() as Void {
        if (armedDelay != -1) { stopCount++; }
    }

    (:testSupport)
    function _start(best as Number) as Void { armCount++; }

    (:device)
    function _start(best as Number) as Void {
        if (_timer == null) {
            _timer = new Timer.Timer();
            _cb = new Lang.Method(Scheduler, :onFire);
        }
        var t = _timer as Timer.Timer;
        t.stop();
        t.start(_cb as Method, best, false);
    }

    const BOOT = 1;
    const PLAN = 2;
    const EDIT = 3;
    var _job = 0;
    var _arg = 0;

    function clearTask() as Void {
        _job = 0;
        clear(S_TASK);
    }

    function queueTask(job as Number, arg as Number) as Boolean {
        if (_job != 0) { return false; }
        _job = job;
        _arg = arg;
        setEarliest(S_TASK, MIN_DELAY);
        return true;
    }

    (:device)
    var _ep0 as Number = 0;
    (:device)
    var _t0 as Number = 0;

    (:device)
    function resync() as Void {
        _t0 = System.getTimer();
        _ep0 = Time.now().value();
    }

    (:device)
    function ms() as Number {
        return System.getTimer();
    }

    (:device)
    function ep() as Number {
        return _ep0 + (System.getTimer() - _t0) / 1000;
    }

    // SessionCore 에 현재 시각 주입 (dispatch/tick 직전).
    (:device)
    function sync() as Void {
        var now = System.getTimer();
        var elapsed = now - _t0;
        var core = SessionCore;
        core.nowMs = now;
        core.nowEp = _ep0 + elapsed / 1000;
        core.nowSubMs = elapsed % 1000;
    }
}
