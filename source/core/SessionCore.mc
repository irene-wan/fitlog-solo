// core/SessionCore.mc — 도메인 리듀서 (docs/10 v2.4 §1-1). 입력 → 메모리 상태 갱신 → ChangeMask 반환.
// 3세션 루프: PREP(준비) → IN_SET(기록) → REST_RUNNING → REST_OVERTIME(+초과) → REST_OVERTIME_SLEEP(+15분, 0Hz).
// I/O 0, 할당 0 (Hot). 시간은 호출자가 넘긴 getTimer ms(모듈러 비교 전용)와 epoch 초만 사용한다.
// 영속 상태는 SessionStore.buf 한 곳에만 있고, 여기의 RAM 변수는 재개 시 재구성 가능한 파생값이다.
import Toybox.Lang;

module SessionCore {
    // ---- RAM 파생 상태 ----------------------------------------------------------------
    var dueMs as Number = 0;              // 휴식 deadline (getTimer). OVERTIME 이후에도 유지(초과 = now − due)
    var tRunStartMs as Number = 0;        // 시간 세트 현재 구간 시작 (getTimer)
    var tElBaseMs as Number = 0;          // 현재 구간 이전 누적 경과
    var tTargetMs as Number = 0;          // 시간 세트 목표
    var lastCompletedAtMs as Number = 0;  // 10초 Undo 부스팅 판단 (잠금 조건 아님)
    var hasCompletedAt as Boolean = false;
    var gatePending as Boolean = false;   // 30분 이어하기 게이트 표시 필요
    var restUnknown as Boolean = false;   // RTC 무효 복원 휴식: 실제 경과 불명 → REST_PIN 해도 SLEEP 유지
    var finishedView as Boolean = false;  // FINISHED 요약 (세션 버퍼는 이미 EMPTY)
    var nowMs as Number = 0;
    var nowEp as Number = 0;
    var nowSubMs as Number = 0;

    // 요약 (finish 시점 캡처)
    var sumDone as Number = 0;
    var sumPlanned as Number = 0;
    var sumMin as Number = 0;
    var sumVolKg as Number = 0;
    var sumRoutine as Number = 0;

    // 이벤트 출력 (EventBus 가 dispatch 직후 비운다)
    var ev as ByteArray = new [4]b;
    var evN as Number = 0;

    function _emit(e as Number) as Void {
        if (evN < 4) {
            ev[evN] = e;
            evN++;
        }
    }

    function setClock(ms as Number, ep as Number) as Void {
        nowMs = ms;
        nowEp = ep;
    }

    // ---- 질의 --------------------------------------------------------------------------
    // 핫 질의는 SessionStore.buf 를 직접 읽는다 (FR55 호출 1회 ≈ 0.25ms, 접근자 3단 체인 제거).
    function phase() as Number {
        var p = SessionStore.buf[SessionStore.H_PHASE] & 0xFF;
        return p == PH_IDLE && finishedView ? PH_FINISHED : p;
    }

    function isRest(p as Number) as Boolean {
        return p >= PH_REST_RUNNING && p <= PH_REST_OVERTIME_SLEEP;
    }

    // 현재 draft 대상 세트 (PREP/IN_SET/TIMED_* = 현재, REST_* = 다음). 없으면 NO_IDX.
    function target() as Number {
        var b = SessionStore.buf;
        var p = b[SessionStore.H_PHASE] & 0xFF;
        if (p >= PH_PREP && p <= PH_REST_OVERTIME_SLEEP) {
            return b[SessionStore.H_CURSET] & 0xFF;
        }
        return NO_IDX;
    }

    function targetEx() as Number {
        var t = target();
        if (t == NO_IDX) {
            return NO_IDX;
        }
        var b = SessionStore.buf;
        return b[SessionStore.SLOT_OFF + (b[SessionStore.H_CURSLOT] & 0xFF) * SessionStore.SLOT_REC] & 0xFF;
    }

    function targetIsTimed() as Boolean {
        var ex = targetEx();
        return ex != NO_IDX && Catalog.isTimed(ex);
    }

    function draft() as Number {
        var t = target();
        return (t == NO_IDX) ? 0 : DualAnchor.derive(t, false);
    }

    function restRemainMs() as Number {
        var r = dueMs - nowMs;
        return (r < 0) ? 0 : r;
    }

    // 0초 이후 초과 시간 (SLEEP 은 +15:00 고정).
    function overtimeMs() as Number {
        if (SessionStore.phase() == PH_REST_OVERTIME_SLEEP) {
            return OVERTIME_SLEEP_MS;
        }
        var o = nowMs - dueMs;
        return (o < 0) ? 0 : o;
    }

    function timedElapsedMs() as Number {
        if (SessionStore.phase() == PH_TIMED_RUNNING) {
            return tElBaseMs + (nowMs - tRunStartMs);
        }
        return SessionStore.h32(SessionStore.H_TEL);
    }

    function timedRecordSec() as Number {
        return MathUtil.iClamp(timedElapsedMs() / 1000 + Bytes.s16(SessionStore.buf, SessionStore.H_TCORR), 0, SEC_MAX);
    }

    function undoEligible() as Boolean {
        var p = phase();
        return SessionStore.hasSflag(SFL_UNDO) && SessionStore.seq() > 0 && (isRest(p) || p == PH_ALL_DONE);
    }

    function undoBoosted() as Boolean {
        var age = nowMs - lastCompletedAtMs;
        return undoEligible() && hasCompletedAt && age >= 0 && age <= UNDO_BOOST_MS;
    }

    // 현재 대상이 미완료 웜업(W1)인가 (설정 메뉴: 고정/취소 분기).
    function targetIsWarmup() as Boolean {
        var t = target();
        return t != NO_IDX && SessionStore.stKind(t) == KIND_WARMUP;
    }

    // 현재 대상에 넣을 W1 처방 (프로필 고정 우선, 없으면 현실 처방). kg | reps<<16, 숨김이면 0.
    function warmupFor(t as Number) as Number {
        var ex = SessionStore.slEx(SessionStore.stSlot(t));
        var w = ProfileStore.warmPin(ex);
        return (w != 0) ? w : WeightModel.warmupSpec(ex, DualAnchor.kgOf(DualAnchor.derive(t, false)));
    }

    // W1 메뉴 노출 조건 (docs/10 §1-2): PREP/IN_SET, 본세트 1 미완료, 유효 중량, 비보조·비시간·비맨몸.
    function canWarmup() as Boolean {
        var store = SessionStore;
        var p = phase();
        if (!(p == PH_PREP || p == PH_IN_SET) || store.nSets() >= MAX_SETS) {
            return false;
        }
        var t = store.curSet();
        if (t == NO_IDX || !store.isMain(t)) {
            return false;
        }
        var s = store.stSlot(t);
        if (Catalog.isAssisted(store.slEx(s))) {
            return false;
        }
        var f = store.slFirst(s);
        var e = f + store.slN(s);
        for (var i = f; i < e; i++) {
            if (!store.isMain(i) || store.stStatus(i) != ST_PENDING) {
                return false;   // 이미 웜업 존재 또는 본세트 수행됨
            }
        }
        return warmupFor(t) != 0;
    }

    function pinTargetSlot() as Number {
        var p = phase();
        if (isRest(p) && SessionStore.restOwner() != NO_IDX) {
            return SessionStore.restOwner();
        }
        return SessionStore.curSlot();
    }

    // ---- due 정규화 (키 처리·틱 전) --------------------------------------------------
    // REST_RUNNING 0초 → OVERTIME(+여유 진동 5회) → +900초 → SLEEP(0Hz). 늦게 깨어 이미 900초를 넘었으면 바로 SLEEP(무진동).
    function normalize() as Number {
        var b = SessionStore.buf;
        var p = b[SessionStore.H_PHASE] & 0xFF;
        if (p < PH_TIMED_RUNNING || p > PH_REST_OVERTIME) {
            return 0;   // 준비·기록·휴식 SLEEP 등: 시간 만료 없음 (핫패스 조기 반환)
        }
        var over = nowMs - dueMs;
        if (p >= PH_REST_RUNNING && over >= 0) {
            if (over >= OVERTIME_SLEEP_MS) {
                SessionStore.setPhase(PH_REST_OVERTIME_SLEEP);
                return CM_PHASE | CM_TIMER | CM_TIMERS | CM_PERSIST;
            }
            if (p == PH_REST_RUNNING) {
                SessionStore.setPhase(PH_REST_OVERTIME);
                _emit(EV_REST_DUE);
                return CM_PHASE | CM_TIMER | CM_TIMERS | CM_EVENTS | CM_PERSIST;
            }
        }
        if (p == PH_TIMED_RUNNING && timedElapsedMs() >= tTargetMs) {
            SessionStore.p32(SessionStore.H_TEL, tTargetMs);
            SessionStore.p32(SessionStore.H_TREM, 0);
            SessionStore.setPhase(PH_TIMED_DONE);
            _emit(EV_TIMED_DONE);
            return CM_PHASE | CM_TIMER | CM_TIMERS | CM_EVENTS | CM_PERSIST;
        }
        return 0;
    }

    // 다음 1Hz 틱이 필요한가 (Scheduler 0Hz 판단).
    function needsTick() as Boolean {
        var p = phase();
        return p == PH_REST_RUNNING || p == PH_REST_OVERTIME || p == PH_TIMED_RUNNING;
    }

    // 다음 화면 변화 시각까지 남은 ms (초 경계 정렬).
    function msToNextTick() as Number {
        var p = SessionStore.phase();
        if (p == PH_TIMED_RUNNING) {
            var rem = tTargetMs - timedElapsedMs();
            var sub = rem % 1000;
            return (sub <= 0) ? ((rem <= 0) ? 0 : 1000) : sub;
        }
        var r = dueMs - nowMs;
        if (p == PH_REST_OVERTIME) {
            return 1000 - ((-r) % 1000);   // +초 경계 (0 < 결과 ≤ 1000)
        }
        if (r <= 0) {
            return 0;
        }
        var s2 = r % 1000;
        return (s2 == 0) ? 1000 : s2;
    }

    // ---- 리듀서 ------------------------------------------------------------------------
    // Dispatcher has normalized the phase before selecting the key action.
    function apply(code as Number, arg as Number) as Number {
        var p = phase();
        switch (code) {
            case A_ADJ_REPS:
                return _adjReps(p, arg);
            case A_ADJ_WEIGHT:
                return _adjWeight(p, arg);
            case A_ENTER_SET:
                return (p == PH_PREP || isRest(p)) ? _enterSet() : CM_CONSUMED;
            case A_COMPLETE_SET:
                if (p == PH_IN_SET) {
                    var d = DualAnchor.derive(SessionStore.curSet(), false);
                    return _complete(DualAnchor.kgOf(d), DualAnchor.repsOf(d));
                } else if (p == PH_TIMED_DONE) {
                    return _complete(0, timedRecordSec());
                } else {
                    return CM_CONSUMED;
                }
            case A_UNDO_LAST:
                return undoEligible() ? _undo() : CM_CONSUMED;
            case A_TIMED_START:
                return (p == PH_TIMED_PREP || p == PH_TIMED_PAUSED) ? _timedRun() : CM_CONSUMED;
            case A_TIMED_PAUSE:
                if (p == PH_TIMED_RUNNING) {
                    return _timedPause();
                } else if (p == PH_TIMED_PAUSED) {
                    return _timedRun();
                } else {
                    return CM_CONSUMED;
                }
            case A_TIMED_FINISH:
                return (p == PH_TIMED_PAUSED) ? _complete(0, timedRecordSec()) : CM_CONSUMED;
            case A_MOVE_NEXT:
                return _moveNext(p, arg);
            case A_INSERT_SET:
                return (arg == KIND_WARMUP && canWarmup()) ? _insertW1() : CM_CONSUMED;
            case A_REST_PIN:
                return _restPin(p, (arg >> 16) & 0xFF, arg & 0xFFFF);
            case A_END_EXERCISE:
                return _endExercise(p);
            case A_PIN_WARMUP:
                return _pinWarmup(p);
            case A_CANCEL_WARMUP:
                return _cancelWarmup(p);
            case A_FINISH_SESSION:
                return _finish(p);
            case A_GO_HOME:
                if (p == PH_FINISHED) {
                    finishedView = false;
                    return CM_PHASE | CM_USER;
                } else {
                    return CM_CONSUMED;
                }
            case A_SET_SETTING:
                if (((arg >> 16) & 0xFF) == SETTING_ANCHOR && (arg & 0xFF) <= ANCHOR_OFF
                    && (arg & 0xFF) != DualAnchor.mode) {
                    DualAnchor.mode = arg & 0xFF;
                    ProfileStore.setStrategy(arg & 0xFF);
                    return CM_PROFILE | CM_DRAFT | CM_USER;
                } else {
                    return CM_CONSUMED;
                }
            default:
                return CM_CONSUMED;
        }
    }

    (:testSupport)
    function dispatch(code as Number, arg as Number) as Number {
        return normalize() | apply(code, arg);
    }

    // ---- draft 조절 --------------------------------------------------------------------
    function _adjReps(p as Number, n as Number) as Number {
        if (p == PH_TIMED_PAUSED || p == PH_TIMED_DONE) {
            var corr = Bytes.s16(SessionStore.buf, SessionStore.H_TCORR);
            var base = timedElapsedMs() / 1000;
            var rec = MathUtil.iClamp(base + corr + n, 0, SEC_MAX);
            var nc = rec - base;
            if (nc == corr) {
                return CM_CONSUMED;
            }
            SessionStore.p16(SessionStore.H_TCORR, nc);
            return CM_DRAFT | CM_PERSIST | CM_USER;
        }
        if (!(p == PH_PREP || p == PH_IN_SET || p == PH_TIMED_PREP || (p >= PH_REST_RUNNING && p <= PH_REST_OVERTIME_SLEEP))) {
            return CM_CONSUMED;
        }
        var b = SessionStore.buf;
        var t = b[SessionStore.H_CURSET] & 0xFF;
        if (t == NO_IDX) {
            return CM_CONSUMED;
        }
        var o = SessionStore.SET_OFF + t * SessionStore.SET_REC;
        var timed = Catalog.isTimed(b[SessionStore.SLOT_OFF + (b[SessionStore.H_CURSLOT] & 0xFF) * SessionStore.SLOT_REC] & 0xFF);
        var cur = (DualAnchor.derive(t, false) >> 16) & 0xFFF;
        var v = cur + n;
        var lo = timed ? SEC_MIN : 0;
        var hi = timed ? SEC_MAX : REPS_MAX;
        v = (v < lo) ? lo : ((v > hi) ? hi : v);
        if (v == cur) {
            return CM_CONSUMED;   // 상·하한: manual·dirty 미설정
        }
        b[o + SessionStore.SE_VREPS] = v & 0xFF;
        b[o + SessionStore.SE_VREPS + 1] = (v >> 8) & 0xFF;
        b[o + SessionStore.SE_FLAGS] = (b[o + SessionStore.SE_FLAGS] & 0xFF) | SF_MANUAL_REPS;
        return CM_DRAFT | CM_PERSIST | CM_USER;
    }

    // arg = ±(1 | stepIdx << ARG_STEP_SHIFT | ARG_MIN_STEP). 부호 = 방향.
    // 횟수는 고정하지 않는다: 수동 중량이면 DualAnchor 가 Epley 로 즉시 재환산한다.
    function _adjWeight(p as Number, arg as Number) as Number {
        if (!(p == PH_PREP || p == PH_IN_SET || (p >= PH_REST_RUNNING && p <= PH_REST_OVERTIME_SLEEP))) {
            return CM_CONSUMED;
        }
        var b = SessionStore.buf;
        var t = b[SessionStore.H_CURSET] & 0xFF;
        if (t == NO_IDX) {
            return CM_CONSUMED;
        }
        var o = SessionStore.SET_OFF + t * SessionStore.SET_REC;
        var ex = b[SessionStore.SLOT_OFF + (b[SessionStore.H_CURSLOT] & 0xFF) * SessionStore.SLOT_REC] & 0xFF;
        var a = (arg < 0) ? -arg : arg;
        // 맨몸·시간 종목은 WeightModel.step 이 cur 를 그대로 돌려준다 → CM_CONSUMED.
        var cur = DualAnchor.derive(t, false) & 0xFFFF;
        var v = WeightModel.step(ex, cur, (arg < 0) ? -1 : 1, (a >> ARG_STEP_SHIFT) & 3, (a & ARG_MIN_STEP) != 0);
        if (v == cur) {
            return CM_CONSUMED;
        }
        b[o + SessionStore.SE_VKG] = v & 0xFF;
        b[o + SessionStore.SE_VKG + 1] = (v >> 8) & 0xFF;
        b[o + SessionStore.SE_FLAGS] = (b[o + SessionStore.SE_FLAGS] & 0xFF) | SF_MANUAL_KG;
        return CM_DRAFT | CM_PERSIST | CM_USER;
    }

    (:testSupport)
    function resetDraft() as Number {
        var t = target();
        if (t == NO_IDX || SessionStore.stStatus(t) != ST_PENDING) {
            return CM_CONSUMED;
        }
        var f = SessionStore.stFlags(t);
        if ((f & (SF_MANUAL_KG | SF_MANUAL_REPS)) == 0) {
            return CM_CONSUMED;
        }
        SessionStore.stSetFlags(t, f & ~(SF_MANUAL_KG | SF_MANUAL_REPS));
        return CM_DRAFT | CM_PERSIST | CM_USER;
    }

    // ---- 세트 진입 · 완료 · Undo ------------------------------------------------------
    function _isTimedSet(i as Number) as Boolean {
        return Catalog.isTimed(SessionStore.slEx(SessionStore.stSlot(i)));
    }

    // 대상 i 로 커서 이동 + 준비 화면(PREP / TIMED_PREP). i == NO_IDX 면 ALL_DONE.
    function _toPrep(i as Number) as Void {
        var store = SessionStore;
        store.p8(SessionStore.H_CURSET, i);
        _clearTime();
        if (i == NO_IDX) {
            store.setPhase(PH_ALL_DONE);
            _captureSummary();
            return;
        }
        store.p8(SessionStore.H_CURSLOT, store.stSlot(i));
        store.setPhase(_isTimedSet(i) ? PH_TIMED_PREP : PH_PREP);
    }

    function _clearTime() as Void {
        SessionStore.p32(SessionStore.H_TEL, 0);
        SessionStore.p16(SessionStore.H_TCORR, 0);
    }

    // PREP/휴식 → 기록(IN_SET). 다음이 시간 종목이면 TIMED_PREP.
    function _enterSet() as Number {
        var t = SessionStore.curSet();
        if (t == NO_IDX) {
            return CM_CONSUMED;
        }
        SessionStore.setSflag(SFL_UNDO, false);
        SessionStore.p8(SessionStore.H_RESTOWNER, NO_IDX);
        _clearTime();
        SessionStore.setPhase(_isTimedSet(t) ? PH_TIMED_PREP : PH_IN_SET);
        _emit(EV_ENTER_SET);
        return CM_PHASE | CM_DRAFT | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
    }

    function _restSecFor(i as Number) as Number {
        return SessionStore.isMain(i) ? SessionStore.slRestSec(SessionStore.stSlot(i)) : W1_REST_SEC;
    }

    function _complete(kg as Number, reps as Number) as Number {
        var store = SessionStore;
        var i = store.curSet();
        if (i == NO_IDX) {
            return CM_CONSUMED;
        }
        var s = store.stSlot(i);
        store.stSetVal(i, kg, reps);
        store.stSetStatus(i, ST_DONE);
        var q = store.seq() + 1;
        store.p8(SessionStore.H_SEQ, q);
        store.stSetSeq(i, q);
        if (store.isMain(i)) {
            store.p8(store._so(s) + SessionStore.SR_LASTDONE, i);
        }
        store.setSflag(SFL_UNDO, true);
        store.p32(SessionStore.H_LASTDONE_EP, nowEp);
        lastCompletedAtMs = nowMs;
        hasCompletedAt = true;
        store.p8(SessionStore.H_RESTOWNER, s);
        var nx = store.nextTarget();
        if (nx == NO_IDX) {
            _toPrep(nx);
        } else {
            _clearTime();
            store.p8(SessionStore.H_CURSET, nx);
            store.p8(SessionStore.H_CURSLOT, store.stSlot(nx));
            _startRest(_restSecFor(i));
        }
        _emit(EV_SET_DONE);
        return CM_PHASE | CM_DRAFT | CM_CURSOR | CM_TIMER | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
    }

    function _startRest(sec as Number) as Void {
        restUnknown = false;
        dueMs = nowMs + sec * 1000;
        SessionStore.p8(SessionStore.H_REST5, sec / 5);
        SessionStore.setPhase(PH_REST_RUNNING);
        _writeDue();
    }

    // dueMs → (dueEpoch, dueSubMs). 초과 중이면 과거 epoch (내림 나눗셈).
    function _writeDue() as Void {
        if (restUnknown || nowEp < RTC_MIN_EPOCH) {
            SessionStore.p32(SessionStore.H_DUE, 0);
            SessionStore.p16(SessionStore.H_DUESUB, 0);
            return;
        }
        var rem = dueMs - nowMs + nowSubMs;
        var sec = rem / 1000;
        var sub = rem % 1000;
        if (sub < 0) {
            sub += 1000;
            sec--;
        }
        SessionStore.p32(SessionStore.H_DUE, nowEp + sec);
        SessionStore.p16(SessionStore.H_DUESUB, sub);
    }

    // dueMs 기준 휴식 하위 Phase 재계산 (REST_PIN·재개 공통, 무진동).
    function _restPhase() as Void {
        var r = dueMs - nowMs;
        SessionStore.setPhase((r > 0) ? PH_REST_RUNNING
            : ((-r >= OVERTIME_SLEEP_MS) ? PH_REST_OVERTIME_SLEEP : PH_REST_OVERTIME));
    }

    function _undo() as Number {
        var store = SessionStore;
        var q = store.seq();
        var j = store.setWithSeq(q);
        if (j == NO_IDX) {
            return CM_CONSUMED;
        }
        var s = store.stSlot(j);
        var rec = store.stVReps(j);
        store.stSetStatus(j, ST_PENDING);
        store.stSetSeq(j, 0);
        store.p8(SessionStore.H_SEQ, q - 1);
        store.recomputeLastDone(s);
        store.p8(SessionStore.H_CURSET, j);
        store.p8(SessionStore.H_CURSLOT, s);
        store.p8(SessionStore.H_RESTOWNER, NO_IDX);
        store.setSflag(SFL_UNDO, false);
        hasCompletedAt = false;
        if (Catalog.isTimed(store.slEx(s))) {
            store.p32(SessionStore.H_TEL, rec * 1000);
            store.p16(SessionStore.H_TCORR, 0);
            store.setPhase(PH_TIMED_DONE);
        } else {
            store.setPhase(PH_IN_SET);
        }
        _emit(EV_SET_UNDONE);
        return CM_PHASE | CM_DRAFT | CM_CURSOR | CM_TIMER | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
    }

    // ---- 시간 운동 ---------------------------------------------------------------------
    function _timedRun() as Number {
        var store = SessionStore;
        var t = store.curSet();
        tTargetMs = (DualAnchor.derive(t, false) >> 16 & 0xFFF) * 1000;
        if (store.phase() == PH_TIMED_PREP) { _clearTime(); }
        tElBaseMs = store.h32(SessionStore.H_TEL);
        tRunStartMs = nowMs;
        store.p32(SessionStore.H_TREM, tTargetMs - tElBaseMs);
        store.setPhase(PH_TIMED_RUNNING);
        return CM_PHASE | CM_TIMER | CM_TIMERS | CM_PERSIST | CM_USER;
    }

    function _timedPause() as Number {
        var el = timedElapsedMs();
        SessionStore.p32(SessionStore.H_TEL, el);
        SessionStore.p32(SessionStore.H_TREM, tTargetMs - el);
        SessionStore.setPhase(PH_TIMED_PAUSED);
        return CM_PHASE | CM_TIMER | CM_TIMERS | CM_PERSIST | CM_USER;
    }

    // ---- 순서 · 웜업 · 휴식 고정 ------------------------------------------------------
    // 종목 전환: 휴식 중이면 휴식 유지(다음 대상만 교체), 아니면 새 종목 준비 화면.
    function _moveNext(p as Number, slot as Number) as Number {
        var store = SessionStore;
        if (!(p == PH_PREP || p == PH_IN_SET || p == PH_TIMED_PREP || isRest(p))) {
            return CM_CONSUMED;
        }
        var cs = store.curSlot();
        if (slot < 0 || slot >= store.nSlots() || slot == cs) {
            return CM_CONSUMED;
        }
        var i = store.firstPendingOf(slot);
        if (i == NO_IDX) {
            return CM_CONSUMED;
        }
        store.moveBefore(slot, cs);
        store.p8(SessionStore.H_SWITCHED, (cs != NO_IDX && store.slotHasPending(cs)) ? cs : NO_IDX);
        store.p8(SessionStore.H_CURSLOT, slot);
        store.p8(SessionStore.H_CURSET, i);
        store.setSflag(SFL_MODIFIED, true);
        if (!isRest(p)) {
            _toPrep(i);
        }
        return CM_ORDER | CM_CURSOR | CM_DRAFT | CM_PHASE | CM_PERSIST | CM_USER;
    }

    // 이 종목 건너뛰기: 남은 세트 생략 → 다음 종목 준비 (없으면 ALL_DONE).
    function _endExercise(p as Number) as Number {
        var store = SessionStore;
        if (!(p == PH_PREP || (p >= PH_IN_SET && p <= PH_TIMED_DONE && p != PH_TIMED_RUNNING))) {
            return CM_CONSUMED;
        }
        var s = store.curSlot();
        var f = store.slFirst(s);
        var e = f + store.slN(s);
        _skipPending(f, e);
        store.setSflag(SFL_MODIFIED, true);
        _toPrep(store.nextTarget());
        return CM_ORDER | CM_CURSOR | CM_DRAFT | CM_PHASE | CM_TIMERS | CM_PERSIST | CM_USER;
    }

    // W1 삽입 (현실 처방 또는 프로필 고정값) → 웜업 준비 화면. 본세트 계획·앵커는 그대로.
    function _insertW1() as Number {
        var store = SessionStore;
        var t = store.curSet();
        var s = store.stSlot(t);
        var spec = warmupFor(t);
        var w = store.insertSet(s, store.slFirst(s), KIND_WARMUP, spec & 0xFFFF, spec >> 16);
        if (w < 0) {
            return CM_CONSUMED;
        }
        store.setSflag(SFL_MODIFIED, true);
        _toPrep(w);
        return CM_ORDER | CM_CURSOR | CM_DRAFT | CM_PHASE | CM_PERSIST | CM_USER;
    }

    // 이 웜업 취소: 미완료 W1 제거 → 본세트 1 준비.
    function _cancelWarmup(p as Number) as Number {
        var store = SessionStore;
        var t = store.curSet();
        if (!(p == PH_PREP || p == PH_IN_SET) || !targetIsWarmup()) {
            return CM_CONSUMED;
        }
        var s = store.stSlot(t);
        if (!store.removeSet(t)) {
            return CM_CONSUMED;
        }
        store.setSflag(SFL_MODIFIED, true);
        _toPrep(store.firstPendingOf(s));
        return CM_ORDER | CM_CURSOR | CM_DRAFT | CM_PHASE | CM_PERSIST | CM_USER;
    }

    // 이 웜업 루틴에 고정: 현재 W1 (kg, reps) → 프로필 warmupPins (A/B 저장은 Persistence).
    function _pinWarmup(p as Number) as Number {
        if (!(p == PH_PREP || p == PH_IN_SET) || !targetIsWarmup()) {
            return CM_CONSUMED;
        }
        var t = SessionStore.curSet();
        var d = DualAnchor.derive(t, false);
        if (!ProfileStore.setWarmPin(SessionStore.slEx(SessionStore.stSlot(t)), DualAnchor.kgOf(d), DualAnchor.repsOf(d))) {
            return CM_CONSUMED;
        }
        return CM_UI | CM_PROFILE | CM_USER;
    }

    function _restPin(p as Number, slot as Number, sec as Number) as Number {
        var store = SessionStore;
        if (target() == NO_IDX || slot >= store.nSlots()
            || (store.h8(SessionStore.H_PIN_SLOT) != NO_IDX && store.h8(SessionStore.H_PIN_SLOT) != slot)
            || !ProfileStore.validPin(sec)) {
            return CM_CONSUMED;
        }
        store.slSetRest5(slot, sec / 5);
        var m = CM_UI | CM_PERSIST | CM_PROFILE | CM_USER;
        if (isRest(p) && store.restOwner() == slot && !restUnknown) {
            var last = store.setWithSeq(store.seq());
            if (last != NO_IDX && store.isMain(last)) {
                // 경과 = 원래 목표 + (now − due). 새 due = now + (new − 경과) = due + (new − 원래 목표).
                dueMs += (sec - store.h8(SessionStore.H_REST5) * 5) * 1000;
                store.p8(SessionStore.H_REST5, sec / 5);
                _restPhase();
                _writeDue();
                m |= CM_PHASE | CM_TIMER | CM_TIMERS;
                if (p != PH_REST_RUNNING && store.phase() == PH_REST_RUNNING) {
                    // 이전 만료가 무효 → 남은 여유 진동 취소 (Feedback 은 EV_ENTER_SET 을 「남은 진동 취소」로 처리).
                    _emit(EV_ENTER_SET);
                    m |= CM_EVENTS;
                }
            }
        }
        store.p8(SessionStore.H_PIN_SLOT, slot);
        store.p16(SessionStore.H_PIN_SEC, sec);
        return m;
    }

    // ---- 세션 시작 · 종료 · 폐기 ------------------------------------------------------
    function beginPrep(routineIdx as Number, uid as Number) as Number {
        finishedView = false;
        gatePending = false;
        hasCompletedAt = false;
        SessionStore.beginSession(Catalog.routineId(routineIdx), SeedMeta.SEED_REV, uid, nowEp);
        SessionStore.p32(SessionStore.H_LASTMUT, nowEp);
        return CM_PHASE | CM_UI;
    }

    // PREPARING → 첫 세트 (SYS_READY). 슬롯 0개면 홈으로.
    function ready() as Number {
        var store = SessionStore;
        if (store.kind() == SK_EMPTY || store.phase() != PH_PREPARING) {
            return CM_CONSUMED;
        }
        if (store.nSlots() == 0) {
            store.initEmpty();
            return CM_PHASE | CM_PERSIST;
        }
        var ns = store.nSlots();
        for (var s = 0; s < ns; s++) {
            var pin = ProfileStore.pinRest(store.slEx(s));
            if (pin > 0) {
                store.slSetRest5(s, pin / 5);
            }
        }
        store.p8(SessionStore.H_CURSLOT, 0);
        _toPrep(store.nextTarget());
        return CM_PHASE | CM_DRAFT | CM_CURSOR | CM_TIMERS | CM_PERSIST;
    }

    function _finish(p as Number) as Number {
        var store = SessionStore;
        if (store.kind() == SK_EMPTY || p == PH_PREPARING || p == PH_FINISHING) {
            return CM_CONSUMED;
        }
        if (store.countStatus(ST_DONE) == 0) {
            return discard();   // 0세트 완료 = 저장 없이 폐기
        }
        _skipPending(0, store.nSets());
        _captureSummary();
        store.p8(SessionStore.H_CURSET, NO_IDX);
        store.setSflag(SFL_UNDO, false);
        store.setSflag(SFL_FINISHING, true);
        store.setPhase(PH_FINISHING);
        store.p16(SessionStore.H_HISTMASK, 0);
        _emit(EV_LEAVE);
        return CM_PHASE | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
    }

    function _skipPending(first as Number, end as Number) as Void {
        for (var i = first; i < end; i++) {
            if (SessionStore.stStatus(i) == ST_PENDING) {
                SessionStore.stSetStatus(i, ST_SKIPPED);
            }
        }
    }

    function _captureSummary() as Void {
        var store = SessionStore;
        var n = store.nSets();
        var done = 0;
        var planned = 0;
        var vol = 0;
        for (var i = 0; i < n; i++) {
            if (!store.isMain(i)) {
                continue;
            }
            planned++;
            if (store.stStatus(i) == ST_DONE) {
                done++;
                var ex = store.slEx(store.stSlot(i));
                var kg = store.stVKg(i);
                if (Catalog.usesWeight(ex) && !Catalog.isAssisted(ex) && kg != KG_UNSET) {
                    vol += kg * store.stVReps(i);
                }
            }
        }
        sumDone = done;
        sumPlanned = planned;
        sumVolKg = vol / 10;
        var st = store.h32(SessionStore.H_START);
        sumMin = (nowEp >= st && st >= RTC_MIN_EPOCH) ? (nowEp - st) / 60 : 0;
        sumRoutine = store.h8(SessionStore.H_ROUTINE);
    }

    // 커밋 파이프라인 종료 후 (EMPTY 저장 성공) 호출.
    function committed() as Number {
        finishedView = true;
        return CM_PHASE | CM_UI;
    }

    function discard() as Number {
        SessionStore.initEmpty();
        finishedView = false;
        gatePending = false;
        hasCompletedAt = false;
        _emit(EV_LEAVE);
        return CM_PHASE | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
    }

    // ---- 재개 (부팅 시 1회, 채택된 버퍼 기준) -----------------------------------------
    function restore() as Number {
        finishedView = false;
        gatePending = false;
        hasCompletedAt = false;
        restUnknown = false;
        if (SessionStore.kind() == SK_EMPTY) {
            return CM_PHASE;
        }
        var p = SessionStore.phase();
        if (p == PH_ALL_DONE || p == PH_FINISHING) {
            _captureSummary();
        }
        if (p == PH_FINISHING) {
            return CM_PHASE;   // 커밋 파이프라인 재시도
        }
        if (p == PH_PREPARING) {
            SessionStore.initEmpty();   // 준비 중 중단: 기록 0, 폐기
            return CM_PHASE | CM_PERSIST;
        }
        var lm = SessionStore.h32(SessionStore.H_LASTMUT);
        var delta = nowEp - lm;
        gatePending = (nowEp < RTC_MIN_EPOCH) || (delta < 0) || (delta >= RESUME_GATE_SEC);
        _rebuildTimers();
        return CM_PHASE;
    }

    function _rebuildTimers() as Void {
        var store = SessionStore;
        var p = store.phase();
        if (isRest(p)) {
            // 꺼진 동안 지난 deadline 은 진동 없이 OVERTIME/SLEEP 로 복원. RTC 무효면 SLEEP.
            var epoch = store.h32(SessionStore.H_DUE);
            var rem = MathUtil.iClamp(epoch - nowEp, -100000, 1276) * 1000
                + store.h16(SessionStore.H_DUESUB) - nowSubMs;
            restUnknown = nowEp < RTC_MIN_EPOCH || epoch < RTC_MIN_EPOCH;
            dueMs = nowMs + (restUnknown ? -OVERTIME_SLEEP_MS : rem);
            _restPhase();
        } else if (p == PH_TIMED_RUNNING || p == PH_TIMED_PAUSED) {
            store.setPhase(PH_TIMED_PAUSED);   // 꺼진 시간은 버틴 시간이 아니다
            tTargetMs = DualAnchor.repsOf(DualAnchor.derive(store.curSet(), false)) * 1000;
        }
        if (store.hasSflag(SFL_UNDO)) {
            var age = nowEp - store.h32(SessionStore.H_LASTDONE_EP);
            if (nowEp >= RTC_MIN_EPOCH && age >= 0 && age <= UNDO_BOOST_MS / 1000) {
                lastCompletedAtMs = nowMs - age * 1000;
                hasCompletedAt = true;
            }
        }
    }

    // 게이트 선택.
    function resume(mode as Number) as Number {
        gatePending = false;
        if (mode == RESUME_SAVE_END) {
            return _finish(phase());
        } else if (mode == RESUME_DISCARD) {
            return discard();
        }
        return CM_PHASE | CM_TIMERS | CM_USER;
    }

    // 저장 직전 RAM 시계를 헤더에 체크포인트 (Persistence flush pass).
    function checkpoint() as Void {
        var p = SessionStore.phase();
        if (isRest(p)) {
            _writeDue();
        } else if (p == PH_TIMED_RUNNING) {
            var el = MathUtil.iClamp(timedElapsedMs(), 0, tTargetMs);
            SessionStore.p32(SessionStore.H_TEL, el);
            SessionStore.p32(SessionStore.H_TREM, tTargetMs - el);
        }
    }
}
