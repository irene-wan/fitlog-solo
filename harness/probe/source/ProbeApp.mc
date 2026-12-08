import Toybox.Application;
import Toybox.Application.Storage;
import Toybox.Attention;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// FITPROBE — FR55 실기기 측정 전용 (docs/10 §4-6). v2.4 확정값:
//   VibeProbe  : 여유 5회 VibeProfile(100, 600) / 주기 1100ms, 시간 완료 2회 (100, 500) / 900ms
//   KeyProbe   : HOLD START(600ms)·HOLD BACK(500ms) 1회성 타이머 — onKeyPressed/Released 전달·순서 검증
//   FlashProbe : 프로필 216B · 세션 1,144B · 4KB 쓰기/읽기 ms (SPI Flash 실측)
class ProbeApp extends Application.AppBase {
    function initialize() { AppBase.initialize(); }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var v = new ProbeView();
        return [v, new ProbeKeys(v)];
    }
}

class ProbeView extends WatchUi.View {
    var names as Array<String> = ["KeyProbe", "FlashProbe", "MemProbe", "VibeProbe", "TextProbe", "ResProbe", "LogProbe"];
    var selected = 0;
    var active = false;
    var option = 0;
    var line1 = "";
    var line2 = "";
    var line3 = "";
    var timer as Timer.Timer;
    var holdTimer as Timer.Timer;
    var repeats = 0;
    var periodMs = 1100;
    var vibration as Array<Attention.VibeProfile> = [new Attention.VibeProfile(100, 600)];
    var flashBuffer as ByteArray? = null;
    var lastKeyAt = 0;
    var holdKey = 0;
    var holdAt = 0;
    var holdFired = false;

    function initialize() {
        View.initialize();
        timer = new Timer.Timer();
        holdTimer = new Timer.Timer();
    }

    function onShow() as Void { key("show", 0); }
    function onHide() as Void {
        timer.stop();
        holdTimer.stop();
        holdKey = 0;
        repeats = 0;
        key("hide", 0);
    }

    // HOLD START / HOLD BACK: 누름 시 1회성 타이머(600/500ms) 무장 → 떼기 전 만료 = 홀드 인식.
    function holdBegin(code as Number) as Void {
        if (!active || selected != 0 || (code != WatchUi.KEY_ENTER && code != WatchUi.KEY_ESC)) { return; }
        holdTimer.stop();
        holdKey = code;
        holdAt = System.getTimer();
        holdFired = false;
        holdTimer.start(method(:holdDue), code == WatchUi.KEY_ENTER ? 600 : 500, false);
    }

    function holdDue() as Void {
        if (holdKey == 0) { return; }
        holdFired = true;
        var dt = System.getTimer() - holdAt;
        key(holdKey == WatchUi.KEY_ENTER ? "HOLD_START" : "HOLD_BACK", dt);
        System.println("H," + System.getTimer() + "," + holdKey + ",fire," + dt);
    }

    function holdEnd(code as Number) as Void {
        if (holdKey == 0 || code != holdKey) { return; }
        holdTimer.stop();
        var dt = System.getTimer() - holdAt;
        System.println("H," + System.getTimer() + "," + code + ",release," + dt + "," + (holdFired ? 1 : 0));
        key(holdFired ? "hold-release" : "short", dt);
        holdKey = 0;
    }

    function key(name as String, code as Number) as Void {
        if (active && selected == 0) {
            var now = System.getTimer();
            line3 = line2;
            line2 = line1;
            line1 = name + " " + code + " @" + now;
            System.println("K," + now + "," + name + "," + code + "," + (now - lastKeyAt));
            lastKeyAt = now;
            WatchUi.requestUpdate();
        }
    }

    function move(n as Number) as Void {
        if (!active) {
            selected = (selected + n + names.size()) % names.size();
        } else if (selected != 0) {
            option = (option + n + 3) % 3;
        }
        WatchUi.requestUpdate();
    }

    function select() as Void {
        if (!active) {
            active = true;
            option = 0;
            line1 = "";
            line2 = "";
            line3 = "";
            if (selected != 0) { run(); }
        } else if (selected != 0) {
            run();
        }
        WatchUi.requestUpdate();
    }

    function back() as Boolean {
        if (!active) { return false; }
        if (selected == 0) { return true; }
        menu();
        return true;
    }

    function menu() as Void {
        active = false;
        timer.stop();
        holdTimer.stop();
        holdKey = 0;
        repeats = 0;
        flashBuffer = null;
        WatchUi.requestUpdate();
    }

    function run() as Void {
        try {
            switch (selected) {
                case 1: flash(); break;
                case 2: mem(); break;
                case 3: vibe(); break;
                case 4: textProbe(); break;
                case 5: resourceProbe(); break;
                case 6: logProbe(); break;
            }
        } catch (e) {
            line1 = "Probe error";
            line2 = e.getErrorMessage();
            System.println("E," + System.getTimer() + "," + selected + ",probe");
        }
    }

    function flash() as Void {
        var n = option == 0 ? 216 : (option == 1 ? 1144 : 4096);
        if (flashBuffer == null || (flashBuffer as ByteArray).size() != n) {
            flashBuffer = new [n]b;
        }
        var data = flashBuffer as ByteArray;
        data[0] = (data[0] + 1) & 255;
        var t = System.getTimer();
        Storage.setValue(1, data);
        var writeMs = System.getTimer() - t;
        t = System.getTimer();
        var b = Storage.getValue(1);
        var readMs = System.getTimer() - t;
        var ok = b instanceof Lang.ByteArray && (b as ByteArray).size() == n
            && (b as ByteArray)[0] == data[0];
        line1 = n.toString() + " B " + (ok ? "OK" : "BAD");
        line2 = "Write " + writeMs + " ms";
        line3 = "Read " + readMs + " ms";
        System.println("S," + t + ",1," + n + "," + writeMs + ",0");
        System.println("L," + t + ",1," + readMs + "," + n);
    }

    function mem() as Void {
        var before = System.getSystemStats().usedMemory;
        var n = 512 << option;
        var b = new [n]b;
        var stats = System.getSystemStats();
        line1 = "Used " + before;
        line2 = "With " + b.size() + " B: " + stats.usedMemory;
        line3 = "Free " + stats.freeMemory;
        System.println("M," + System.getTimer() + ",alloc," + stats.usedMemory + "," + stats.usedMemory);
    }

    // option 0 = 휴식 0초 여유 5회 (600/1100), 1 = 시간 완료 2회 (500/900), 2 = 600ms 단발 세기 확인.
    function vibe() as Void {
        timer.stop();
        var on = option == 1 ? 500 : 600;
        repeats = option == 0 ? 5 : (option == 1 ? 2 : 1);
        periodMs = option == 1 ? 900 : 1100;
        vibration = [new Attention.VibeProfile(100, on)];
        line1 = repeats.toString() + " x " + on + " ms ON";
        line2 = periodMs.toString() + " ms period";
        line3 = "";
        pulse();
    }

    function pulse() as Void {
        if (!active || repeats == 0) { return; }
        if (Attention has :vibrate) { Attention.vibrate(vibration); }
        System.println("V," + System.getTimer() + "," + repeats + "," + periodMs);
        repeats--;
        if (repeats > 0) { timer.start(method(:pulse), periodMs, false); }
    }

    function textProbe() as Void {
        line1 = option == 0 ? "불가리안 스플릿 스쿼트" : (option == 1 ? "인클라인 벤치프레스" : "▲▼ 41.3 kg · 02:30");
        line2 = "";
        line3 = "";
    }

    function resourceProbe() as Void {
        var t = System.getTimer();
        var s = Application.loadResource(Rez.JsonData.probeData) as String;
        var load = System.getTimer() - t;
        var before = System.getSystemStats().usedMemory;
        t = System.getTimer();
        var b = StringUtil.convertEncodedString(s, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_BASE64,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
        }) as ByteArray;
        var dt = System.getTimer() - t;
        line1 = "Resource " + load + " ms";
        line2 = "Decode " + dt + " ms";
        line3 = b.size().toString() + " B / +" + (System.getSystemStats().usedMemory - before);
        System.println("L," + t + ",base64," + dt + "," + b.size());
    }

    function logProbe() as Void {
        var n = option == 0 ? 1 : (option == 1 ? 10 : 50);
        var t = System.getTimer();
        for (var i = 0; i < n; i++) { System.println("LOGPROBE," + i); }
        line1 = n.toString() + " lines";
        line2 = (System.getTimer() - t).toString() + " ms";
        line3 = "";
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.drawText(104, 33, Graphics.FONT_SMALL, names[selected], Graphics.TEXT_JUSTIFY_CENTER);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        if (!active) {
            dc.drawText(104, 88, Graphics.FONT_SMALL, "UP/DOWN", Graphics.TEXT_JUSTIFY_CENTER);
            dc.drawText(104, 127, Graphics.FONT_XTINY, "START to open", Graphics.TEXT_JUSTIFY_CENTER);
        } else if (selected == 4) {
            var width = dc.getTextWidthInPixels(line1, Graphics.FONT_SMALL);
            var fitted = Graphics.fitTextToArea(line1, Graphics.FONT_SMALL, 138, Graphics.getFontHeight(Graphics.FONT_SMALL), true);
            dc.drawText(104, 76, Graphics.FONT_SMALL, fitted == null ? "" : fitted, Graphics.TEXT_JUSTIFY_CENTER);
            dc.drawText(104, 125, Graphics.FONT_XTINY, width.toString() + " px (138 px box)", Graphics.TEXT_JUSTIFY_CENTER);
        } else {
            dc.drawText(104, 70, Graphics.FONT_XTINY, line1, Graphics.TEXT_JUSTIFY_CENTER);
            dc.drawText(104, 96, Graphics.FONT_XTINY, line2, Graphics.TEXT_JUSTIFY_CENTER);
            dc.drawText(104, 122, Graphics.FONT_XTINY, line3, Graphics.TEXT_JUSTIFY_CENTER);
        }
        if (active) {
            dc.drawText(104, 155, Graphics.FONT_XTINY, selected == 0 ? "HOLD START/BACK · HOLD UP" : "UP/DOWN: option", Graphics.TEXT_JUSTIFY_CENTER);
        }
    }
}

class ProbeKeys extends WatchUi.BehaviorDelegate {
    var view as ProbeView;

    function initialize(v as ProbeView) {
        BehaviorDelegate.initialize();
        view = v;
    }

    function onKeyPressed(e as WatchUi.KeyEvent) as Boolean {
        view.key("press", e.getKey());
        view.holdBegin(e.getKey());
        return false;
    }
    function onKeyReleased(e as WatchUi.KeyEvent) as Boolean {
        view.key("release", e.getKey());
        view.holdEnd(e.getKey());
        return false;
    }
    function onKey(e as WatchUi.KeyEvent) as Boolean { view.key("key", e.getKey()); return false; }
    function onSelect() as Boolean { view.key("select", 0); view.select(); return true; }
    function onBack() as Boolean { view.key("back", 0); return view.back(); }
    function onNextPage() as Boolean { view.key("next", 0); view.move(1); return true; }
    function onPreviousPage() as Boolean { view.key("previous", 0); view.move(-1); return true; }
    function onMenu() as Boolean { view.key("menu", 0); view.menu(); return true; }
}
