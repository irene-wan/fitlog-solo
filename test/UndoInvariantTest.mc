import Toybox.Lang;
import Toybox.Test;

module UndoInvariantTest {
    (:test, :suiteE)
    function repeatedFinalUndo(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 413, 8, 1);
        SessionCore.dispatch(A_ADJ_WEIGHT, -1);   // 바벨 ±5: 413−50=363 → 2.5kg 격자 올림 = 375
        SessionCore.dispatch(A_ENTER_SET, 0);
        for (var i = 0; i < 300; i++) {
            SessionCore.evN = 0;
            SessionCore.dispatch(A_COMPLETE_SET, 0);
            if (SessionCore.buf[SessionCore.H_SEQ] != 1 || SessionCore.setByte(0, SessionCore.SE_SEQ) != 1 || SessionCore.phase() != PH_ALL_DONE) { return false; }
            SessionCore.dispatch(A_UNDO_LAST, 0);
            if (SessionCore.buf[SessionCore.H_SEQ] != 0 || SessionCore.setByte(0, SessionCore.SE_SEQ) != 0 || DualAnchor.kgOf(SessionCore.draft()) != 375) {
                return false;
            }
        }
        return SessionCore.setWord(0, SessionCore.SE_PKG) == 413 && SessionCore.setByte(0, SessionCore.SE_UID) == 1;
    }

    (:test, :suiteE)
    function randomizedInvariants(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var seed = 17;
        for (var round = 0; round < 5; round++) {
            Fixture.start(Fixture.BAR, 413, 8, 8);
            SessionCore.dispatch(A_INSERT_SET, KIND_WARMUP);
            if (SessionCore.setWord(0, SessionCore.SE_PKG) != 200 || SessionCore.setWord(0, SessionCore.SE_PREPS) != 12) { return false; }
            for (var i = 0; i < 100; i++) {
                SessionCore.evN = 0;
                Fixture.at(i * 2500);
                seed = (seed * 25173 + 13849) & 0xFFFF;
                var action = seed % 11;
                var p = SessionCore.phase();
                var before = Bytes.clone(SessionCore.buf);
                if (p == PH_IN_SET) {
                    if (action < 4) { SessionCore.dispatch(A_ADJ_WEIGHT, (action & 1) == 0 ? 1 : -1); }
                    else if (action < 7) { SessionCore.dispatch(A_ADJ_REPS, action == 4 ? -1 : 1); }
                    else if (action == 10) { SessionCore.resetDraft(); }
                    else { SessionCore.dispatch(A_COMPLETE_SET, 0); }
                } else if (p == PH_ALL_DONE || action < 6) {
                    SessionCore.dispatch(A_UNDO_LAST, 0);
                } else if (action < 9) {
                    SessionCore.dispatch(A_ADJ_WEIGHT, action == 6 ? (1 | (2 << ARG_STEP_SHIFT)) : -(1 | (action & 3) << ARG_STEP_SHIFT));
                } else {
                    SessionCore.dispatch(A_ENTER_SET, 0);
                }
                if (!_check(before)) {
                    logger.debug("Invariant failed at round " + round + " step " + i);
                    return false;
                }
            }
        }
        return true;
    }

    (:suiteE)
    function _check(before as ByteArray) as Boolean {
        // I1 plans immutable; I2 explicit drafts protected; I3 anchor newest completed main;
        // I4 derivation deterministic; I5 Undo compacts seq; I6 W1 never anchors.
        var anchor = NO_IDX;
        var latest = 0;
        var seq = 0;
        for (var j = 0; j < SessionCore.buf[SessionCore.H_NSETS]; j++) {
            if (SessionCore.isMain(j) && (SessionCore.setWord(j, SessionCore.SE_PKG) != 413 || SessionCore.setWord(j, SessionCore.SE_PREPS) != 8)) { return false; }
            var d = DualAnchor.derive(j, false);
            if (d != DualAnchor.derive(j, false)) { return false; }
            var f = SessionCore.setByte(j, SessionCore.SE_FLAGS);
            if ((f & SF_MANUAL_KG) != 0 && DualAnchor.kgOf(d) != SessionCore.setWord(j, SessionCore.SE_VKG)) { return false; }
            if ((f & SF_MANUAL_REPS) != 0 && DualAnchor.repsOf(d) != SessionCore.setWord(j, SessionCore.SE_VREPS)) { return false; }
            if (SessionCore.stStatus(j) == ST_DONE) {
                var offset = SessionCore.setOffset(j);
                if ((readU8(before, offset + SessionCore.SE_FLAGS) & SET_ST_MASK) == ST_DONE
                    && (readU16(before, offset + SessionCore.SE_VKG) != SessionCore.setWord(j, SessionCore.SE_VKG)
                        || readU16(before, offset + SessionCore.SE_VREPS) != SessionCore.setWord(j, SessionCore.SE_VREPS))) {
                    return false;
                }
                seq++;
                if (SessionCore.isMain(j) && SessionCore.setByte(j, SessionCore.SE_SEQ) > latest) {
                    anchor = j;
                    latest = SessionCore.setByte(j, SessionCore.SE_SEQ);
                }
            } else if (SessionCore.setByte(j, SessionCore.SE_SEQ) != 0) {
                return false;
            }
        }
        for (var q = 1; q <= seq; q++) {
            if (SessionCore.setWithSeq(q) == NO_IDX) { return false; }
        }
        return SessionCore.slotByte(0, SessionCore.SR_LASTDONE) == anchor && SessionCore.buf[SessionCore.H_SEQ] == seq;
    }
}
