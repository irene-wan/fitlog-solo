// Domain reducer (docs/10 v2.4 §1-1). Input changes the session image and returns a change mask.
// 3세션 루프: PREP(준비) → IN_SET(기록) → REST_RUNNING → REST_OVERTIME(+초과) → REST_OVERTIME_SLEEP(+15분, 0Hz).
// I/O 0, 할당 0 (Hot). 시간은 호출자가 넘긴 getTimer ms(모듈러 비교 전용)와 epoch 초만 사용한다.
// 영속 상태는 buf 한 곳에만 있고, 여기의 RAM 변수는 재개 시 재구성 가능한 파생값이다.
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

    (:testSupport)
    function setClock(ms as Number, ep as Number) as Void {
        nowMs = ms;
        nowEp = ep;
    }

    // ---- 질의 --------------------------------------------------------------------------
    // 핫 질의는 buf 를 직접 읽는다 (FR55 호출 1회 ≈ 0.25ms, 접근자 3단 체인 제거).
    function phase() as Number {
        var p = buf[H_PHASE];
        return p == PH_IDLE && finishedView ? PH_FINISHED : p;
    }

    function isRest(p as Number) as Boolean {
        return p >= PH_REST_RUNNING && p <= PH_REST_OVERTIME_SLEEP;
    }

    // 현재 draft 대상 세트 (PREP/IN_SET/TIMED_* = 현재, REST_* = 다음). 없으면 NO_IDX.
    function target() as Number {
        var b = buf;
        var p = b[H_PHASE];
        if (p >= PH_PREP && p <= PH_REST_OVERTIME_SLEEP) {
            return b[H_CURSET];
        }
        return NO_IDX;
    }

    function targetEx() as Number {
        var t = target();
        if (t == NO_IDX) {
            return NO_IDX;
        }
        var b = buf;
        return b[SLOT_OFF + b[H_CURSLOT] * SLOT_REC];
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
        if (buf[H_PHASE] == PH_REST_OVERTIME_SLEEP) {
            return OVERTIME_SLEEP_MS;
        }
        var o = nowMs - dueMs;
        return (o < 0) ? 0 : o;
    }

    function timedElapsedMs() as Number {
        if (buf[H_PHASE] == PH_TIMED_RUNNING) {
            return tElBaseMs + (nowMs - tRunStartMs);
        }
        return readU32(buf, H_TEL);
    }

    function timedRecordSec() as Number {
        return clampInt(timedElapsedMs() / 1000 + readS16(buf, H_TCORR), 0, SEC_MAX);
    }

    function undoEligible() as Boolean {
        var p = phase();
        return hasSflag(SFL_UNDO) && buf[H_SEQ] > 0 && (isRest(p) || p == PH_ALL_DONE);
    }

    function undoBoosted() as Boolean {
        var age = nowMs - lastCompletedAtMs;
        return undoEligible() && hasCompletedAt && age >= 0 && age <= UNDO_BOOST_MS;
    }

    // 현재 대상이 미완료 웜업(W1)인가 (설정 메뉴: 고정/취소 분기).
    function targetIsWarmup() as Boolean {
        var t = target();
        return t != NO_IDX && stKind(t) == KIND_WARMUP;
    }

    // 현재 대상에 넣을 W1 처방 (프로필 고정 우선, 없으면 현실 처방). kg | reps<<16, 숨김이면 0.
    function warmupFor(t as Number) as Number {
        var ex = slotByte(setByte(t, SE_SLOT), SR_EX);
        var w = ProfileStore.warmPin(ex);
        return (w != 0) ? w : Catalog.warmupSpec(ex, DualAnchor.kgOf(DualAnchor.derive(t, false)));
    }

    // W1 메뉴 노출 조건 (docs/10 §1-2): PREP/IN_SET, 본세트 1 미완료, 유효 중량, 비보조·비시간·비맨몸.
    function canWarmup() as Boolean {
        var p = phase();
        if (!(p == PH_PREP || p == PH_IN_SET) || buf[H_NSETS] >= MAX_SETS) {
            return false;
        }
        var t = buf[H_CURSET];
        if (t == NO_IDX || !isMain(t)) {
            return false;
        }
        var s = setByte(t, SE_SLOT);
        if (Catalog.isAssisted(slotByte(s, SR_EX))) {
            return false;
        }
        var f = slotByte(s, SR_FIRST);
        var e = f + slotByte(s, SR_NSETS);
        for (var i = f; i < e; i++) {
            if (!isMain(i) || stStatus(i) != ST_PENDING) {
                return false;   // 이미 웜업 존재 또는 본세트 수행됨
            }
        }
        return warmupFor(t) != 0;
    }

    function pinTargetSlot() as Number {
        var session = buf;
        var p = phase();
        if (isRest(p) && session[H_RESTOWNER] != NO_IDX) {
            return session[H_RESTOWNER];
        }
        return session[H_CURSLOT];
    }

    // ---- due 정규화 (키 처리·틱 전) --------------------------------------------------
    // REST_RUNNING 0초 → OVERTIME(+여유 진동 5회) → +900초 → SLEEP(0Hz). 늦게 깨어 이미 900초를 넘었으면 바로 SLEEP(무진동).
    function normalize() as Number {
        var b = buf;
        var p = b[H_PHASE];
        if (p < PH_TIMED_RUNNING || p > PH_REST_OVERTIME) {
            return 0;   // 준비·기록·휴식 SLEEP 등: 시간 만료 없음 (핫패스 조기 반환)
        }
        var over = nowMs - dueMs;
        if (p >= PH_REST_RUNNING && over >= 0) {
            if (over >= OVERTIME_SLEEP_MS) {
                b[H_PHASE] = PH_REST_OVERTIME_SLEEP;
                return CM_PHASE | CM_TIMER | CM_TIMERS | CM_PERSIST;
            }
            if (p == PH_REST_RUNNING) {
                b[H_PHASE] = PH_REST_OVERTIME;
                _emit(EV_REST_DUE);
                return CM_PHASE | CM_TIMER | CM_TIMERS | CM_EVENTS | CM_PERSIST;
            }
        }
        if (p == PH_TIMED_RUNNING && timedElapsedMs() >= tTargetMs) {
            _saveTimed(tTargetMs, 0, PH_TIMED_DONE);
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
        var p = buf[H_PHASE];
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
    // One if-chain (hot draft first): each action body lives here, so a key costs one call.
    function apply(code as Number, arg as Number) as Number {
        var p = phase();
        var b = buf;
        var t = b[H_CURSET];
        var prepOrSet = p == PH_PREP || p == PH_IN_SET;
        if (code == A_ADJ_REPS || code == A_ADJ_WEIGHT) {
            var weight = code == A_ADJ_WEIGHT;
            if (!weight && (p == PH_TIMED_PAUSED || p == PH_TIMED_DONE)) {
                var corr = readS16(b, H_TCORR);
                var base = timedElapsedMs() / 1000;
                var next = clampInt(base + corr + arg, 0, SEC_MAX) - base;
                if (corr == next) { return CM_CONSUMED; }
                writeU16(b, H_TCORR, next);
            } else {
                if (t == NO_IDX || (!prepOrSet && (weight || p != PH_TIMED_PREP)
                    && (p < PH_REST_RUNNING || p > PH_REST_OVERTIME_SLEEP))) { return CM_CONSUMED; }
                var ex = b[SLOT_OFF + b[H_CURSLOT] * SLOT_REC];
                var o = SET_OFF + t * SET_REC;
                var d = DualAnchor.derive(t, false);
                var current = weight ? d & 0xFFFF : (d >> 16) & 0xFFF;
                var value = 0;
                if (weight) {
                    // Manual weight keeps the reps recommendation live.
                    var a = arg < 0 ? -arg : arg;
                    value = Catalog.step(ex, current, arg < 0 ? -1 : 1, (a >> ARG_STEP_SHIFT) & 3, (a & ARG_MIN_STEP) != 0);
                } else {
                    var timed = Catalog.isTimed(ex);
                    var lo = timed ? SEC_MIN : 0;
                    var hi = timed ? SEC_MAX : REPS_MAX;
                    value = current + arg;
                    value = value < lo ? lo : (value > hi ? hi : value);
                }
                if (value == current) { return CM_CONSUMED; }
                var at = o + (weight ? SE_VKG : SE_VREPS);
                b[at] = value & 0xFF;
                b[at + 1] = (value >> 8) & 0xFF;
                b[o + SE_FLAGS] = b[o + SE_FLAGS] | (weight ? SF_MANUAL_KG : SF_MANUAL_REPS);
            }
            return CM_DRAFT | CM_PERSIST | CM_USER;
        }
        if (code == A_ENTER_SET) {
            // PREP/휴식 → 기록(IN_SET). 다음이 시간 종목이면 TIMED_PREP.
            if (!(p == PH_PREP || isRest(p)) || t == NO_IDX) { return CM_CONSUMED; }
            setSflag(SFL_UNDO, false);
            b[H_RESTOWNER] = NO_IDX;
            _clearTime();
            b[H_PHASE] = Catalog.isTimed(b[SLOT_OFF + b[SET_OFF + t * SET_REC + SE_SLOT] * SLOT_REC]) ? PH_TIMED_PREP : PH_IN_SET;
            _emit(EV_ENTER_SET);
            return CM_PHASE | CM_DRAFT | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
        }
        if ((code == A_COMPLETE_SET && (p == PH_IN_SET || p == PH_TIMED_DONE))
            || (code == A_TIMED_FINISH && p == PH_TIMED_PAUSED)) {
            // 완료: draft(또는 시간 기록) 확정 → 다음 대상 휴식, 없으면 ALL_DONE.
            if (t == NO_IDX) { return CM_CONSUMED; }
            var value = p == PH_IN_SET ? DualAnchor.derive(t, false) : timedRecordSec() << 16;
            var o = setOffset(t);
            var s = b[o + SE_SLOT];
            var main = isMain(t);
            writeU32(b, o + SE_VKG, value & 0xFFFFFFF);
            stSetStatus(t, ST_DONE);
            var q = b[H_SEQ] + 1;
            b[H_SEQ] = q;
            b[o + SE_SEQ] = q;
            if (main) {
                b[_so(s) + SR_LASTDONE] = t;
            }
            setSflag(SFL_UNDO, true);
            writeU32(b, H_LASTDONE_EP, nowEp);
            lastCompletedAtMs = nowMs;
            hasCompletedAt = true;
            b[H_RESTOWNER] = s;
            var nx = nextTarget();
            if (nx == NO_IDX) {
                _toPrep(nx);
            } else {
                _clearTime();
                selectSet(nx);
                var sec = main ? slRestSec(s) : W1_REST_SEC;
                restUnknown = false;
                dueMs = nowMs + sec * 1000;
                b[H_REST5] = sec / 5;
                b[H_PHASE] = PH_REST_RUNNING;
                _writeDue();
            }
            _emit(EV_SET_DONE);
            return CM_PHASE | CM_DRAFT | CM_CURSOR | CM_TIMER | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
        }
        if (code == A_UNDO_LAST) {
            var q = b[H_SEQ];
            var j = undoEligible() ? setWithSeq(q) : NO_IDX;
            if (j == NO_IDX) {
                return CM_CONSUMED;
            }
            var s = setByte(j, SE_SLOT);
            var rec = setWord(j, SE_VREPS);
            stSetStatus(j, ST_PENDING);
            b[setOffset(j) + SE_SEQ] = 0;
            b[H_SEQ] = q - 1;
            recomputeLastDone(s);
            selectSet(j);
            b[H_RESTOWNER] = NO_IDX;
            setSflag(SFL_UNDO, false);
            hasCompletedAt = false;
            if (Catalog.isTimed(slotByte(s, SR_EX))) {
                writeU32(b, H_TEL, rec * 1000);
                writeU16(b, H_TCORR, 0);
                b[H_PHASE] = PH_TIMED_DONE;
            } else {
                b[H_PHASE] = PH_IN_SET;
            }
            _emit(EV_SET_UNDONE);
            return CM_PHASE | CM_DRAFT | CM_CURSOR | CM_TIMER | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
        }
        if (code == A_TIMED_START || code == A_TIMED_PAUSE) {
            if (p == PH_TIMED_PAUSED || (code == A_TIMED_START && p == PH_TIMED_PREP)) {
                // 시작·재개. 새 시간 세트 시작은 진입 신호 (FIT 지연 LAP 해제).
                tTargetMs = (DualAnchor.derive(t, false) >> 16 & 0xFFF) * 1000;
                var fresh = p == PH_TIMED_PREP;
                if (fresh) {
                    _clearTime();
                    _emit(EV_ENTER_SET);
                }
                tElBaseMs = readU32(b, H_TEL);
                tRunStartMs = nowMs;
                writeU32(b, H_TREM, tTargetMs - tElBaseMs);
                b[H_PHASE] = PH_TIMED_RUNNING;
                return CM_PHASE | CM_TIMER | CM_TIMERS | CM_PERSIST | CM_USER | (fresh ? CM_EVENTS : 0);
            }
            if (code != A_TIMED_PAUSE || p != PH_TIMED_RUNNING) {
                return CM_CONSUMED;
            }
            var el = timedElapsedMs();
            _saveTimed(el, tTargetMs - el, PH_TIMED_PAUSED);
            return CM_PHASE | CM_TIMER | CM_TIMERS | CM_PERSIST | CM_USER;
        }
        if (code == A_MOVE_NEXT) {
            // 종목 전환: 휴식 중이면 휴식 유지(다음 대상만 교체), 아니면 새 종목 준비 화면.
            var cs = b[H_CURSLOT];
            var i = arg < 0 || arg >= b[H_NSLOTS] || arg == cs ? NO_IDX : firstPendingOf(arg);
            if (!(prepOrSet || p == PH_TIMED_PREP || isRest(p)) || i == NO_IDX) {
                return CM_CONSUMED;
            }
            moveBefore(arg, cs);
            b[H_SWITCHED] = cs != NO_IDX && firstPendingOf(cs) != NO_IDX ? cs : NO_IDX;
            selectSet(i);
            setSflag(SFL_MODIFIED | SFL_ROUTINE_EDIT, true);
            if (!isRest(p)) {
                _toPrep(i);
            }
            return CM_ORDER | CM_CURSOR | CM_DRAFT | CM_PHASE | CM_PERSIST | CM_USER;
        }
        if (code == A_INSERT_SET) {
            // W1 삽입 (현실 처방 또는 프로필 고정값) → 웜업 준비 화면. 본세트 계획·앵커는 그대로.
            if (arg != KIND_WARMUP || !canWarmup()) { return CM_CONSUMED; }
            var s = setByte(t, SE_SLOT);
            var spec = warmupFor(t);
            var w = insertSet(s, slotByte(s, SR_FIRST), KIND_WARMUP, spec & 0xFFFF, spec >> 16);
            if (w < 0) {
                return CM_CONSUMED;
            }
            setSflag(SFL_MODIFIED, true);
            _toPrep(w);
            return CM_ORDER | CM_CURSOR | CM_DRAFT | CM_PHASE | CM_PERSIST | CM_USER;
        }
        if (code == A_REST_PIN) {
            var slot = (arg >> 16) & 0xFF;
            var sec = arg & 0xFFFF;
            var ex = slot < b[H_NSLOTS] ? slotByte(slot, SR_EX) : NO_IDX;
            var pin = b[H_PIN_OWNER];
            if (target() == NO_IDX || ex == NO_IDX || !ProfileStore.validPin(sec) || (pin != NO_IDX && pin != ex)) {
                return CM_CONSUMED;
            }
            slSetRest5(slot, sec / 5);
            var m = CM_UI | CM_PERSIST | CM_PROFILE | CM_USER;
            if (isRest(p) && b[H_RESTOWNER] == slot && !restUnknown) {
                var last = setWithSeq(b[H_SEQ]);
                if (last != NO_IDX && isMain(last)) {
                    // 경과 = 원래 목표 + (now − due). 새 due = now + (new − 경과) = due + (new − 원래 목표).
                    dueMs += (sec - b[H_REST5] * 5) * 1000;
                    b[H_REST5] = sec / 5;
                    var r = dueMs - nowMs;   // 휴식 하위 Phase 재계산 (무진동)
                    b[H_PHASE] = r > 0 ? PH_REST_RUNNING
                        : (-r >= OVERTIME_SLEEP_MS ? PH_REST_OVERTIME_SLEEP : PH_REST_OVERTIME);
                    _writeDue();
                    m |= CM_PHASE | CM_TIMER | CM_TIMERS;
                    if (p != PH_REST_RUNNING && b[H_PHASE] == PH_REST_RUNNING) {
                        // 이전 만료가 무효 → 남은 여유 진동 취소 (Feedback 은 EV_ENTER_SET 을 「남은 진동 취소」로 처리).
                        _emit(EV_ENTER_SET);
                        m |= CM_EVENTS;
                    }
                }
            }
            b[H_PIN_OWNER] = ex;
            setSflag(SFL_PIN_BY_EX, true);
            writeU16(b, H_PIN_SEC, sec);
            return m;
        }
        if (code == A_END_EXERCISE) {
            // 이 종목 건너뛰기: 남은 세트 생략 → 다음 종목 준비 (없으면 ALL_DONE).
            if (!(p == PH_PREP || (p >= PH_IN_SET && p <= PH_TIMED_DONE && p != PH_TIMED_RUNNING))) {
                return CM_CONSUMED;
            }
            var s = b[H_CURSLOT];
            var f = slotByte(s, SR_FIRST);
            _skipPending(f, f + slotByte(s, SR_NSETS));
            var flags = _so(s) + SR_FLAGS;
            b[flags] |= SLF_EXCLUDED;
            setSflag(SFL_MODIFIED | SFL_ROUTINE_EDIT, true);
            _toPrep(nextTarget());
            return CM_ORDER | CM_CURSOR | CM_DRAFT | CM_PHASE | CM_TIMERS | CM_PERSIST | CM_USER;
        }
        if ((code == A_PIN_WARMUP || code == A_CANCEL_WARMUP) && prepOrSet && targetIsWarmup()) {
            var s = setByte(t, SE_SLOT);
            if (code == A_PIN_WARMUP) {
                // 이 웜업 루틴에 고정: 현재 W1 (kg, reps) → 프로필 warmupPins (A/B 저장은 Persistence).
                var d = DualAnchor.derive(t, false);
                return ProfileStore.setWarmPin(slotByte(s, SR_EX), DualAnchor.kgOf(d), DualAnchor.repsOf(d))
                    ? CM_UI | CM_PROFILE | CM_USER : CM_CONSUMED;
            }
            // 이 웜업 취소: 미완료 W1 제거 → 본세트 1 준비.
            if (!removeSet(t)) {
                return CM_CONSUMED;
            }
            setSflag(SFL_MODIFIED, true);
            _toPrep(firstPendingOf(s));
            return CM_ORDER | CM_CURSOR | CM_DRAFT | CM_PHASE | CM_PERSIST | CM_USER;
        }
        if (code == A_FINISH_SESSION) {
            return _finish(p);
        }
        if (code == A_GO_HOME && p == PH_FINISHED) {
            finishedView = false;
            routineCandidate = null;
            return CM_PHASE | CM_USER;
        }
        if (code == A_SET_SETTING && ((arg >> 16) & 0xFF) == SETTING_ANCHOR && (arg & 0xFF) <= ANCHOR_OFF
            && (arg & 0xFF) != DualAnchor.mode) {
            DualAnchor.mode = arg & 0xFF;
            ProfileStore.buf[ProfileStore.P_STRATEGY] = arg & 0xFF;
            return CM_PROFILE | CM_DRAFT | CM_USER;
        }
        return CM_CONSUMED;
    }

    (:testSupport)
    function dispatch(code as Number, arg as Number) as Number {
        return normalize() | apply(code, arg);
    }

    (:testSupport)
    function resetDraft() as Number {
        var t = target();
        if (t == NO_IDX || stStatus(t) != ST_PENDING) {
            return CM_CONSUMED;
        }
        var f = setByte(t, SE_FLAGS);
        if ((f & (SF_MANUAL_KG | SF_MANUAL_REPS)) == 0) {
            return CM_CONSUMED;
        }
        buf[setOffset(t) + SE_FLAGS] = f & ~(SF_MANUAL_KG | SF_MANUAL_REPS);
        return CM_DRAFT | CM_PERSIST | CM_USER;
    }

    // ---- 세트 진입 · 완료 · Undo ------------------------------------------------------
    // 대상 i 로 커서 이동 + 준비 화면(PREP / TIMED_PREP). i == NO_IDX 면 ALL_DONE.
    function _toPrep(i as Number) as Void {
        var session = buf;
        selectSet(i);
        _clearTime();
        if (i == NO_IDX) {
            if (session[H_CURSLOT] == NO_IDX) { session[H_CURSLOT] = 0; }
            session[H_PHASE] = PH_ALL_DONE;
            _captureSummary();
            return;
        }
        session[H_PHASE] = Catalog.isTimed(slotByte(setByte(i, SE_SLOT), SR_EX)) ? PH_TIMED_PREP : PH_PREP;
    }

    function _clearTime() as Void {
        writeU32(buf, H_TEL, 0);
        writeU16(buf, H_TCORR, 0);
    }

    function _saveTimed(elapsed as Number, remaining as Number, p as Number) as Void {
        var b = buf;
        writeU32(b, H_TEL, elapsed);
        writeU32(b, H_TREM, remaining);
        b[H_PHASE] = p;
    }

    // dueMs → (dueEpoch, dueSubMs). 초과 중이면 과거 epoch (내림 나눗셈).
    function _writeDue() as Void {
        var session = buf;
        if (restUnknown || nowEp < RTC_MIN_EPOCH) {
            writeU32(session, H_DUE, 0);
            writeU16(session, H_DUESUB, 0);
            return;
        }
        var rem = dueMs - nowMs + nowSubMs;
        var sec = rem / 1000;
        var sub = rem % 1000;
        if (sub < 0) {
            sub += 1000;
            sec--;
        }
        writeU32(session, H_DUE, nowEp + sec);
        writeU16(session, H_DUESUB, sub);
    }

    // ---- 세션 시작 · 종료 · 폐기 ------------------------------------------------------
    function beginPrep(routineIdx as Number, uid as Number) as Number {
        _resetView();
        beginSession(Catalog.routineId(routineIdx), SeedMeta.SEED_REV, uid, nowEp);
        writeU32(buf, H_LASTMUT, nowEp);
        return CM_PHASE | CM_UI;
    }

    // PREPARING → 첫 세트 (SYS_READY). 슬롯 0개면 홈으로.
    function ready() as Number {
        var header = buf;
        if (header[H_KIND] == SK_EMPTY || header[H_PHASE] != PH_PREPARING) {
            return CM_CONSUMED;
        }
        if (header[H_NSLOTS] == 0) {
            initEmpty();
            return CM_PHASE | CM_PERSIST;
        }
        var ns = header[H_NSLOTS];
        for (var s = 0; s < ns; s++) {
            var pin = ProfileStore.pinRest(slotByte(s, SR_EX));
            if (pin > 0) {
                slSetRest5(s, pin / 5);
            }
        }
        header[H_CURSLOT] = 0;
        _toPrep(nextTarget());
        return CM_PHASE | CM_DRAFT | CM_CURSOR | CM_TIMERS | CM_PERSIST;
    }

    function _finish(p as Number) as Number {
        var session = buf;
        if (session[H_KIND] == SK_EMPTY || p == PH_PREPARING || p == PH_FINISHING) {
            return CM_CONSUMED;
        }
        if (_countFlags(0, session[H_NSETS], SET_ST_MASK, ST_DONE) == 0) {
            return discard();   // 0세트 완료 = 저장 없이 폐기
        }
        _skipPending(0, session[H_NSETS]);
        _captureSummary();
        session[H_CURSET] = NO_IDX;
        setSflag(SFL_UNDO, false);
        setSflag(SFL_FINISHING, true);
        session[H_PHASE] = PH_FINISHING;
        writeU16(session, H_HISTMASK, 0);
        _emit(EV_LEAVE);
        return CM_PHASE | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
    }

    function _skipPending(first as Number, end as Number) as Void {
        for (var i = first; i < end; i++) {
            if (stStatus(i) == ST_PENDING) {
                stSetStatus(i, ST_SKIPPED);
            }
        }
    }

    function _captureSummary() as Void {
        var session = buf;
        var n = session[H_NSETS];
        var done = 0;
        var planned = 0;
        var vol = 0;
        for (var i = 0; i < n; i++) {
            if (!isMain(i)) {
                continue;
            }
            planned++;
            if (stStatus(i) == ST_DONE) {
                done++;
                var ex = slotByte(setByte(i, SE_SLOT), SR_EX);
                var kg = setWord(i, SE_VKG);
                if (Catalog.usesWeight(ex) && !Catalog.isAssisted(ex) && kg != KG_UNSET) {
                    vol += kg * setWord(i, SE_VREPS);
                }
            }
        }
        sumDone = done;
        sumPlanned = planned;
        sumVolKg = vol / 10;
        var st = readU32(session, H_START);
        sumMin = (nowEp >= st && st >= RTC_MIN_EPOCH) ? (nowEp - st) / 60 : 0;
        sumRoutine = session[H_ROUTINE];
    }

    function discard() as Number {
        initEmpty();
        _resetView();
        _emit(EV_LEAVE);
        return CM_PHASE | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
    }

    // ---- 재개 (부팅 시 1회, 채택된 버퍼 기준) -----------------------------------------
    function restore() as Number {
        var session = buf;
        _resetView();
        restUnknown = false;
        if (session[H_KIND] == SK_EMPTY) {
            return CM_PHASE;
        }
        var p = session[H_PHASE];
        if (p == PH_ALL_DONE || p == PH_FINISHING) {
            _captureSummary();
        }
        if (p == PH_FINISHING) {
            return CM_PHASE;   // 커밋 파이프라인 재시도
        }
        if (p == PH_PREPARING) {
            initEmpty();   // 준비 중 중단: 기록 0, 폐기
            return CM_PHASE | CM_PERSIST;
        }
        var lm = readU32(session, H_LASTMUT);
        var delta = nowEp - lm;
        gatePending = (nowEp < RTC_MIN_EPOCH) || (delta < 0) || (delta >= RESUME_GATE_SEC);
        if (isRest(p)) {
            // 꺼진 동안 지난 deadline 은 진동 없이 OVERTIME/SLEEP 로 복원. RTC 무효면 SLEEP.
            var epoch = readU32(session, H_DUE);
            var rem = clampInt(epoch - nowEp, -100000, 1276) * 1000
                + readU16(session, H_DUESUB) - nowSubMs;
            restUnknown = nowEp < RTC_MIN_EPOCH || epoch < RTC_MIN_EPOCH;
            dueMs = nowMs + (restUnknown ? -OVERTIME_SLEEP_MS : rem);
            rem = dueMs - nowMs;
            session[H_PHASE] = rem > 0 ? PH_REST_RUNNING
                : (-rem >= OVERTIME_SLEEP_MS ? PH_REST_OVERTIME_SLEEP : PH_REST_OVERTIME);
        } else if (p == PH_TIMED_RUNNING || p == PH_TIMED_PAUSED) {
            session[H_PHASE] = PH_TIMED_PAUSED;   // 꺼진 시간은 버틴 시간이 아니다
            tTargetMs = DualAnchor.repsOf(DualAnchor.derive(session[H_CURSET], false)) * 1000;
        }
        if (hasSflag(SFL_UNDO)) {
            var age = nowEp - readU32(session, H_LASTDONE_EP);
            if (nowEp >= RTC_MIN_EPOCH && age >= 0 && age <= UNDO_BOOST_MS / 1000) {
                lastCompletedAtMs = nowMs - age * 1000;
                hasCompletedAt = true;
            }
        }
        return CM_PHASE;
    }

    function _resetView() as Void {
        finishedView = false;
        routineCandidate = null;
        gatePending = false;
        hasCompletedAt = false;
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
        var p = buf[H_PHASE];
        if (isRest(p)) {
            _writeDue();
        } else if (p == PH_TIMED_RUNNING) {
            var el = clampInt(timedElapsedMs(), 0, tTargetMs);
            _saveTimed(el, tTargetMs - el, p);
        }
    }

    var routineCandidate as ByteArray? = null;
    const EDIT_CHANGED = CM_PHASE | CM_CURSOR | CM_ORDER | CM_DRAFT | CM_TIMERS | CM_PERSIST | CM_USER;

    function _appendMain(s as Number, n as Number) as Void {
        var base = slotEnd(s);
        var prev = lastMain(s);
        var kg = prev != NO_IDX ? setWord(prev, SE_PKG) : (Catalog.usesWeight(slotByte(s, SR_EX)) ? KG_UNSET : 0);
        var reps = prev != NO_IDX ? setWord(prev, SE_PREPS) : slotWord(s, SR_MIN);
        for (var i = 0; i < n; i++) { insertSet(s, base + i, KIND_MAIN, kg, reps); }
    }

    function editExercise(ex as Number, swap as Boolean, history as ByteArray?) as Number {
        var header = buf;
        var p = phase();
        var old = header[H_CURSLOT];
        var dst = slotOf(ex);
        var n = 1;
        var removed = 0;
        var reuse = false;
        var first = 0;
        var end = 0;
        if (swap) {
            if (dst == old || target() == NO_IDX) { return CM_CONSUMED; }
            first = slotByte(old, SR_FIRST);
            end = slotEnd(old);
            n = 0;
            for (var i = first; i < end; i++) {
                if (stStatus(i) == ST_PENDING) {
                    removed++;
                    if (isMain(i)) { n++; }
                }
            }
            reuse = removed == end - first;
        }
        if (!Catalog.exists(ex) || n < 1 || header[H_NSETS] - removed + n > MAX_SETS
            || (dst >= 0 ? countMain(dst, -1) + n > MAX_MAIN_PER_SLOT : !reuse && header[H_NSLOTS] == MAX_SLOTS)) {
            return CM_CONSUMED;
        }
        // Preserve completed sets, their indices within each kind, and the rest owner.
        if (swap) {
            for (var j = end - 1; j >= first; j--) {
                if (stStatus(j) == ST_PENDING) { eraseUnrecorded(j, old); }
            }
            if (reuse && dst >= 0) {
                eraseSlot(old);
                dst = slotOf(ex);
            }
        }
        if (dst >= 0) {
            _appendMain(dst, n);
            var flags = _so(dst) + SR_FLAGS;
            header[flags] &= ~SLF_EXCLUDED;
        } else {
            dst = Catalog.configure(reuse ? old : -1, ex, -1, -1);
            Catalog.addWarmup(dst, ex, header[H_NSETS] + n);
            Catalog.fill(dst, n, KG_UNSET, history);
        }
        if (swap) {
            if (!reuse) {
                // Place the substitute immediately after the retained, completed slot.
                for (var k = 0; k + 1 < header[H_NSLOTS]; k++) {
                    if (header[ORDER_OFF + k] == old) { moveBefore(dst, header[ORDER_OFF + k + 1]); break; }
                }
            }
        }
        return _edited(firstPendingOf(dst), p, swap || p == PH_ALL_DONE);
    }

    function editCount(dir as Number) as Number {
        var session = buf;
        var s = session[H_CURSLOT];
        var p = phase();
        var retarget = p == PH_ALL_DONE;
        if (dir > 0) {
            if (session[H_NSETS] >= MAX_SETS || countMain(s, -1) >= MAX_MAIN_PER_SLOT) { return CM_CONSUMED; }
            _appendMain(s, 1);
        } else {
            var f = slotByte(s, SR_FIRST);
            var i = lastMain(s);
            var n = slotByte(s, SR_NSETS);
            if (i == NO_IDX || stStatus(i) == ST_DONE) { return CM_CONSUMED; }
            var removeWarmup = n == 2 && countMain(s, -1) == 1
                && stStatus(i == f ? f + 1 : f) == ST_PENDING;
            if (session[H_NSLOTS] == 1 && (n == 1 || removeWarmup)) { return -1; }
            retarget = retarget || i == target() || removeWarmup;
            eraseUnrecorded(i, s);
            if (removeWarmup) { eraseUnrecorded(f, s); }
            if (slotByte(s, SR_NSETS) == 0) { eraseSlot(s); }
        }
        return _edited(nextTarget(), p, retarget) | (retarget ? CM_UI : 0);
    }

    // 편집 공통 마무리: (retarget 이면) 대상 i 선택 — 휴식 중엔 휴식 유지, 아니면 준비 화면.
    function _edited(i as Number, p as Number, retarget as Boolean) as Number {
        if (retarget) {
            if (i != NO_IDX && isRest(p)) {
                selectSet(i);
            } else {
                _toPrep(i);
            }
        }
        setSflag(SFL_MODIFIED | SFL_ROUTINE_EDIT, true);
        return EDIT_CHANGED;
    }

    function captureRoutine() as Void {
        var session = buf;
        if (!hasSflag(SFL_ROUTINE_EDIT) || routineCandidate != null) { return; }
        var n = session[H_NSLOTS];
        var row = new [2 + n * 3]b;
        row[0] = session[H_ROUTINE];
        var count = 0;
        for (var i = 0; i < n; i++) {
            var s = session[ORDER_OFF + i];
            var excluded = (session[_so(s) + SR_FLAGS] & SLF_EXCLUDED) != 0;
            var main = countMain(s, excluded ? ST_DONE : -1);
            if (main > 0) {
                var o = 2 + count * 3;
                row[o] = slotByte(s, SR_EX);
                row[o + 1] = main;
                row[o + 2] = slRestSec(s) / 5;
                count++;
            }
        }
        row[1] = count;
        if (count > 0) { routineCandidate = count == n ? row : row.slice(0, 2 + count * 3); }
    }
}
