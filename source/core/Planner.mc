// Plan one exercise at a time on the cold queue and retain only its set anchors.
import Toybox.Lang;

module Planner {
    function planItem(r as Number, k as Number, l2 as ByteArray?) as Number {
        var overlay = ProfileStore.routineOffset(Catalog.routineId(r));
        var ex = Catalog.itemEx(r, k);
        var o = Catalog.findItem(r, ex);
        var b = Catalog._rt;
        var n = overlay < 0 ? b[o + 1] : ProfileStore.buf[overlay + k * 3 + 3];
        var rest = overlay < 0 ? b[o + 6] : ProfileStore.buf[overlay + k * 3 + 4];
        if (SessionStore.nSets() + n > MAX_SETS) { return -1; }
        var s = configure(-1, ex, o, rest);
        if (s < 0) { return -1; }
        var w = ProfileStore.warmPin(ex);
        if (w != 0 && Catalog.usesWeight(ex) && Catalog.totalMain(r) + _warmBefore() < MAX_SETS) {
            SessionStore.appendSet(s, KIND_WARMUP, w & 0xFFFF, w >> 16);
        }
        fill(s, n, o < 0 ? KG_UNSET : readU16(b, o + 7), l2);
        return s;
    }

    function _warmBefore() as Number {
        var warm = 0;
        for (var i = 0; i < SessionStore.nSets(); i++) { if (!SessionStore.isMain(i)) { warm++; } }
        return warm;
    }

    function configure(s as Number, ex as Number, item as Number, rest as Number) as Number {
        var b = item < 0 ? Catalog._cat : Catalog._rt;
        var offset = item < 0 ? Catalog._o(ex) + 10 : item + 2;
        var lo = readU16(b, offset);
        var hi = readU16(b, offset + 2);
        if (rest < 0) { rest = b[offset + 4]; }
        var pin = ProfileStore.pinRest(ex);
        if (pin > 0) { rest = pin / 5; }
        var store = SessionStore;
        if (s < 0) { return store.addSlot(ex, lo, hi, rest, BADGE_NEW, 0); }
        var at = store._so(s);
        store.p8(at + SessionStore.SR_EX, ex);
        store.p8(at + SessionStore.SR_REST5, rest);
        store.p16(at + SessionStore.SR_MIN, lo);
        store.p16(at + SessionStore.SR_MAX, hi);
        return s;
    }

    function fill(s as Number, count as Number, defaultKg as Number, l2 as ByteArray?) as Void {
        var store = SessionStore;
        var ex = store.slEx(s);
        var timed = Catalog.isTimed(ex);
        var weighted = Catalog.usesWeight(ex);
        var maxKg = Catalog.maxKg(ex);
        var lo = store.slMin(s);
        var decision = 0;
        var fallback = -1;
        var badge = BADGE_NEW;
        var delta = 0;
        if (!weighted) { defaultKg = 0; }
        var h = l2;
        if (h != null && HistoryCodec.l2Count(h) != 0
            && ((h[2 + HistoryCodec.R_CFG] & HistoryCodec.CFG_UNIT_SEC) != 0) == timed) {
            var len = h[2 + HistoryCodec.R_NSETS];
            for (var k = len - 1; k >= 0 && fallback < 0; k--) {
                var at = HistoryCodec.l2SetOff(2, k);
                if (HistoryCodec.done(h, at)) { fallback = at; }
            }
            if (fallback >= 0) {
                decision = Progression.decide(h, ex, count, lo, store.slMax(s), store.slRestSec(s),
                    ProfileStore.progression());
                badge = BADGE_HOLD;
            }
        }
        var reason = decision & 0xFF;
        var base = store.slFirst(s) + store.slN(s);
        for (var j = 0; j < count; j++) {
            var kg = defaultKg;
            var reps = lo;
            var prevKg = KG_UNSET;
            var prevReps = PREV_NONE;
            if (h != null && fallback >= 0) {
                var at2 = HistoryCodec.l2SetOff(2, j);
                var sameSet = at2 <= fallback && HistoryCodec.done(h, at2);
                var source = sameSet ? at2 : fallback;
                prevKg = readU16(h, source);
                prevReps = readU16(h, source + 2);
                if (weighted && prevKg <= maxKg) { kg = prevKg; }
                reps = timed ? maxInt(SEC_MIN, prevReps) : prevReps;
                if (reason == Progression.MISSED && !timed) {
                    reps = maxInt(lo, maxInt(reps, readU16(h, source + 4)));
                } else if (reason == Progression.WEIGHT) {
                    badge = BADGE_KG;
                    kg = decision >> 8;
                    delta = kg - prevKg;
                    reps = lo;
                } else if (reason == Progression.REPS && j == (decision >> 8)) {
                    badge = BADGE_REPS;
                    delta = 1;
                    reps++;
                }
                if (!sameSet || prevKg > maxKg) { prevKg = KG_UNSET; prevReps = PREV_NONE; }
            }
            var i = store.insertSet(s, base + j, KIND_MAIN, kg, reps);
            if (i < 0) { break; }
            store.stSetPrevKg(i, prevKg);
            store.stSetPrevReps(i, prevReps);
        }
        var os = store._so(s);
        store.p8(os + SessionStore.SR_FLAGS, badge | (fallback >= 0 ? SLF_FROM_HIST : 0));
        store.p16(os + SessionStore.SR_BADGE, delta);
    }
}
