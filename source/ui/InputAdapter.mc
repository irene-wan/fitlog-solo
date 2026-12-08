import Toybox.Lang;
import Toybox.WatchUi;

// HOLD BACK 원시 키 홀드 전용 — FR55 FW 11.03 FITPROBE 실측 검증 완료 (ON).
// 실측: HOLD BACK(~1초+)은 press 만 오고 onBack·release 영구 미전달, 짧은 BACK 탭은 최대 ~451ms → 임계 550ms.
// 발화된 홀드는 같은 키의 새 press 가 오면 끝난 것으로 본다. START 는 가로채지 않는다 (onSelect ~15ms 즉시 발화).

// W2D 누름 즉시 반응: UP/DOWN/BACK 은 onKeyPressed 에서 미리보기 적용 (Dispatcher.press), behavior·뗌이 확정/원복.
//   FR55 FITPROBE 순서 = press → behavior(뗌 시점, +142~148ms) → release(+19~31ms). HOLD UP → onMenu(~622ms).
//   UP/DOWN: behavior = 확정(중복 실행 억제) · onMenu = 원복 후 설정 · behavior 없이 뗌 = 원복.
//   BACK: RawHold 짧은 뗌 = 확정 · HOLD_BACK(550ms, release 미전달) = 원복 후 종목 전환 · 다른 키 = 원복.
class InputAdapter extends WatchUi.BehaviorDelegate {
    (:device) static const enabled = true;
    (:testSupport) static var enabled = true;
    static const STUCK_MS = 3000;
    static const HOLD_MS = 550;
    static const DUP_MS = 250;
    static var key = 0;
    static var fired = false;
    static var started = 0;
    static var suppress = 0;
    static var suppressUntil = 0;
    static var abandoned = 0;

    static function begin(k as Number) as Void {
        if (key == k) { return; }
        cancel();
        pressed(k);
        key = k;
        started = Scheduler.ms();
        Scheduler.set(Scheduler.S_HOLD, HOLD_MS);
    }

    static function pressed(k as Number) as Void {
        // 발화된 홀드에 새 press = 손은 이미 뗐다 (FR55 는 HOLD BACK release 미전달). 같은 키면 abandoned 는 아래서 지운다.
        if (fired) { cancel(); }
        other(k);
        abandoned &= ~(1 << k);
        if (suppress == k) { suppress = 0; }
    }

    static function cancel() as Void {
        if (key != 0) {
            abandoned |= 1 << key;
        }
        key = 0;
        fired = false;
        Scheduler.clear(Scheduler.S_HOLD);
    }

    static function other(k as Number) as Void {
        if (key != 0 && key != k) { cancel(); }
    }

    static function release(k as Number) as Number {
        var result = 0;
        if (key == k) {
            var age = Scheduler.ms() - started;
            if (!fired && age < STUCK_MS) {
                result = age < HOLD_MS ? k : ViewModel.HOLD_BACK;
            }
            cancel();
        }
        abandoned &= ~(1 << k);
        suppress = k;
        suppressUntil = Scheduler.ms() + DUP_MS;
        return result;
    }

    static function due() as Number {
        if (key == 0) { return 0; }
        var age = Scheduler.ms() - started;
        if (age >= STUCK_MS) {
            cancel();
            return 0;
        }
        if (fired) { return 0; }
        if (age < HOLD_MS) {
            Scheduler.set(Scheduler.S_HOLD, HOLD_MS - age);
            return 0;
        }
        Scheduler.set(Scheduler.S_HOLD, STUCK_MS - age);
        fired = true;
        return ViewModel.HOLD_BACK;
    }

    static function blocks(k as Number) as Boolean {
        return k == key || (abandoned & (1 << k)) != 0 || (suppress == k && Scheduler.ms() - suppressUntil < 0);
    }

    function initialize() { BehaviorDelegate.initialize(); }

    function _behavior(k as Number) as Boolean {
        if (InputAdapter.enabled) {
            if (InputAdapter.blocks(k)) { return true; }
            if (Dispatcher.pendingKey == k) {
                Dispatcher.confirm();   // 누름에서 이미 적용·표시: 늦은 behavior 는 확정만 (중복 0)
                return true;
            }
            var bit = 1 << k;
            if ((Dispatcher.swallow & bit) != 0) {
                Dispatcher.swallow &= ~bit;   // 다른 키 누름이 먼저 확정한 탭의 늦은 behavior
                return true;
            }
        }
        return Dispatcher.handle(k, false);
    }

    function onSelect() as Boolean { return _behavior(ViewModel.START); }
    function onBack() as Boolean { return _behavior(ViewModel.BACK); }
    function onPreviousPage() as Boolean { return _behavior(ViewModel.UP); }
    function onNextPage() as Boolean { return _behavior(ViewModel.DOWN); }

    // HOLD UP: 누름에서 미리 올린 값을 원복한 뒤 설정. 혹시 뒤늦게 오는 onPreviousPage 1회는 무시.
    function onMenu() as Boolean {
        if (Dispatcher.pendingKey == ViewModel.UP) {
            Dispatcher.rollback();
            Dispatcher.swallow |= 1 << ViewModel.UP;
        }
        return _behavior(ViewModel.MENU_KEY);
    }

    // 원시 키: BACK(홀드 감시) · UP/DOWN(누름 즉시). 그 외 = 0 (진행 중인 BACK 홀드만 취소하고 behavior 로 통과).
    function _key(k as Number) as Number {
        if (k == WatchUi.KEY_ESC) { return ViewModel.BACK; }
        if (k == WatchUi.KEY_UP) { return ViewModel.UP; }
        return k == WatchUi.KEY_DOWN ? ViewModel.DOWN : 0;
    }

    function onKeyPressed(event as WatchUi.KeyEvent) as Boolean {
        if (!InputAdapter.enabled) { return false; }
        var k = _key(event.getKey());
        Dispatcher.settle(k);
        InputAdapter.pressed(k);
        if (k == ViewModel.BACK) {
            if (ViewModel.current(ViewModel.HOLD_BACK) == A_NONE) { return false; }
            InputAdapter.begin(k);
            Dispatcher.handle(k, true);
            return true;
        }
        if (k != 0) {
            Dispatcher.handle(k, true);   // behavior(onPreviousPage/onNextPage)는 그대로 오게 둔다 (false) → 확정 신호
        }
        return false;
    }

    function onKeyReleased(event as WatchUi.KeyEvent) as Boolean {
        if (!InputAdapter.enabled) { return false; }
        var k = _key(event.getKey());
        if (k == ViewModel.UP || k == ViewModel.DOWN) {
            if (Dispatcher.pendingKey == k) { Dispatcher.rollback(); }   // behavior 없이 뗌 = OS 가 소비한 홀드
            return false;
        }
        if (k == 0 || !InputAdapter.blocks(k)) { return false; }
        var action = InputAdapter.release(k);
        if (action == k && Dispatcher.pendingKey == k) {
            Dispatcher.confirm();
        } else {
            if (Dispatcher.pendingKey == k) { Dispatcher.rollback(); }
            if (action != 0) { Dispatcher.handle(action, false); }
        }
        return true;
    }
}
