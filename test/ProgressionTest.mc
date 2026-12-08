import Toybox.Lang;
import Toybox.Test;

module ProgressionTest {
    function records(ex as Number, kg as Number, r1 as Number, r2 as Number, r3 as Number) as ByteArray {
        Fixture.reset();
        Fixture.start(ex, kg, 8, 3);
        var amounts = [r1, r2, r3];
        for (var i = 0; i < 3; i++) {
            SessionCore.stSetStatus(i, ST_DONE);
            SessionCore.stSetVal(i, kg, amounts[i]);
        }
        var recent = HistoryCodec.upsert(null, 0, Fixture.EPOCH);
        return HistoryCodec.upsert(recent, 0, Fixture.EPOCH + 1) as ByteArray;
    }

    (:test, :suiteD)
    function progressionRepSelection(logger as Test.Logger) as Boolean {
        var h = records(Fixture.BAR, 400, 10, 10, 9);
        var p = Catalog;
        if (p.decide(h, Fixture.BAR, 3, 8, 12, 150, 0) != (p.REPS | (2 << 8))) { return false; }
        writeU16(h, HistoryCodec.l2SetOff(2, 2) + 2, 10);
        if (p.decide(h, Fixture.BAR, 3, 8, 12, 150, 0) != p.REPS) { return false; }
        writeU16(h, HistoryCodec.l2SetOff(2, 1) + 4, 11);
        if (p.decide(h, Fixture.BAR, 3, 8, 12, 150, 0) != p.MISSED) { return false; }
        writeU16(h, HistoryCodec.l2SetOff(2, 1) + 4, 10);
        h[HistoryCodec.l2SetOff(2, 1) + 6] = HistoryCodec.L2_DONE | HistoryCodec.L2_LOW_RIR;
        return HistoryCodec.l2Valid(h) && p.decide(h, Fixture.BAR, 3, 8, 12, 150, 0) == p.MISSED;
    }

    (:test, :suiteD)
    function progressionWeightSafety(logger as Test.Logger) as Boolean {
        var p = Catalog;
        var h = records(Fixture.BAR, 500, 12, 12, 12);
        h[1] = 1;
        if (p.decide(h, Fixture.BAR, 3, 8, 12, 150, 0) != (p.WEIGHT | (525 << 8))
            || p.decide(h, Fixture.BAR, 3, 8, 12, 150, p.PROG_STRICT_2X) != p.CONFIRM
            || p.decide(h, Fixture.BAR, 3, 8, 12, 150, p.PROG_OFF) != p.HOLD) { return false; }
        h = records(Fixture.BAR, 400, 12, 12, 12);
        if (p.decide(h, Fixture.BAR, 3, 8, 12, 150, 0) != (p.WEIGHT | (425 << 8))) { return false; }
        h[1] = 1;
        if (p.decide(h, Fixture.BAR, 3, 8, 12, 150, 0) != p.CONFIRM) { return false; }
        h = records(Fixture.BAR, 200, 12, 12, 12);
        if (p.decide(h, Fixture.BAR, 3, 8, 12, 150, 0) != p.JUMP) { return false; }
        h = records(Fixture.ASSIST, 200, 12, 12, 12);
        if (p.decide(h, Fixture.ASSIST, 3, 8, 12, 150, 0) != (p.WEIGHT | (175 << 8))) { return false; }
        h = records(Fixture.BODY, 0, 12, 12, 12);
        return p.decide(h, Fixture.BODY, 3, 8, 12, 150, 0) == p.BODYWEIGHT;
    }

    (:test, :suiteD)
    function progressionConfiguration(logger as Test.Logger) as Boolean {
        var p = Catalog;
        var h = records(Fixture.BAR, 500, 12, 12, 12);
        if (p.decide(h, Fixture.BAR, 2, 8, 12, 150, 0) != p.CONFIG
            || p.decide(h, Fixture.BAR, 3, 8, 12, 145, 0) != p.CONFIG
            || p.decide(h, Fixture.ASSIST, 3, 8, 12, 150, 0) != p.CONFIG) { return false; }
        var at = HistoryCodec.l2SetOff(2, 0);
        writeU16(h, at, 525);
        if (p.decide(h, Fixture.BAR, 3, 8, 12, 150, 0) != p.MIXED) { return false; }
        writeU16(h, at, 500);
        writeU16(h, 2 + HistoryCodec.R_STEP, 50);
        if (p.decide(h, Fixture.BAR, 3, 8, 12, 150, 0) != p.STEP) { return false; }
        h = records(Fixture.BAR, 500, 12, 12, 12);
        for (var i = 0; i < 3; i++) { h[HistoryCodec.l2SetOff(2, i) + 6] = HistoryCodec.L2_SKIPPED; }
        SessionCore.beginPrep(0, Fixture.EPOCH + 2);
        if (Catalog.planItem(0, 0, h) != 0 || SessionCore.setWord(0, SessionCore.SE_PKG) != 900
            || SessionCore.stPrevKg(0) != KG_UNSET) { return false; }
        h = records(Fixture.TIMED, 0, 45, 45, 45);
        return p.decide(h, Fixture.TIMED, 3, 8, 8, 150, 0) == p.TIMED;
    }
}
