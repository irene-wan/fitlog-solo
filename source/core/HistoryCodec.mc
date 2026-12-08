// core/HistoryCodec.mc — L2 상세(종목별 최근 3회) · L1 인덱스(종목당 9B) 코덱 (docs/10 §1-2.4).
//
// L2 : [schema u8=1][n u8 ≤ 3] + 회차마다
//      15B 헤더 (sessionUid u32, cfgFlags u8, plannedMain u8, minReps u16, maxReps u16, restSec u16, stepX10 u16, nSets u8)
//      + 세트마다 7B (kgX10 u16, actual u16, plan u16, status u8: 1 완료 / 2 생략). 최신 회차가 앞.
// L1 : [schema u8=1][n u8][seedRev u16] + 카탈로그 dense 순서의 9B 항목
//      (lastDay u16: 0xFFFF 날짜미상, topKgX10 u16, topReps u16, nMain u8, streak u8, flags u8)
import Toybox.Lang;

module HistoryCodec {
    const L2_SCHEMA = 1;
    const L2_MAX_REC = 3;
    const L2_HDR = 15;
    const L2_SET = 7;
    const L2_MAX_SETS = 20;
    const R_UID = 0;
    const R_CFG = 4;
    const R_PLANNED = 5;
    const R_MIN = 6;
    const R_MAX = 8;
    const R_REST = 10;
    const R_STEP = 12;
    const R_NSETS = 14;
    const CFG_UNIT_SEC = 0x01;
    const CFG_ASSISTED = 0x02;
    const CFG_SEED = 0x04;
    const L2_DONE = 1;
    const L2_SKIPPED = 2;
    const L2_LOW_RIR = 4;  // Explicitly confirmed RIR below two; absent in Phase 1 records.

    const L1_SCHEMA = 1;
    const L1_HDR = 4;
    const L1_ENT = 9;
    const E_DAY = 0;
    const E_TOPKG = 2;
    const E_TOPREPS = 4;
    const E_NMAIN = 6;
    const E_STREAK = 7;
    const E_FLAGS = 8;
    const LF_HAS = 0x01;
    const LF_ALL_SKIPPED = 0x02;
    const LF_UNIT_SEC = 0x04;
    const LF_ASSISTED = 0x08;
    const LF_MIXED = 0x10;
    const DAY_UNKNOWN = 0xFFFF;

    // ---- L2 ----------------------------------------------------------------------------
    function l2Valid(v as Object?) as Boolean {
        if (!(v instanceof Lang.ByteArray)) {
            return false;
        }
        var b = v as ByteArray;
        var sz = b.size();
        if (sz < 2 || b[0] != L2_SCHEMA) {
            return false;
        }
        var n = b[1];
        if (n > L2_MAX_REC) {
            return false;
        }
        var o = 2;
        for (var r = 0; r < n; r++) {
            if (o + L2_HDR > sz) {
                return false;
            }
            var ns = b[o + R_NSETS];
            var sec = (b[o + R_CFG] & CFG_UNIT_SEC) != 0;
            var lim = sec ? SEC_MAX : REPS_MAX;
            if (ns < 1 || ns > L2_MAX_SETS || o + L2_HDR + ns * L2_SET > sz) {
                return false;
            }
            for (var k = 0; k < ns; k++) {
                var so = o + L2_HDR + k * L2_SET;
                var st = b[so + 6];
                if ((st != L2_DONE && st != L2_SKIPPED && st != (L2_DONE | L2_LOW_RIR)) || readU16(b, so + 2) > lim || readU16(b, so + 4) > lim) {
                    return false;
                }
            }
            o += L2_HDR + ns * L2_SET;
        }
        return o == sz;
    }

    function l2Count(b as ByteArray) as Number {
        return b[1];
    }

    // Record length in an already validated L2 image.
    function l2RecLen(b as ByteArray, o as Number) as Number {
        return L2_HDR + b[o + R_NSETS] * L2_SET;
    }

    function l2Uid(b as ByteArray, o as Number) as Number {
        return readU32(b, o + R_UID);
    }

    function l2SetOff(o as Number, k as Number) as Number {
        return o + L2_HDR + k * L2_SET;
    }

    function done(b as ByteArray, set as Number) as Boolean {
        return (b[set + 6] & 3) == L2_DONE;
    }

    function l2DoneCount(b as ByteArray, o as Number) as Number {
        var ns = b[o + R_NSETS];
        var c = 0;
        for (var k = 0; k < ns; k++) {
            if (done(b, l2SetOff(o, k))) {
                c++;
            }
        }
        return c;
    }

    // Take only the planned main sets; write their record directly into the L2 image.
    function upsert(old as ByteArray?, s as Number, uid as Number) as ByteArray? {
        var bytes = Bytes;
        var store = SessionStore;
        var ns = store.mainCount(s);
        if (ns == 0) { return null; }
        var first = store.slFirst(s);
        var end = store.slotEnd(s);
        var ex = store.slEx(s);
        var head = 2;
        var w = l2SetOff(head, ns);
        var offsets = 0;
        var kept = 1;
        var size = w;
        // Preloader.history supplies an already validated image.
        if (old != null) {
            for (var o = head; o < old.size() && kept < L2_MAX_REC;) {
                var len = l2RecLen(old, o);
                if (l2Uid(old, o) != uid) {
                    // Two offsets fit in one Number, newest in the low word.
                    offsets |= o << ((kept - 1) * 16);
                    size += len;
                    kept++;
                }
                o += len;
            }
        }
        var r = new [size]b;
        r[0] = L2_SCHEMA;
        r[1] = kept;
        if (old != null) {
            while (offsets != 0) {
                var at = offsets & 0xFFFF;
                var len = l2RecLen(old, at);
                bytes.copy(old, at, r, w, len);
                w += len;
                offsets >>= 16;
            }
        }
        var cfg = exerciseFlags(ex);
        writeU32(r, head + R_UID, uid);
        r[head + R_CFG] = cfg;
        r[head + R_PLANNED] = ns;
        writeU16(r, head + R_MIN, store.slMin(s));
        writeU16(r, head + R_MAX, store.slMax(s));
        writeU16(r, head + R_REST, store.slRestSec(s));
        writeU16(r, head + R_STEP, Catalog.stepX10(ex));
        r[head + R_NSETS] = ns;
        var so = head + L2_HDR;
        var b = SessionStore.buf;
        for (var j = first; j < end; j++) {
            if (!store.isMain(j)) { continue; }
            var done = store.stStatus(j) == ST_DONE;
            var set = SessionStore.SET_OFF + j * SessionStore.SET_REC;
            bytes.copy(b, set + (done ? SessionStore.SE_VKG : SessionStore.SE_PKG), r, so, done ? 4 : 2);
            bytes.copy(b, set + SessionStore.SE_PREPS, r, so + 4, 2);
            r[so + 6] = done ? L2_DONE : L2_SKIPPED;
            so += L2_SET;
        }
        return r;
    }

    function exerciseFlags(ex as Number) as Number {
        return Catalog.isTimed(ex) ? CFG_UNIT_SEC : (Catalog.isAssisted(ex) ? CFG_ASSISTED : 0);
    }

    // ---- L1 ----------------------------------------------------------------------------
    function l1Empty(seedRev as Number) as ByteArray {
        var n = Catalog.count();
        var b = new [L1_HDR + n * L1_ENT]b;
        b[0] = L1_SCHEMA;
        b[1] = n;
        writeU16(b, 2, seedRev);
        for (var i = 0; i < n; i++) {
            writeU16(b, L1_HDR + i * L1_ENT + E_DAY, DAY_UNKNOWN);
        }
        return b;
    }

    function l1Valid(v as Object?) as Boolean {
        if (!(v instanceof Lang.ByteArray)) {
            return false;
        }
        var b = v as ByteArray;
        return b.size() == L1_HDR + Catalog.count() * L1_ENT
            && b[0] == L1_SCHEMA && b[1] == Catalog.count()
            && readU16(b, 2) == SeedMeta.SEED_REV;
    }

    function l1Find(b as ByteArray, ex as Number) as Number {
        var d = Catalog.dense(ex);
        return d < b[1] ? L1_HDR + d * L1_ENT : -1;
    }

    function dayOf(uid as Number) as Number {
        if (uid < RTC_MIN_EPOCH) {
            return DAY_UNKNOWN;   // 시드·RTC 무효 회차는 날짜 미상
        }
        var d = (uid - DAY0_EPOCH) / 86400;
        return (d >= DAY_UNKNOWN) ? (DAY_UNKNOWN - 1) : d;
    }

    // L2(최신 우선)로부터 L1 항목 9B 를 결정론적으로 계산해 b[o+1..o+9] 에 쓴다.
    function _fillEntry(b as ByteArray, o as Number, l2 as ByteArray) as Void {

        var n = l2Count(l2);
        var flags = 0;
        var topKg = 0;
        var topReps = 0;
        var nMain = 0;
        var day = DAY_UNKNOWN;
        var streak = 0;
        if (n > 0) {
            var r0 = 2;
            var cfg0 = l2[r0 + R_CFG];
            day = (cfg0 & CFG_SEED) != 0 ? DAY_UNKNOWN : dayOf(l2Uid(l2, r0));
            if ((cfg0 & CFG_UNIT_SEC) != 0) {
                flags |= LF_UNIT_SEC;
            }
            if ((cfg0 & CFG_ASSISTED) != 0) {
                flags |= LF_ASSISTED;
            }
            var ns = l2[r0 + R_NSETS];
            for (var k = 0; k < ns; k++) {
                var so = l2SetOff(r0, k);
                if (!done(l2, so)) {
                    continue;
                }
                nMain++;
                var kg = readU16(l2, so);
                var reps = readU16(l2, so + 2);
                var better = (nMain == 1) || (kg != KG_UNSET && (topKg == KG_UNSET || ((cfg0 & CFG_ASSISTED) != 0 ? kg < topKg : kg > topKg))) || (kg == topKg && reps > topReps);
                if (better) {
                    topKg = kg;
                    topReps = reps;
                }
            }
            flags |= (nMain > 0) ? LF_HAS : LF_ALL_SKIPPED;
            var ro = r0;
            for (var r = 0; r < n; r++, ro += l2RecLen(l2, ro)) {
                if (((l2[ro + R_CFG] ^ cfg0) & CFG_UNIT_SEC) != 0) {
                    flags |= LF_MIXED;
                }
                if (streak == r && l2DoneCount(l2, ro) > 0) {
                    streak++;
                }
            }
        }
        writeU16(b, o + E_DAY, day);
        writeU16(b, o + E_TOPKG, topKg);
        writeU16(b, o + E_TOPREPS, topReps);
        b[o + E_NMAIN] = nMain;
        b[o + E_STREAK] = streak;
        b[o + E_FLAGS] = flags;
    }

    // The working index belongs to the caller until its single-key commit.
    function l1Update(index as ByteArray, ex as Number, l2 as ByteArray) as Void {
        var o = l1Find(index, ex);
        if (o >= 0) {
            _fillEntry(index, o, l2);
        }
    }

}
