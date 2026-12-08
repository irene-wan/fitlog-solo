// Evaluate the newest two L2 records without allocating a plan or copying history.
// Low byte is the reason; upper bits carry the chosen set or next weight.
import Toybox.Lang;

module Progression {
    const PROG_CONDITIONAL_1X = 0;
    const PROG_STRICT_2X = 1;
    const PROG_OFF = 2;
    const REPS = 1;
    const WEIGHT = 2;
    const MISSED = 3;
    const MIXED = 4;
    const CONFIG = 5;
    const TIMED = 7;
    const CONFIRM = 8;
    const BODYWEIGHT = 9;
    const JUMP = 10;
    const STEP = 11;
    const HOLD = 12;

    function _same(h as ByteArray, o as Number, cfg as Number, count as Number,
        lo as Number, hi as Number, rest as Number) as Boolean {
        return (h[o + 4] & 3) == cfg && h[o + 5] == count
            && h[o + 14] == count && readU16(h, o + 6) == lo
            && readU16(h, o + 8) == hi && readU16(h, o + 10) == rest
            && HistoryCodec.l2DoneCount(h, o) == count;
    }

    function decide(h as ByteArray, ex as Number, count as Number,
        lo as Number, hi as Number, rest as Number, strategy as Number) as Number {
        var catalog = Catalog;
        var codec = HistoryCodec;
        var cfg = HistoryCodec.exerciseFlags(ex);
        if (!_same(h, 2, cfg, count, lo, hi, rest)) { return CONFIG; }
        var first = codec.l2SetOff(2, 0);
        var kg = readU16(h, first);
        var lowest = hi;
        var index = -1;
        var mixed = false;
        for (var i = 0; i < count; i++) {
            var at = first + i * HistoryCodec.L2_SET;
            var reps = readU16(h, at + 2);
            if (reps < lo || reps < readU16(h, at + 4)
                || (h[at + 6] & HistoryCodec.L2_LOW_RIR) != 0) { return MISSED; }
            if (reps < lowest) { lowest = reps; index = i; }
            mixed = mixed || readU16(h, at) != kg;
        }
        if (cfg == 1) { return TIMED; }
        if (mixed) { return MIXED; }
        if (strategy == PROG_OFF) { return HOLD; }
        if (index >= 0) { return REPS | (index << 8); }
        if (kg == 0 && cfg != 2) { return BODYWEIGHT; }
        var step = catalog.stepX10(ex);
        if (step != readU16(h, 2 + HistoryCodec.R_STEP)) { return STEP; }
        var next = WeightModel.offset(ex, kg, cfg == 2 ? -1 : 1);
        var delta = cfg == 2 ? kg - next : next - kg;
        var effective = cfg == 2 ? ProfileStore.bodyX10() - kg : kg;
        var jump = delta * 100;
        if (kg == KG_UNSET || jump <= 0 || jump > effective * 10 || next > catalog.maxKg(ex)) { return JUMP; }
        if (catalog.tableId(ex) == NO_IDX && delta != step) { return STEP; }
        if (strategy == PROG_STRICT_2X || jump > effective * 5) {
            var prev = 2 + codec.l2RecLen(h, 2);
            if (codec.l2Count(h) < 2 || !_same(h, prev, cfg, count, lo, hi, rest)) { return CONFIRM; }
            if (readU16(h, prev + HistoryCodec.R_STEP) != step) { return STEP; }
            for (var j = 0; j < count; j++) {
                var prior = codec.l2SetOff(prev, j);
                var amount = readU16(h, prior + 2);
                if (readU16(h, prior) != kg || amount < hi || amount < readU16(h, prior + 4)
                    || (h[prior + 6] & HistoryCodec.L2_LOW_RIR) != 0) { return CONFIRM; }
            }
        }
        return WEIGHT | (next << 8);
    }
}
