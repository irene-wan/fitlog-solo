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
        Scheduler.resync();
        Scheduler.sync();
        InputAdapter.cancel();
        pendingKey = 0;
        swallow = 0;
        visible = true;
        if (!_started) {
            _started = true;
            Perf.boot();
            Perf.mem(0);
            Persistence.boot();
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
        InputAdapter.cancel();
        Feedback.cancel();
        CardioEngine.pause();
        HrSource.request(false);
        HrSource.sync();
        Scheduler.clear(Scheduler.S_TICK);
        Scheduler.sync();
        if (SessionCore.phase() == PH_TIMED_RUNNING) {
            // Checkpoint before switching to paused so off-screen time stays excluded.
            SessionCore.checkpoint();
            SessionCore.buf[SessionCore.H_PHASE] = PH_TIMED_PAUSED;
            Persistence.dirty = true;
        }
        Persistence.flushBeforeHide();
        Perf.drain();
    }

    (:device)
    function stop() as Void {
        Scheduler.sync();
        FitSink.run(true);
        if (visible) {
            hide();
        } else {
            Scheduler.sync();
            Persistence.flushBeforeHide();
        }
        Scheduler.clearTask();
        Scheduler.reset();
        Perf.drain();
    }

    // Both callback types use the same input path. Only raw previews snapshot
    // state and defer durable effects; ordinary behavior runs the action immediately.
    function handle(k as Number, early as Boolean) as Boolean {
        Perf.inputBegin(early);
        if (!early && pendingKey != 0) { settle(k); }
        Scheduler.sync();
        // 입력을 받을 수 있는 상태인가 (key/press 공통 가드).
        if (!Persistence.loaded || Scheduler._job == Scheduler.EDIT || SessionCore.phase() == PH_PREPARING) {
            return true;
        }
        if (Persistence.busy() || (Persistence.sessionLocked && SessionCore.buf[SessionCore.H_KIND] != SK_EMPTY)) {
            return k != ViewModel.BACK || Persistence.error == Persistence.ERR_NONE;
        }
        if (CardioEngine.state != 0) {
            if (!early) {
                var n = CardioEngine.state == CardioEngine.RUNNING && Scheduler.ms() - CardioEngine.due >= 0
                    ? CardioEngine.tick() : 0;
                if (CardioEngine.state != CardioEngine.SUMMARY || n == 0) { n |= CardioEngine.key(k); }
                if (n != 0) {
                    _tick();
                    _services();
                    _render(n);
                    Perf.inputEnd(k);
                }
                _pollAfterFrame();
            }
            return true;
        }
        var before = SessionCore.phase();
        var m = _effects(before, SessionCore.gatePending ? 0 : SessionCore.normalize());
        var code = ViewModel.current(k);
        if (k == ViewModel.START && SessionCore.phase() == PH_TIMED_DONE && ViewModel.overlay() == 0
            && (before == PH_TIMED_RUNNING || (visible && _drawnPhase == PH_TIMED_RUNNING))) {
            code = A_NONE;
        }
        var go = code != A_NONE;
        if (go && early) {
            // 미리보기가 바꿀 수 있는 값만 캡처. kind 0 = 미리보기 대상 아님.
            // 30분 이어하기 게이트(U_GATE_MOVE: 이어하기/저장 후 종료/폐기)는 파괴적 선택이라 미리보기하지 않는다:
            // UP/DOWN 은 behavior(뗌) 시점의 기존 key() 경로로만 움직인다 (홀드 UP + START → 폐기 경로 원천 차단).
            var b = SessionCore.buf;
            var kind = 0;
            if (code == A_ADJ_WEIGHT || code == A_ADJ_REPS) {
                var p = b[SessionCore.H_PHASE];
                if (p == PH_TIMED_PAUSED || p == PH_TIMED_DONE) {
                    kind = SNAP_TCORR;
                    _pA = b[SessionCore.H_TCORR] | (b[SessionCore.H_TCORR + 1] << 8);
                } else {
                    var t = b[SessionCore.H_CURSET];
                    if (t != NO_IDX) {
                        var o = SessionCore.SET_OFF + t * SessionCore.SET_REC;
                        kind = SNAP_SET;
                        _pOff = o;
                        // uid(식별) · flags · valKg | valReps — 세트 삽입·제거로 인덱스가 밀렸으면 원복하지 않는다.
                        _pA = (b[o + SessionCore.SE_UID] << 24) | (b[o + 1] << 16)
                            | b[o + 8] | (b[o + 9] << 8);
                        _pB = b[o + 10] | (b[o + 11] << 8);
                    }
                }
            } else if (code == ViewModel.U_STEP || code == ViewModel.U_FIELD) {
                kind = SNAP_UIF;
                _pA = b[SessionCore.H_UIF];
            } else if (code == ViewModel.U_HOME_MOVE) {
                kind = SNAP_HOME;
                _pA = ViewModel.home;
            } else if (code == ViewModel.U_MOVE) {
                if (ViewModel.overlay() == ViewModel.PIN) {
                    kind = SNAP_PIN;
                    _pA = ViewModel.pinSeconds;
                } else {
                    kind = SNAP_CURSOR;
                    _pA = ViewModel.cursor();
                    _pB = ViewModel.depth;
                }
            }
            _pKind = kind;
            go = kind != 0;
        }
        if (go) {
            var now = Scheduler.ms();
            _lastInputAt = now;
            var arg = ViewModel.argument(code, k);
            var phase = early ? before : SessionCore.phase();
            var r = code >= A_UI_BASE ? ViewModel.action(code, arg)
                : (early ? SessionCore.apply(code, arg) : action(code, arg));
            if (early) {
                _pAt = now;
                pendingKey = k;
                _pMask = r & DEFER;
                r &= ~DEFER;
            }
            m |= _effects(phase, r);
            if ((r & CM_VISIBLE) == 0) { Perf.inputCancel(); } else { Perf.inputEnd(code); }
        }
        _render(m);
        if (!early) { _pollAfterFrame(); }
        return code != A_NONE || k != ViewModel.BACK || SessionCore.phase() != PH_IDLE;
    }

    (:testSupport)
    function key(k as Number) as Boolean { return handle(k, false); }

    (:testSupport)
    function press(k as Number) as Void { handle(k, true); }

    // 짧은 탭 확정: 미뤄 둔 부수효과(H_LASTMUT · 저장 예약 · UI 플래그 동반 저장)만 1회. 화면은 이미 그렸다.
    function confirm() as Void {
        if (pendingKey == 0) { return; }
        pendingKey = 0;
        var m = _pMask;
        _pMask = 0;
        if (m != 0) {
            Scheduler.sync();
            _effects(SessionCore.phase(), m);
        }
        _pollAfterFrame();
    }

    function _pollAfterFrame() as Void {
        if (HrSource.wanted) { FitSink.wake(0); }
    }

    // 홀드·취소: 스냅샷 원복. 저장 더티·예약·시간 만료 이벤트는 건드리지 않는다 (애초에 세우지 않았다).
    function rollback() as Void {
        if (pendingKey == 0) { return; }
        pendingKey = 0;
        _pMask = 0;
        var b = SessionCore.buf;
        var a = _pA;
        var kind = _pKind;
        if (kind == SNAP_SET) {
            var o = _pOff;
            if (b[o + SessionCore.SE_UID] == ((a >> 24) & 0xFF)) {
                // 수동 비트만 되돌린다 (상태·종류 비트는 미리보기가 바꾸지 않는다).
                var mk = SF_MANUAL_KG | SF_MANUAL_REPS;
                b[o + 1] = (b[o + 1] & ~mk) | ((a >> 16) & mk);
                b[o + 8] = a & 0xFF;
                b[o + 9] = (a >> 8) & 0xFF;
                b[o + 10] = _pB & 0xFF;
                b[o + 11] = (_pB >> 8) & 0xFF;
            }
        } else if (kind == SNAP_TCORR) {
            b[SessionCore.H_TCORR] = a & 0xFF;
            b[SessionCore.H_TCORR + 1] = (a >> 8) & 0xFF;
        } else if (kind == SNAP_UIF) {
            b[SessionCore.H_UIF] = a;
        } else if (kind == SNAP_HOME) {
            ViewModel.home = a;
        } else if (kind == SNAP_CURSOR) {
            if (ViewModel.depth == _pB && _pB > 0) {
                ViewModel._cursors[_pB - 1] = a;
            }
        } else {
            ViewModel.pinSeconds = a;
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
        if (pk != ViewModel.BACK && pk != k) { swallow |= 1 << pk; }
    }

    function _effects(before as Number, m as Number) as Number {
        var session = SessionCore.buf;
        if (m == 0) { return 0; }
        if ((m & CM_USER) != 0 && session[SessionCore.H_KIND] != SK_EMPTY) {
            writeU32(session, SessionCore.H_LASTMUT, SessionCore.nowEp);
            m |= CM_PERSIST;
        }
        if ((m & CM_UIF) != 0) {
            Persistence.uiDirty = true;
        }
        if ((m & (CM_PHASE | CM_CURSOR)) != 0 && !SessionCore.gatePending) {
            ViewModel.sync(before, before == PH_IDLE && SessionCore.phase() != PH_PREPARING, m);
        }
        if ((m & CM_PHASE) != 0 && before != PH_IDLE && session[SessionCore.H_KIND] == SK_EMPTY) {
            Persistence.clearNames();
            ViewModel.clearNames();
        }
        if (before == PH_FINISHING && SessionCore.phase() == PH_FINISHED) {
            ViewModel.advanceHome(session[SessionCore.H_ROUTINE]);
        }
        if ((m & CM_PHASE) != 0 && visible) { _services(); }
        if ((m & CM_EVENTS) != 0) {
            drainEvents();
        }
        if ((m & (CM_PERSIST | CM_PROFILE)) != 0 && SessionCore.phase() != PH_PREPARING) {
            // 휴식 고정 의도(헤더) → 세션 먼저, 프로필은 의도 재생 단계에서 함께 저장 (웜업 핀 포함).
            var pin = session[SessionCore.H_PIN_OWNER] != NO_IDX;
            Persistence.markDirty((m & CM_PERSIST) != 0, (m & CM_PROFILE) != 0, pin);
        }
        if ((m & (CM_TIMERS | CM_UI)) != 0) {
            _tick();
        }
        return m;
    }

    function _services() as Void {
        var p = SessionCore.phase();
        var strength = visible && Persistence.loaded && !Persistence.sessionLocked
            && !SessionCore.gatePending && !Persistence.busy()
            && p >= PH_PREP && p <= PH_ALL_DONE;
        if (strength) { FitSink.request(); }
        HrSource.request((strength && p < PH_ALL_DONE) || (visible && CardioEngine.visibleHr()));
    }

    function _tick() as Void {
        if (visible && CardioEngine.state == CardioEngine.RUNNING) {
            var sub = (CardioEngine.due - Scheduler.ms()) % 1000;
            Scheduler.setEarliest(Scheduler.S_TICK, sub <= 0 ? 1000 : sub);
        } else if (visible && !Persistence.busy() && !SessionCore.gatePending && ViewModel.overlay() != ViewModel.CONFIRM && SessionCore.needsTick()) {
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
                _frameAt = Scheduler.ms();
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

    function frameDrawn() as Void {
        _framePending = false;
        _drawnPhase = _nextPhase;
    }

    function onSlot(slot as Number) as Void {
        Scheduler.sync();
        var prior = SessionCore.phase();
        var wait = 0;
        if (slot == Scheduler.S_FLUSH) {
            // 미확정 누름이 있으면 저장 양보 (확정/원복은 수백 ms 안에 온다). 콜백 유실로 STUCK_MS 를 넘기면 원복 후 저장.
            if (pendingKey != 0 && Scheduler.ms() - _pAt < InputAdapter.STUCK_MS) {
                wait = 2 * Scheduler.MIN_DELAY;
            } else {
                rollback();
                // 일반 저장의 양보 시간 (0 = 지금 실행). 폐기·종료·휴식 고정과 8초 상한은 즉시.
                if (visible && Persistence.routineUpdate != null) {
                    wait = _framePending ? Scheduler.MIN_DELAY : 0;
                } else if (visible && !Persistence.busy() && SessionCore.buf[SessionCore.H_PIN_OWNER] == NO_IDX) {
                    var now = Scheduler.ms();
                    var left = Persistence.MAX_DIRTY_MS - (now - Persistence._firstDirty);
                    wait = maxInt(_framePending ? Scheduler.MIN_DELAY : 0, QUIET_MS - (now - _lastInputAt));
                    wait = left <= 0 || wait <= 0 ? 0 : clampInt(minInt(wait, left), Scheduler.MIN_DELAY, QUIET_MS);
                }
            }
        } else if (_framePending && (slot == Scheduler.S_FIT || slot == Scheduler.S_TASK || slot == Scheduler.S_VIBE)
            && (slot != Scheduler.S_TASK || Scheduler._job == Scheduler.EDIT || Scheduler.ms() - _frameAt < 2 * Scheduler.MIN_DELAY)) {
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
            _render(mask);
            _pollAfterFrame();
            _tick();
        } else if (slot == Scheduler.S_FLUSH) {
            // 운동 중 Perf.drain(println) 금지: 로그 배출은 hide/stop 에서만.
            _render(_effects(prior, Persistence.step()));
            Perf.mem(3);
        } else if (slot == Scheduler.S_VIBE) {
            Feedback.pulse();
        } else if (slot == Scheduler.S_TASK) {
            var job = Scheduler._job;
            Scheduler._job = 0;
            var arg = Scheduler._arg;
            var r = 0;
            if (job == Scheduler.EDIT) {
                // 종목 편집 (Cold): 후보 적재(부위·대체) 또는 교체·추가 적용 (1패스).
                var catalog = Catalog;
                r = CM_UI;
                if (arg < APPLY_SWAP) {
                    var n = 0;
                    var groups = 0;
                    var choices = Catalog.choices;
                    if (arg == LOAD_GROUP) {
                        for (var i = 0; i < catalog.count(); i++) {
                            var ex = catalog.exAt(i);
                            if (catalog.fieldByte(ex, Catalog.C_MUSCLE, 0) == Catalog.group && catalog.exists(ex)) {
                                choices[n] = ex;
                                n++;
                                groups = 1 << Catalog.group;
                            }
                        }
                    } else {
                        var old = SessionCore.targetEx();
                        var so = catalog._o(old) + 16;   // swap[4]
                        for (var j = 0; old != NO_IDX && j < 4; j++) {
                            var ex2 = Catalog._cat[so + j];
                            if (catalog.exists(ex2) && ex2 != old) {
                                choices[n] = ex2;
                                n++;
                                groups |= 1 << catalog.fieldByte(ex2, Catalog.C_MUSCLE, 0);
                            }
                        }
                    }
                    Catalog.choiceCount = n;   // 이름 적재(setNameGroup)가 후보 목록을 본다
                    for (var g = 0; g < 6; g++) {
                        if ((groups & (1 << g)) != 0) { Persistence.groupNames(g, -1, true); }
                    }
                    if (n > 0) { ViewModel.push(arg == LOAD_GROUP ? ViewModel.ADD : ViewModel.SWAP); }
                } else {
                    var id = arg & 0xFF;
                    var target = SessionCore.slotOf(id);
                    var h = target < 0 ? Persistence.history(id) : null;
                    if (target >= 0 || !Persistence.readFailed) {
                        var m = SessionCore.editExercise(id, arg < APPLY_ADD, h);
                        if ((m & CM_PERSIST) != 0) {
                            ViewModel.depth = 0;
                            catalog.pruneNames();
                            ViewModel.clearNames();
                        }
                        r |= m;
                    }
                }
            } else if (job != 0) {
                r = job == Scheduler.BOOT ? Persistence.bootStep(arg) : Persistence.planStep(arg);
            }
            _render(_effects(prior, r));
        } else if (slot == Scheduler.S_FIT) {
            var warn = FitSink.fitWarn;
            HrSource.sync();
            FitSink.run(false);
            _render(HrSource.poll() | (warn != FitSink.fitWarn ? CM_UI : 0));
        } else if (slot == Scheduler.S_HOLD) {
            var k = InputAdapter.due();
            if (pendingKey == ViewModel.BACK && (k != 0 || InputAdapter.key == 0)) {
                rollback();   // HOLD_BACK 성립(또는 STUCK 정리): 단위·포커스 미리보기를 지우고 본래 홀드 동작 1회
            }
            if (k != 0) { handle(k, false); }
        }
    }

    // SessionCore collects the events synchronously. Drain before the next action or tick.
    function drainEvents() as Void {
        for (var i = 0; i < SessionCore.evN; i++) {
            var e = SessionCore.ev[i];
            Feedback.event(e);
            FitSink.event(e);
        }
        SessionCore.evN = 0;
    }

    function action(code as Number, arg as Number) as Number {
        if (code == A_START_SESSION) {
            var n = Catalog.routineCount();
            if (!Persistence.available || Persistence.sessionLocked || SessionCore.phase() != PH_IDLE
                || SessionCore.buf[SessionCore.H_PIN_OWNER] != NO_IDX || arg < 0 || arg >= n + 2) {
                return CM_CONSUMED;
            }
            if (arg >= n) {
                Persistence.clearNames();
                ViewModel.clearNames();
                return CardioEngine.open(arg - n);
            }
            var uid = maxInt(3, maxInt(Scheduler.ep(),
                maxInt(readU32(SessionCore.buf, SessionCore.H_UID), readU32(ProfileStore.buf, ProfileStore.P_LASTUID)) + 1));
            var changed = SessionCore.beginPrep(arg, uid);
            if (Persistence.startPlan(arg)) { return changed; }
            SessionCore.initEmpty();
            return CM_UI | CM_PHASE;
        }
        if (code == A_RESUME_SESSION) {
            if (arg == RESUME_DISCARD) { return discard(); }
            if (arg != RESUME_SAVE_END) { return SessionCore.resume(arg); }
            SessionCore.gatePending = false;
            code = A_FINISH_SESSION;
            arg = 0;
        }
        // A warmup-only session must not push skipped rounds into history.
        if (code == A_DISCARD_SESSION || (code == A_FINISH_SESSION && SessionCore.countMain(NO_IDX, ST_DONE) == 0)) {
            return discard();
        }
        return SessionCore.apply(code, arg);
    }

    function discard() as Number {
        if (SessionCore.buf[SessionCore.H_KIND] == SK_EMPTY) {
            return CM_CONSUMED;
        }
        Scheduler.clearTask();
        Persistence.discarding = true;
        SessionCore.gatePending = false;
        SessionCore._emit(EV_LEAVE);
        return CM_PHASE | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
    }

    const LOAD_SWAP = 0;
    const LOAD_GROUP = 1;
    const APPLY_SWAP = 256;
    const APPLY_ADD = 512;
}
