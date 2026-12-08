// Plan one exercise at a time on the cold queue and retain only its set anchors.
import Toybox.Lang;

module Catalog {
    function planItem(r as Number, k as Number, l2 as ByteArray?) as Number {
        var item = item(r, k);
        var ex = item & 0xFF;
        // 정적 루틴 항목 오프셋 (편집된 루틴에서 빠진 종목이면 -1).
        var o = _rtOff[r] + 2;
        var end = o + _rt[o - 1] * RT_ITEM;
        while (o < end && _rt[o] != ex) { o += RT_ITEM; }
        if (o >= end) { o = -1; }
        var n = (item >> 8) & 0xFF;
        if (SessionCore.buf[SessionCore.H_NSETS] + n > MAX_SETS) { return -1; }
        var s = configure(-1, ex, o, item >> 16);
        if (s < 0) { return -1; }
        var total = 0;
        for (var i = itemCount(r) - 1; i >= 0; i--) { total += (item(r, i) >> 8) & 0xFF; }
        addWarmup(s, ex, total + SessionCore.buf[SessionCore.H_NSETS] - SessionCore.countMain(NO_IDX, -1));
        fill(s, n, o < 0 ? KG_UNSET : readU16(_rt, o + 7), l2);
        return s;
    }

    function addWarmup(s as Number, ex as Number, reserved as Number) as Void {
        var w = ProfileStore.warmPin(ex);
        if (w != 0 && reserved < MAX_SETS && usesWeight(ex)) {
            SessionCore.insertSet(s, SessionCore.slotEnd(s), KIND_WARMUP, w & 0xFFFF, w >> 16);
        }
    }

    function configure(s as Number, ex as Number, item as Number, rest as Number) as Number {
        var b = item < 0 ? _cat : _rt;
        var offset = item < 0 ? _o(ex) + 10 : item + 2;
        var lo = readU16(b, offset);
        var hi = readU16(b, offset + 2);
        if (rest < 0) { rest = b[offset + 4]; }
        var pin = ProfileStore.pinRest(ex);
        if (pin > 0) { rest = pin / 5; }
        return SessionCore.configureSlot(s, ex, lo, hi, rest);
    }

    function fill(s as Number, count as Number, defaultKg as Number, l2 as ByteArray?) as Void {
        var historyCodec = HistoryCodec;
        var store = SessionCore;
        var ex = store.slotByte(s, SessionCore.SR_EX);
        var timed = isTimed(ex);
        var weighted = usesWeight(ex);
        var maxKg = maxKg(ex);
        var lo = store.slotWord(s, SessionCore.SR_MIN);
        var decision = 0;
        var fallback = -1;
        var badge = BADGE_NEW;
        var delta = 0;
        if (!weighted) { defaultKg = 0; }
        var h = l2;
        if (h != null && historyCodec.l2Count(h) != 0
            && ((h[2 + HistoryCodec.R_CFG] & HistoryCodec.CFG_UNIT_SEC) != 0) == timed) {
            var len = h[2 + HistoryCodec.R_NSETS];
            for (var k = len - 1; k >= 0 && fallback < 0; k--) {
                var at = historyCodec.l2SetOff(2, k);
                if (historyCodec.done(h, at)) { fallback = at; }
            }
            if (fallback >= 0) {
                decision = decide(h, ex, count, lo, store.slotWord(s, SessionCore.SR_MAX), store.slRestSec(s),
                    ProfileStore.buf[ProfileStore.P_PROGRESSION]);
                badge = BADGE_HOLD;
            }
        }
        var reason = decision & 0xFF;
        var base = store.slotEnd(s);
        for (var j = 0; j < count; j++) {
            var kg = defaultKg;
            var reps = lo;
            var prevKg = KG_UNSET;
            var prevReps = PREV_NONE;
            if (h != null && fallback >= 0) {
                var at2 = historyCodec.l2SetOff(2, j);
                var sameSet = at2 <= fallback && historyCodec.done(h, at2);
                var source = sameSet ? at2 : fallback;
                prevKg = readU16(h, source);
                prevReps = readU16(h, source + 2);
                if (weighted && prevKg <= maxKg) { kg = prevKg; }
                reps = timed ? maxInt(SEC_MIN, prevReps) : prevReps;
                if (reason == MISSED && !timed) {
                    reps = maxInt(lo, maxInt(reps, readU16(h, source + 4)));
                } else if (reason == WEIGHT) {
                    badge = BADGE_KG;
                    kg = decision >> 8;
                    delta = kg - prevKg;
                    reps = lo;
                } else if (reason == REPS && j == (decision >> 8)) {
                    badge = BADGE_REPS;
                    delta = 1;
                    reps++;
                }
                if (!sameSet || prevKg > maxKg) { prevKg = KG_UNSET; prevReps = PREV_NONE; }
            }
            var i = store.insertSet(s, base + j, KIND_MAIN, kg, reps);
            if (i < 0) { break; }
            store.stSetPrevious(i, prevKg, prevReps);
        }
        var os = store._so(s);
        SessionCore.buf[os + SessionCore.SR_FLAGS] = badge | (fallback >= 0 ? SLF_FROM_HIST : 0);
        writeU16(SessionCore.buf, os + SessionCore.SR_BADGE, delta);
    }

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
        var step = stepX10(ex);
        if (step != readU16(h, 2 + HistoryCodec.R_STEP)) { return STEP; }
        _g(ex);
        var next = _offset(kg, cfg == 2 ? -1 : 1);
        var delta = cfg == 2 ? kg - next : next - kg;
        var effective = cfg == 2 ? readU16(ProfileStore.buf, ProfileStore.P_BODY) - kg : kg;
        var jump = delta * 100;
        if (kg == KG_UNSET || jump <= 0 || jump > effective * 10 || next > maxKg(ex)) { return JUMP; }
        if (fieldByte(ex, C_TABLE, NO_IDX) == NO_IDX && delta != step) { return STEP; }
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
