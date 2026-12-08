import Toybox.Lang;
import Toybox.WatchUi;

module Dispatcher {
    var visible = false;
    var _started = false;
    const QUIET_MS = 1000;        // 일반 저장은 마지막 입력 후 이만큼 양보 (8초 상한은 Persistence)
    var _framePending = false;
    var _frameAt = 0;
    var _dirty = 0;               // 다음 onUpdate 에서 1회 반영할 화면 변경 비트 (연타 병합)
    var _lastInputAt = 0;
    var _nextPhase = PH_IDLE;
    var _drawnPhase = PH_IDLE;

    // ---- 누름 즉시 반응 (W2D): onKeyPressed 에서 실행 + 확정 전에는 저장 상태 무변경 -----------------
    // UP/DOWN(숫자·목록)과 BACK(단위·포커스)은 누름 콜백에서 바로 상태를 바꾸고 그린다. 이때 바뀔 수 있는
    // 4~5B(세트 flags·valKg·valReps | H_TCORR | H_UIF | 홈·게이트·커서·PIN 초)를 스냅샷으로 잡고,
    // H_LASTMUT · Persistence dirty · S_FLUSH 예약 · CM_UIF 같은 부수효과는 _pMask 로 미뤄 둔다.
    //   짧은 탭 확정 (onPreviousPage/onNextPage, RawHold 짧은 뗌) → confirm(): 미룬 부수효과 1회
    //   홀드 (onMenu, HOLD_BACK), behavior 없는 뗌, 숨김 → rollback(): 스냅샷 원복 (부수효과 0)
    // 미확정 동안 S_FLUSH 는 양보한다 → 미확정 값이 플래시 이미지에 들어가지 않는다.
    const SNAP_SET = 1;
    const SNAP_TCORR = 2;
    const SNAP_UIF = 3;
    const SNAP_HOME = 4;
    const SNAP_CURSOR = 6;
    const SNAP_PIN = 7;
    const DEFER = CM_USER | CM_PERSIST | CM_PROFILE | CM_UIF;
    var pendingKey = 0;           // 미확정 누름의 키 (0 = 없음)
    var swallow = 0;              // bit k: 먼저 확정된 키 k 의 늦은 behavior 1회 무시
    var _pKind = 0;
    var _pOff = 0;
    var _pA = 0;
    var _pB = 0;
    var _pMask = 0;
    var _pAt = 0;

    (:device)
    function show() as Void {
        Clocks.resync();
        Clocks.sync();
        RawHold.cancel();
        pendingKey = 0;
        swallow = 0;
        visible = true;
        if (!_started) {
            _started = true;
            Perf.boot();
            Perf.mem(0);
            Preloader.boot();
        } else {
            if (Persistence.pending()) {
                Scheduler.setEarliest(Scheduler.S_FLUSH, Scheduler.MIN_DELAY);
            }
            _tick();
            _services();
        }
        _render(CM_ALL);
    }

    function hide() as Void {
        if (!visible) { return; }
        visible = false;
        rollback();               // 미확정 누름은 저장하지 않는다 (뗌·behavior 는 숨김 뒤에 오지 않는다)
        _framePending = false;
        _dirty = 0;
        RawHold.cancel();
        Feedback.cancel();
        CardioEngine.pause();
        HrSource.request(false);
        HrSource.sync();
        Scheduler.clear(Scheduler.S_TICK);
        Clocks.sync();
        if (SessionCore.phase() == PH_TIMED_RUNNING) {
            // Checkpoint before switching to paused so off-screen time stays excluded.
            SessionCore.checkpoint();
            SessionStore.setPhase(PH_TIMED_PAUSED);
            Persistence.dirty = true;
        }
        Persistence.flushBeforeHide();
        Perf.drain();
    }

    (:device)
    function stop() as Void {
        Clocks.sync();
        FitSink.run(true);
        if (visible) {
            hide();
        } else {
            Clocks.sync();
            Persistence.flushBeforeHide();
        }
        TaskQueue.clear();
        Scheduler.reset();
        Perf.drain();
    }

    // 입력을 받을 수 있는 상태인가 (key/press 공통 가드).
    function _gate(k as Number) as Number {
        if (!Preloader.loaded || TaskQueue._job == TaskQueue.EDIT || SessionCore.phase() == PH_PREPARING) {
            return 1;
        }
        if (Persistence.busy() || (Persistence.sessionLocked && SessionStore.kind() != SK_EMPTY)) {
            return (k != Keymap.BACK || Persistence.error == Persistence.ERR_NONE) ? 1 : 2;
        }
        return 0;
    }

    // Both callback types use the same input path. Only raw previews snapshot
    // state and defer durable effects; ordinary behavior runs the action immediately.
    function handle(k as Number, early as Boolean) as Boolean {
        if (!early && pendingKey != 0) { settle(k); }
        Clocks.sync();
        var g = _gate(k);
        if (g != 0) { return g == 1; }
        if (CardioEngine.state != 0) {
            if (!early) {
                var n = CardioEngine.state == CardioEngine.RUNNING && Clocks.ms() - CardioEngine.due >= 0
                    ? CardioEngine.tick() : 0;
                n |= CardioEngine.key(k);
                if (n != 0) { _tick(); _services(); _render(n | HrSource.poll()); }
            }
            return true;
        }
        var before = SessionCore.phase();
        var m = _effects(before, SessionCore.gatePending ? 0 : SessionCore.normalize());
        var code = Keymap.current(k);
        if (k == Keymap.START && SessionCore.phase() == PH_TIMED_DONE && UiState.overlay() == 0
            && (before == PH_TIMED_RUNNING || (visible && _drawnPhase == PH_TIMED_RUNNING))) {
            code = A_NONE;
        }
        if (code != A_NONE && (!early || _snap(code) != 0)) {
            Perf.inputBegin(early);
            var now = Clocks.ms();
            _lastInputAt = now;
            var arg = Keymap.argument(code, k);
            var phase = early ? before : SessionCore.phase();
            var r = code >= A_UI_BASE ? UiState.action(code, arg)
                : (early ? SessionCore.apply(code, arg) : Lifecycle.action(code, arg));
            if (early) {
                _pAt = now;
                pendingKey = k;
                _pMask = r & DEFER;
                r &= ~DEFER;
            }
            m |= _effects(phase, r);
            if ((r & CM_VISIBLE) == 0) { Perf.inputCancel(); } else { Perf.inputEnd(code); }
        }
        _render(m | (early ? 0 : HrSource.poll()));
        return code != A_NONE || k != Keymap.BACK || SessionCore.phase() != PH_IDLE;
    }

    (:testSupport)
    function key(k as Number) as Boolean { return handle(k, false); }

    (:testSupport)
    function press(k as Number) as Void { handle(k, true); }

    // 미리보기가 바꿀 수 있는 값만 캡처. 0 = 미리보기 대상 아님.
    // 30분 이어하기 게이트(U_GATE_MOVE: 이어하기/저장 후 종료/폐기)는 파괴적 선택이라 미리보기하지 않는다:
    // UP/DOWN 은 behavior(뗌) 시점의 기존 key() 경로로만 움직인다 (홀드 UP + START → 폐기 경로 원천 차단).
    function _snap(code as Number) as Number {
        var b = SessionStore.buf;
        var kind = 0;
        if (code == A_ADJ_WEIGHT || code == A_ADJ_REPS) {
            var p = b[SessionStore.H_PHASE];
            if (p == PH_TIMED_PAUSED || p == PH_TIMED_DONE) {
                kind = SNAP_TCORR;
                _pA = b[SessionStore.H_TCORR] | (b[SessionStore.H_TCORR + 1] << 8);
            } else {
                var t = b[SessionStore.H_CURSET];
                if (t != NO_IDX) {
                    var o = SessionStore.SET_OFF + t * SessionStore.SET_REC;
                    kind = SNAP_SET;
                    _pOff = o;
                    // uid(식별) · flags · valKg | valReps — 세트 삽입·제거로 인덱스가 밀렸으면 원복하지 않는다.
                    _pA = (b[o + SessionStore.SE_UID] << 24) | (b[o + 1] << 16)
                        | b[o + 8] | (b[o + 9] << 8);
                    _pB = b[o + 10] | (b[o + 11] << 8);
                }
            }
        } else if (code == UiState.U_STEP || code == UiState.U_FIELD) {
            kind = SNAP_UIF;
            _pA = b[SessionStore.H_UIF];
        } else if (code == UiState.U_HOME_MOVE) {
            kind = SNAP_HOME;
            _pA = UiState.home;
        } else if (code == UiState.U_MOVE) {
            if (UiState.overlay() == UiState.PIN) {
                kind = SNAP_PIN;
                _pA = UiState.pinSeconds;
            } else {
                kind = SNAP_CURSOR;
                _pA = UiState.cursor();
                _pB = UiState.depth;
            }
        }
        _pKind = kind;
        return kind;
    }

    // 짧은 탭 확정: 미뤄 둔 부수효과(H_LASTMUT · 저장 예약 · UI 플래그 동반 저장)만 1회. 화면은 이미 그렸다.
    function confirm() as Void {
        if (pendingKey == 0) { return; }
        pendingKey = 0;
        var m = _pMask;
        _pMask = 0;
        if (m != 0) {
            Clocks.sync();
            _effects(SessionCore.phase(), m);
        }
    }

    // 홀드·취소: 스냅샷 원복. 저장 더티·예약·시간 만료 이벤트는 건드리지 않는다 (애초에 세우지 않았다).
    function rollback() as Void {
        if (pendingKey == 0) { return; }
        pendingKey = 0;
        _pMask = 0;
        var b = SessionStore.buf;
        var a = _pA;
        switch (_pKind) {
            case SNAP_SET:
                var o = _pOff;
                if (b[o + SessionStore.SE_UID] == ((a >> 24) & 0xFF)) {
                    // 수동 비트만 되돌린다 (상태·종류 비트는 미리보기가 바꾸지 않는다).
                    var mk = SF_MANUAL_KG | SF_MANUAL_REPS;
                    b[o + 1] = (b[o + 1] & ~mk) | ((a >> 16) & mk);
                    b[o + 8] = a & 0xFF;
                    b[o + 9] = (a >> 8) & 0xFF;
                    b[o + 10] = _pB & 0xFF;
                    b[o + 11] = (_pB >> 8) & 0xFF;
                }
                break;
            case SNAP_TCORR:
                b[SessionStore.H_TCORR] = a & 0xFF;
                b[SessionStore.H_TCORR + 1] = (a >> 8) & 0xFF;
                break;
            case SNAP_UIF:
                b[SessionStore.H_UIF] = a;
                break;
            case SNAP_HOME:
                UiState.home = a;
                break;
            case SNAP_CURSOR:
                if (UiState.depth == _pB && _pB > 0) {
                    UiState._cursors[_pB - 1] = a;
                }
                break;
            case SNAP_PIN:
                UiState.pinSeconds = a;
                break;
        }
        _render(CM_DRAFT | CM_UI);
    }

    // Only an explicit short-key behavior confirms a directional preview. A new press
    // can precede HOLD UP while both keys are down, so rewind the older preview first.
    function settle(k as Number) as Void {
        if (k > 0) { swallow &= ~(1 << k); }
        var pk = pendingKey;
        if (pk == 0) { return; }
        rollback();
        if (pk != Keymap.BACK && pk != k) { swallow |= 1 << pk; }
    }

    function _effects(before as Number, m as Number) as Number {
        if (m == 0) { return 0; }
        if ((m & CM_USER) != 0 && SessionStore.kind() != SK_EMPTY) {
            SessionStore.p32(SessionStore.H_LASTMUT, SessionCore.nowEp);
            m |= CM_PERSIST;
        }
        if ((m & CM_UIF) != 0) {
            Persistence.uiDirty = true;
        }
        if ((m & (CM_PHASE | CM_CURSOR)) != 0 && !SessionCore.gatePending) {
            UiState.sync(before, before == PH_IDLE && SessionCore.phase() != PH_PREPARING, m);
        }
        if ((m & CM_PHASE) != 0 && before != PH_IDLE && SessionStore.kind() == SK_EMPTY) {
            Preloader.clearNames();
            ViewModel.clearNames();
        }
        if (before == PH_FINISHING && SessionCore.phase() == PH_FINISHED) {
            UiState.advanceHome(SessionStore.h8(SessionStore.H_ROUTINE));
        }
        if ((m & CM_PHASE) != 0 && visible) { _services(); }
        if ((m & CM_EVENTS) != 0) {
            EventBus.drain();
        }
        if ((m & (CM_PERSIST | CM_PROFILE)) != 0 && SessionCore.phase() != PH_PREPARING) {
            // 휴식 고정 의도(헤더) → 세션 먼저, 프로필은 의도 재생 단계에서 함께 저장 (웜업 핀 포함).
            var pin = SessionStore.buf[SessionStore.H_PIN_SLOT] != NO_IDX;
            Persistence.markDirty((m & CM_PERSIST) != 0, (m & CM_PROFILE) != 0, pin);
        }
        if ((m & (CM_TIMERS | CM_UI)) != 0) {
            _tick();
        }
        return m;
    }

    function _services() as Void {
        var p = SessionCore.phase();
        var strength = visible && Preloader.loaded && !SessionCore.gatePending && !Persistence.busy()
            && p >= PH_PREP && p <= PH_ALL_DONE;
        if (strength) { FitSink.request(); }
        HrSource.request((strength && p < PH_ALL_DONE) || (visible && CardioEngine.visibleHr()));
    }

    function _tick() as Void {
        if (visible && CardioEngine.state == CardioEngine.RUNNING) {
            var sub = (CardioEngine.due - Clocks.ms()) % 1000;
            Scheduler.setEarliest(Scheduler.S_TICK, sub <= 0 ? 1000 : sub);
        } else if (visible && !Persistence.busy() && !SessionCore.gatePending && UiState.overlay() != UiState.CONFIRM && SessionCore.needsTick()) {
            Scheduler.setEarliest(Scheduler.S_TICK, SessionCore.msToNextTick());
        } else {
            Scheduler.clear(Scheduler.S_TICK);
        }
    }

    // 입력·틱 콜백은 비트만 누적하고 그리기 요청은 대기 중 1회 (docs/12 §2). 문자열 계산은 prepareFrame 에서.
    function _render(m as Number) as Void {
        if (visible && (_framePending || ViewModel.stale(m))) {
            _dirty |= m;
            if (!_framePending) {
                _framePending = true;
                _frameAt = Clocks.ms();
                WatchUi.requestUpdate();
            }
        }
    }

    // MainView.onUpdate 진입: 누적된 변경을 최신 상태로 단 1회 반영 (Perf t_vm 구간).
    function prepareFrame() as Void {
        var m = _dirty;
        _dirty = 0;
        _nextPhase = SessionCore.phase();
        ViewModel.refresh(m);
    }

    // 일반 저장의 양보 시간 (0 = 지금 실행). 폐기·종료·휴식 고정과 8초 상한은 즉시.
    function _saveYield() as Number {
        if (!visible || Persistence.busy() || SessionStore.h8(SessionStore.H_PIN_SLOT) != NO_IDX) { return 0; }
        var now = Clocks.ms();
        var left = Persistence.MAX_DIRTY_MS - (now - Persistence._firstDirty);
        var wait = maxInt(_framePending ? Scheduler.MIN_DELAY : 0, QUIET_MS - (now - _lastInputAt));
        return left <= 0 || wait <= 0 ? 0 : clampInt(minInt(wait, left), Scheduler.MIN_DELAY, QUIET_MS);
    }

    function frameDrawn() as Void {
        _framePending = false;
        _drawnPhase = _nextPhase;
    }

    function onSlot(slot as Number) as Void {
        Clocks.sync();
        var prior = SessionCore.phase();
        var wait = 0;
        if (slot == Scheduler.S_FLUSH) {
            // 미확정 누름이 있으면 저장 양보 (확정/원복은 수백 ms 안에 온다). 콜백 유실로 STUCK_MS 를 넘기면 원복 후 저장.
            if (pendingKey != 0 && Clocks.ms() - _pAt < RawHold.STUCK_MS) {
                wait = 2 * Scheduler.MIN_DELAY;
            } else {
                rollback();
                wait = _saveYield();
            }
        } else if (_framePending && (slot == Scheduler.S_FIT || slot == Scheduler.S_TASK)
            && (slot == Scheduler.S_FIT || TaskQueue._job == TaskQueue.EDIT || Clocks.ms() - _frameAt < 2 * Scheduler.MIN_DELAY)) {
            wait = Scheduler.MIN_DELAY;
        }
        if (wait > 0) {
            Scheduler.set(slot, wait);
            return;
        }
        if (slot == Scheduler.S_TICK) {
            var mask = CardioEngine.state == CardioEngine.RUNNING ? CardioEngine.tick()
                : _effects(prior, SessionCore.normalize() | (SessionCore.needsTick() ? CM_TIMER : 0));
            if (CardioEngine.state == CardioEngine.SUMMARY) { _services(); }
            _render(mask | HrSource.poll());
            _tick();
        } else if (slot == Scheduler.S_FLUSH) {
            // 운동 중 Perf.drain(println) 금지: 로그 배출은 hide/stop 에서만.
            _render(_effects(prior, Persistence.step()));
            Perf.mem(3);
        } else if (slot == Scheduler.S_VIBE) {
            Feedback.pulse();
        } else if (slot == Scheduler.S_TASK) {
            _render(_effects(prior, TaskQueue.run()));
        } else if (slot == Scheduler.S_FIT) {
            HrSource.sync();
            FitSink.run(false);
            _render(HrSource.poll());
        } else if (slot == Scheduler.S_HOLD) {
            var k = RawHold.due();
            if (pendingKey == Keymap.BACK && (k != 0 || RawHold.key == 0)) {
                rollback();   // HOLD_BACK 성립(또는 STUCK 정리): 단위·포커스 미리보기를 지우고 본래 홀드 동작 1회
            }
            if (k != 0) { handle(k, false); }
        }
    }
}
