// Both activities use the display tick and the same monotonic countdown.
import Toybox.Lang;

module CardioEngine {
    const SETUP = 1;
    const RUNNING = 2;
    const PAUSED = 3;
    const SUMMARY = 4;
    var state = 0;
    var mode = 0;  // 0 interval running, 1 incline walking.
    var preset = 0;
    var field = 0;
    var run = 60;
    var rest = 60;
    var rounds = 8;
    var round = 1;
    var recovery = false;
    var showHr = false;
    var due = 0;
    var left = 0;
    var warning = 0;
    var _presets as ByteArray = [60, 60, 8, 30, 90, 10, 120, 60, 6]b;

    function label(index as Number) as String { return index == 0 ? "인터벌 러닝" : "인클라인 워킹"; }

    function open(index as Number) as Number {
        mode = index;
        state = SETUP;
        preset = 0;
        field = 0;
        _defaults();
        if (mode == 1) { run = 1800; }
        return CM_UI;
    }

    function _defaults() as Void {
        var o = (preset % 3) * 3;
        run = _presets[o];
        rest = _presets[o + 1];
        rounds = _presets[o + 2];
    }

    function visibleHr() as Boolean { return showHr && state == RUNNING; }

    function seconds() as Number {
        return ceilDiv(state == RUNNING ? maxInt(0, due - Clocks.ms()) : left, 1000);
    }

    function elapsedSec() as Number {
        return (round - 1) * (run + rest) + (recovery ? run + rest : run) - seconds();
    }

    function pause() as Void {
        if (state == RUNNING) {
            left = maxInt(0, due - Clocks.ms());
            state = PAUSED;
            Feedback.cancel();
        }
    }

    function key(k as Number) as Number {
        if (state == SETUP) {
            var dir = k == Keymap.UP ? 1 : (k == Keymap.DOWN ? -1 : 0);
            if (dir != 0) {
                if (mode == 1) { run = clampInt(run + dir * 300, 300, 7200); }
                else if (field == 0) {
                    preset = (preset - dir + 4) % 4;
                    _defaults();
                } else if (field == 1) { run = clampInt(run + dir * 5, 5, 600); }
                else if (field == 2) { rest = clampInt(rest + dir * 5, 5, 600); }
                else { rounds = clampInt(rounds + dir, 1, 20); }
            } else if (k == Keymap.BACK) {
                if (field == 0) { state = 0; } else { field--; }
            } else if (k == Keymap.START) {
                if (mode == 0 && preset == 3 && field < 3) { field++; }
                else {
                    state = RUNNING;
                    round = 1;
                    recovery = false;
                    due = Clocks.ms() + run * 1000;
                    warning = 0;
                    showHr = false;
                    Feedback.start(1, 120, 0);
                }
            } else { return 0; }
        } else if (state == SUMMARY) {
            if (k != Keymap.BACK && k != Keymap.START) { return 0; }
            state = 0;
        } else if (k == Keymap.UP || k == Keymap.DOWN) {
            showHr = !showHr;
        } else if (k == Keymap.START) {
            if (state == RUNNING) { pause(); }
            else {
                due = Clocks.ms() + left;
                state = RUNNING;
            }
        } else if (k == Keymap.BACK && state == PAUSED) { state = SUMMARY; }
        else { return 0; }
        return CM_UI;
    }

    function tick() as Number {
        var now = Clocks.ms();
        var changed = false;
        while (now - due >= 0) {
            if (mode == 1 || (recovery && round == rounds)) {
                left = 0;
                state = SUMMARY;
                Feedback.start(2, 250, 430);
                return CM_UI;
            }
            if (recovery) { round++; }
            recovery = !recovery;
            due += (recovery ? rest : run) * 1000;
            warning = 0;
            changed = true;
        }
        var sec = seconds();
        if (changed) { Feedback.start(2, 250, 430); }
        else if (mode == 0 && sec <= 3 && sec != warning) { Feedback.start(1, 80, 0); }
        warning = sec;
        return CM_TIMER;
    }
}
