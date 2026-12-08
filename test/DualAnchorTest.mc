import Toybox.Lang;
import Toybox.Test;

module DualAnchorTest {
    // Columns: exercise, anchor plan kg, anchor actual kg/reps, next plan kg/reps,
    // manual kg/reps (-1 means unset), next kind, expected kg, reps by strategy, dual hint.
    // v2.4: 수동 중량 변경 = Epley(1~18회, DUAL·CONSERVATIVE). 행 11 = 오늘 미달 앵커 70×4→65 = 7회,
    // 행 21 = 보조 중량 이상치 → 계획 앵커 (체중 63 − 40 = 23)×10 → (63 − 42.5 = 20.5) = 15회.
    (:test, :suiteC)
    function decisionTable(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var rows = [
            [0,700,700,8,700,8,-1,-1,0,700,8,8,8,0],
            [0,700,700,6,700,8,-1,-1,0,700,6,6,8,1],
            [0,700,700,10,700,8,-1,-1,0,700,9,8,8,0],
            [0,700,700,9,700,8,-1,-1,0,700,8,8,8,0],
            [0,700,725,8,700,8,-1,-1,0,725,8,8,8,0],
            [0,700,675,8,700,8,-1,-1,0,675,8,8,8,0],
            [254,130,130,10,150,10,-1,-1,0,150,10,10,10,0],
            [254,130,150,10,150,10,-1,-1,0,170,10,10,10,0],
            [0,700,675,2,700,8,-1,-1,0,700,8,8,8,1],
            [0,700,700,4,700,8,-1,-1,0,700,4,4,8,1],
            [0,700,700,4,700,10,650,-1,0,650,7,7,10,0],
            [4,400,400,4,400,8,-1,-1,0,400,4,4,8,2],
            [0,700,700,6,700,8,-1,10,0,700,10,10,10,0],
            [5,0,0,45,0,60,-1,-1,0,0,60,60,60,0],
            [0,700,675,6,400,10,-1,-1,1,400,10,10,10,0],
            [0,700,700,12,700,8,-1,-1,0,700,11,8,8,0],
            [0,700,725,6,700,8,-1,-1,0,725,6,6,8,1],
            [0,413,400,8,413,8,-1,-1,0,400,8,8,8,0],
            [0,400,413,8,400,8,-1,-1,0,413,8,8,8,0],
            [0,700,675,6,400,10,-1,-1,2,400,10,10,10,0],
            [4,400,400,2,400,10,425,-1,0,425,15,15,10,0]
        ];
        for (var i = 0; i < rows.size(); i++) {
            var v = rows[i];
            SessionCore.beginSession(0, SeedMeta.SEED_REV, Fixture.EPOCH, Fixture.EPOCH);
            var s = SessionCore.addSlot(v[0], 8, 12, 30, 0, 0);
            SessionCore.appendSet(s, KIND_MAIN, v[1], 8);
            SessionCore.appendSet(s, v[8], v[4], v[5]);
            SessionCore.stSetStatus(0, ST_DONE);
            SessionCore.buf[SessionCore.setOffset(0) + SessionCore.SE_SEQ] = 1;
            SessionCore.stSetVal(0, v[2], v[3]);
            SessionCore.recomputeLastDone(s);
            var flags = SessionCore.setByte(1, SessionCore.SE_FLAGS);
            if (v[6] >= 0) {
                SessionCore.stSetVKg(1, v[6]);
                flags |= SF_MANUAL_KG;
            }
            if (v[7] >= 0) {
                SessionCore.stSetVReps(1, v[7]);
                flags |= SF_MANUAL_REPS;
            }
            SessionCore.buf[SessionCore.setOffset(1) + SessionCore.SE_FLAGS] = flags;
            for (var mode = ANCHOR_DUAL; mode <= ANCHOR_OFF; mode++) {
                DualAnchor.mode = mode;
                var d = DualAnchor.derive(1, false);
                var epl = (i == 10 || i == 20) && mode != ANCHOR_OFF;
                if (DualAnchor.kgOf(d) != v[9] || DualAnchor.repsOf(d) != v[10 + mode]
                    || DualAnchor.hintOf(d) != (mode == ANCHOR_DUAL ? v[13] : 0) || DualAnchor.isEpley(d) != epl) {
                    logger.debug("Decision vector " + (i + 1) + " strategy " + mode + " draft " + d);
                    DualAnchor.mode = ANCHOR_DUAL;
                    return false;
                }
            }
        }
        DualAnchor.mode = ANCHOR_DUAL;
        var max = DualAnchor.pack(KG_UNSET, 3600, 3) | DualAnchor.EPLEY_BIT;
        return max > 0 && DualAnchor.isEpley(max) && DualAnchor.hintOf(max) == 3
            && DualAnchor.repsOf(max) == 3600 && DualAnchor.kgOf(max) == KG_UNSET;
    }

    // Epley 정수 벡터 (docs/07 §2-2) + 신선/미달 앵커 전환 + SCR_PREP 1세트 즉시 환산.
    (:test, :suiteA)
    function epleyVectorsAndAnchor(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var B = Fixture.BAR;
        if (DualAnchor.epley(B, 400, 10, 450) != 6 || DualAnchor.epley(B, 400, 10, 100) != 18
            || DualAnchor.epley(B, 400, 6, 350) != 11 || DualAnchor.epley(B, 400, 1, 800) != 1
            || DualAnchor.epley(B, 400, 10, 400) != 10 || DualAnchor.epley(B, 0, 10, 400) != 0
            || DualAnchor.epley(B, 400, 0, 400) != 0 || DualAnchor.epley(Fixture.ASSIST, 700, 10, 400) != 0) {
            return false;
        }
        Fixture.start(B, 400, 10, 3);
        Fixture.prev(0, 400, 10);
        var r = DualAnchor.ref(0);
        if (DualAnchor.hintOf(r) != DualAnchor.REF_PREV || DualAnchor.kgOf(r) != 400 || DualAnchor.repsOf(r) != 10) {
            return false;
        }
        // ① PREP: 40×10 → 45kg 즉시 6회 (노랑), 다시 40kg 이면 계획 10회 (초록)
        SessionCore.dispatch(A_ADJ_WEIGHT, 1);   // 바벨 기본 ±5
        var d = SessionCore.draft();
        if (DualAnchor.kgOf(d) != 450 || DualAnchor.repsOf(d) != 6 || !DualAnchor.isEpley(d)) { return false; }
        SessionCore.dispatch(A_ADJ_WEIGHT, -1);
        d = SessionCore.draft();
        if (DualAnchor.kgOf(d) != 400 || DualAnchor.repsOf(d) != 10 || DualAnchor.isEpley(d)) { return false; }
        // 1세트 40×6 미달 → 다음 세트 「직전 6회 · 감량 권장」 → 35kg 로 내리면 오늘 앵커 기준 11회
        SessionCore.dispatch(A_ENTER_SET, 0);
        SessionCore.dispatch(A_ADJ_REPS, -4);
        SessionCore.dispatch(A_COMPLETE_SET, 0);
        d = SessionCore.draft();
        r = DualAnchor.ref(1);
        if (DualAnchor.repsOf(d) != 6 || DualAnchor.hintOf(d) != HINT_LESS_WEIGHT
            || DualAnchor.hintOf(r) != DualAnchor.REF_TODAY || DualAnchor.repsOf(r) != 6) { return false; }
        SessionCore.dispatch(A_ADJ_WEIGHT, -1);
        d = SessionCore.draft();
        if (DualAnchor.kgOf(d) != 350 || DualAnchor.repsOf(d) != 11 || !DualAnchor.isEpley(d)
            || DualAnchor.hintOf(d) != HINT_NONE || DualAnchor.kgOf(DualAnchor.derive(2, false)) != 400) { return false; }
        // 덤벨로우 직전 13×12 · 15×12 · 15×12 → 1세트 13kg ±1 = 14kg (17.5 없음), 같은 세트 13×12 기준 9회
        Fixture.reset();
        Fixture.start(Fixture.DB, 130, 12, 3);
        for (var i = 0; i < 3; i++) {
            SessionCore.stSetPrevKg(i, i == 0 ? 130 : 150);
            SessionCore.stSetPrevReps(i, 12);
        }
        SessionCore.dispatch(A_ADJ_WEIGHT, 1);
        d = SessionCore.draft();
        return DualAnchor.kgOf(d) == 140 && DualAnchor.repsOf(d) == 9 && DualAnchor.isEpley(d);
    }

    // W1 현실 처방 · 본세트 격리 · 웜업 휴식 60초 고정 · PIN_WARMUP · L1/L2 제외.
    (:test, :suiteE)
    function warmupAndHistoryIsolation(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        if (!SessionCore.canWarmup() || SessionCore.warmupFor(0) != 450 + (10 << 16)) { return false; }
        SessionCore.dispatch(A_INSERT_SET, KIND_WARMUP);
        if (SessionCore.setWord(0, SessionCore.SE_PKG) != 450 || SessionCore.setWord(0, SessionCore.SE_PREPS) != 10 || SessionCore.setWord(1, SessionCore.SE_PKG) != 900
            || SessionCore.mainNo(1) != 1 || SessionCore.phase() != PH_PREP || !SessionCore.targetIsWarmup()
            || SessionCore.canWarmup()) { return false; }
        SessionCore.dispatch(A_ADJ_WEIGHT, 1);   // 웜업 무게 수정 → 본세트 전파 금지
        if (DualAnchor.kgOf(SessionCore.draft()) != 500 || DualAnchor.kgOf(DualAnchor.derive(1, false)) != 900
            || DualAnchor.repsOf(SessionCore.draft()) != 10) { return false; }
        if ((SessionCore.dispatch(A_PIN_WARMUP, 0) & CM_PROFILE) == 0 || ProfileStore.warmPin(Fixture.BAR) != 500 + (10 << 16)
            || SessionCore.dispatch(A_PIN_WARMUP, 0) != CM_CONSUMED) { return false; }
        Fixture.doSet();
        SessionCore.dispatch(A_REST_PIN, 120);   // 웜업 휴식은 60초 고정 (종목 기본만 변경)
        if (SessionCore.restRemainMs() != 60000 || SessionCore.slotByte(0, SessionCore.SR_LASTDONE) != NO_IDX
            || DualAnchor.kgOf(SessionCore.draft()) != 900 || SessionCore.slRestSec(0) != 120) { return false; }
        Fixture.doSet();
        var l2 = HistoryCodec.upsert(null, 0, Fixture.EPOCH) as ByteArray;
        var l1 = HistoryCodec.l1Empty(SeedMeta.SEED_REV);
        HistoryCodec.l1Update(l1, Fixture.BAR, l2);
        var o = HistoryCodec.l1Find(l1, Fixture.BAR);
        return l2.size() == 2 + 15 + 2 * 7 && readU16(l1, o + HistoryCodec.E_TOPKG) == 900
            && l1[o + HistoryCodec.E_NMAIN] == 1 && SessionCore.slotByte(0, SessionCore.SR_LASTDONE) == 1;
    }

    // 다음 세션: 고정 W1 자동 삽입 + 직전 기록(SetPrevKg/SetPrevReps) 1회 채움 + 이 웜업 취소.
    // 감사 P0/P1 (docs/11): 직전 90×10 · 100×8 혼합 중량 → 1세트 92.5kg = 같은 세트 90×10 기준 9회
    // (슬롯 마지막 100kg 혼용 시 13회). 1세트 90×10 완료 후 2세트 자동 100kg 을 90kg 으로 내리면
    // 오늘 실측 90kg 과 같아도 조정 전 자동 중량과 달라 Epley: 100×8 → 12회 (기존 8회).
    (:test, :suiteE)
    function warmupPinAndCancel(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        SessionCore.dispatch(A_ADJ_REPS, 2);
        Fixture.doSet();
        SessionCore.stSetStatus(1, ST_DONE);
        SessionCore.stSetVal(1, 1000, 8);
        var l2 = HistoryCodec.upsert(null, 0, Fixture.EPOCH) as ByteArray;
        ProfileStore.setWarmPin(Fixture.BAR, 475, 10);
        SessionCore.beginPrep(0, Fixture.EPOCH + 1);
        if (Catalog.planItem(0, 0, l2) != 0 || SessionCore.buf[SessionCore.H_NSETS] != 3 || SessionCore.stKind(0) != KIND_WARMUP
            || SessionCore.setWord(0, SessionCore.SE_PKG) != 475 || SessionCore.setWord(0, SessionCore.SE_PREPS) != 10 || SessionCore.stPrevKg(1) != 900
            || SessionCore.stPrevKg(0) != KG_UNSET || SessionCore.stPrevReps(0) != PREV_NONE || SessionCore.stPrevReps(1) != 10
            || SessionCore.stPrevKg(2) != 1000 || SessionCore.stPrevReps(2) != 8 || SessionCore.setWord(1, SessionCore.SE_PKG) != 900) { return false; }
        Fixture.ready();
        if (SessionCore.phase() != PH_PREP || SessionCore.buf[SessionCore.H_CURSET] != 0 || !SessionCore.targetIsWarmup()) { return false; }
        ViewModel.openMenu();
        if (ViewModel.menu[0] != A_PIN_WARMUP || ViewModel.menu[1] != A_CANCEL_WARMUP || ViewModel.menu[2] != ViewModel.U_COUNT || ViewModel.menu[3] != ViewModel.U_END) {
            return false;
        }
        ViewModel.depth = 0;
        SessionCore.dispatch(A_CANCEL_WARMUP, 0);
        SessionCore.seal();
        if (SessionCore.buf[SessionCore.H_NSETS] != 2 || SessionCore.buf[SessionCore.H_CURSET] != 0 || !SessionCore.isMain(0)
            || SessionCore.stPrevReps(0) != 10 || SessionCore.stPrevKg(0) != 900 || SessionCore.stPrevReps(1) != 8
            || SessionCore.stPrevKg(2) != KG_UNSET || SessionCore.stPrevReps(2) != PREV_NONE || SessionCore.phase() != PH_PREP
            || !SessionCore.hasSflag(SFL_MODIFIED) || !SessionCore.canWarmup()
            || SessionCore.validate(SessionCore.buf, 0) != SessionCore.V_OK) { return false; }
        SessionCore.dispatch(A_ADJ_WEIGHT, 1 | ARG_MIN_STEP);
        var d = SessionCore.draft();
        if (DualAnchor.kgOf(d) != 925 || DualAnchor.repsOf(d) != 9) { return false; }
        SessionCore.resetDraft();
        Fixture.doSet();
        for (var k = 0; k < 4; k++) {
            SessionCore.dispatch(A_ADJ_WEIGHT, -(1 | ARG_MIN_STEP));
        }
        d = SessionCore.draft();
        return DualAnchor.kgOf(d) == 900 && DualAnchor.repsOf(d) == 12 && DualAnchor.isEpley(d);
    }
}
