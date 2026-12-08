import Toybox.Lang;
import Toybox.Test;

module UndoInvariantTest {
    (:test, :suiteA)
    function repeatedFinalUndo(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 413, 8, 1);
        SessionCore.dispatch(A_ADJ_WEIGHT, -1);   // 바벨 ±5: 413−50=363 → 2.5kg 격자 올림 = 375
        SessionCore.dispatch(A_ENTER_SET, 0);
        for (var i = 0; i < 300; i++) {
            SessionCore.evN = 0;
            SessionCore.dispatch(A_COMPLETE_SET, 0);
            if (SessionStore.seq() != 1 || SessionStore.stSeq(0) != 1 || SessionCore.phase() != PH_ALL_DONE) { return false; }
            SessionCore.dispatch(A_UNDO_LAST, 0);
            if (SessionStore.seq() != 0 || SessionStore.stSeq(0) != 0 || DualAnchor.kgOf(SessionCore.draft()) != 375) {
                return false;
            }
        }
        return SessionStore.stPKg(0) == 413 && SessionStore.stUid(0) == 1;
    }

    (:test, :suiteA)
    function randomizedInvariants(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var seed = 17;
        for (var round = 0; round < 5; round++) {
            Fixture.start(Fixture.BAR, 413, 8, 8);
            SessionCore.dispatch(A_INSERT_SET, KIND_WARMUP);
            if (SessionStore.stPKg(0) != 200 || SessionStore.stPReps(0) != 12) { return false; }
            for (var i = 0; i < 100; i++) {
                SessionCore.evN = 0;
                Fixture.at(i * 2500);
                seed = (seed * 25173 + 13849) & 0xFFFF;
                var action = seed % 11;
                var p = SessionCore.phase();
                var before = Bytes.clone(SessionStore.buf);
                if (p == PH_IN_SET) {
                    if (action < 4) { SessionCore.dispatch(A_ADJ_WEIGHT, (action & 1) == 0 ? 1 : -1); }
                    else if (action < 7) { SessionCore.dispatch(A_ADJ_REPS, action == 4 ? -1 : 1); }
                    else if (action == 10) { SessionCore.dispatch(A_RESET_DRAFT, 0); }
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

    (:suiteA)
    function _check(before as ByteArray) as Boolean {
        // I1 plans immutable; I2 explicit drafts protected; I3 anchor newest completed main;
        // I4 derivation deterministic; I5 Undo compacts seq; I6 W1 never anchors.
        var anchor = NO_IDX;
        var latest = 0;
        var seq = 0;
        for (var j = 0; j < SessionStore.nSets(); j++) {
            if (SessionStore.isMain(j) && (SessionStore.stPKg(j) != 413 || SessionStore.stPReps(j) != 8)) { return false; }
            var d = DualAnchor.derive(j);
            if (d != DualAnchor.derive(j)) { return false; }
            var f = SessionStore.stFlags(j);
            if ((f & SF_MANUAL_KG) != 0 && DualAnchor.kgOf(d) != SessionStore.stVKg(j)) { return false; }
            if ((f & SF_MANUAL_REPS) != 0 && DualAnchor.repsOf(d) != SessionStore.stVReps(j)) { return false; }
            if (SessionStore.stStatus(j) == ST_DONE) {
                var offset = SessionStore._eo(j);
                if ((Bytes.u8(before, offset + SessionStore.SE_FLAGS) & SET_ST_MASK) == ST_DONE
                    && (Bytes.u16(before, offset + SessionStore.SE_VKG) != SessionStore.stVKg(j)
                        || Bytes.u16(before, offset + SessionStore.SE_VREPS) != SessionStore.stVReps(j))) {
                    return false;
                }
                seq++;
                if (SessionStore.isMain(j) && SessionStore.stSeq(j) > latest) {
                    anchor = j;
                    latest = SessionStore.stSeq(j);
                }
            } else if (SessionStore.stSeq(j) != 0) {
                return false;
            }
        }
        for (var q = 1; q <= seq; q++) {
            if (SessionStore.setWithSeq(q) == NO_IDX) { return false; }
        }
        return SessionStore.slLastDone(0) == anchor && SessionStore.seq() == seq;
    }
}
