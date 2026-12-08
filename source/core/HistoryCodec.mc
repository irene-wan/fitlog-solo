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

    const L1_SCHEMA = 1;
    const L1_HDR = 4;
    const L1_ENT = 9;
    const L1_MAX = 60;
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
        if (sz < 2 || (b[0] & 0xFF) != L2_SCHEMA) {
            return false;
        }
        var n = b[1] & 0xFF;
        if (n > L2_MAX_REC) {
            return false;
        }
        var o = 2;
        for (var r = 0; r < n; r++) {
            if (o + L2_HDR > sz) {
                return false;
            }
            var ns = b[o + R_NSETS] & 0xFF;
            var sec = (b[o + R_CFG] & CFG_UNIT_SEC) != 0;
            var lim = sec ? SEC_MAX : REPS_MAX;
            if (ns < 1 || ns > L2_MAX_SETS || o + L2_HDR + ns * L2_SET > sz) {
                return false;
            }
            for (var k = 0; k < ns; k++) {
                var so = o + L2_HDR + k * L2_SET;
                var st = b[so + 6] & 0xFF;
                if ((st != L2_DONE && st != L2_SKIPPED) || Bytes.u16(b, so + 2) > lim || Bytes.u16(b, so + 4) > lim) {
                    return false;
                }
            }
            o += L2_HDR + ns * L2_SET;
        }
        return o == sz;
    }

    function l2Count(b as ByteArray) as Number {
        return b[1] & 0xFF;
    }

    // r 번째 회차(0=최신) 헤더 오프셋. l2Valid 를 통과한 버퍼만.
    function l2RecOff(b as ByteArray, r as Number) as Number {
        var o = 2;
        for (var k = 0; k < r; k++) {
            o += L2_HDR + (b[o + R_NSETS] & 0xFF) * L2_SET;
        }
        return o;
    }

    function l2RecLen(b as ByteArray, o as Number) as Number {
        return L2_HDR + (b[o + R_NSETS] & 0xFF) * L2_SET;
    }

    function l2Uid(b as ByteArray, o as Number) as Number {
        return Bytes.u32(b, o + R_UID);
    }

    function l2SetOff(o as Number, k as Number) as Number {
        return o + L2_HDR + k * L2_SET;
    }

    function l2DoneCount(b as ByteArray, o as Number) as Number {
        var ns = b[o + R_NSETS] & 0xFF;
        var c = 0;
        for (var k = 0; k < ns; k++) {
            if ((b[l2SetOff(o, k) + 6] & 0xFF) == L2_DONE) {
                c++;
            }
        }
        return c;
    }

    // 세션 슬롯 s 의 본세트(웜업·드롭 제외)로 L2 회차 1개를 만든다. 본세트 0개면 null.
    function buildRecord(s as Number, uid as Number) as ByteArray? {
        var ex = SessionStore.slEx(s);
        var f = SessionStore.slFirst(s);
        var e = f + SessionStore.slN(s);
        var ns = 0;
        for (var i = f; i < e; i++) {
            if (SessionStore.isMain(i)) {
                ns++;
            }
        }
        if (ns < 1) {
            return null;
        }
        if (ns > L2_MAX_SETS) {
            ns = L2_MAX_SETS;
        }
        var r = new [L2_HDR + ns * L2_SET]b;
        var cfg = 0;
        if (Catalog.isTimed(ex)) {
            cfg |= CFG_UNIT_SEC;
        }
        if (Catalog.isAssisted(ex)) {
            cfg |= CFG_ASSISTED;
        }
        Bytes.put32(r, R_UID, uid);
        r[R_CFG] = cfg;
        r[R_PLANNED] = ns;
        Bytes.put16(r, R_MIN, SessionStore.slMin(s));
        Bytes.put16(r, R_MAX, SessionStore.slMax(s));
        Bytes.put16(r, R_REST, SessionStore.slRestSec(s));
        Bytes.put16(r, R_STEP, Catalog.stepX10(ex));
        r[R_NSETS] = ns;
        var k = 0;
        for (var j = f; j < e && k < ns; j++) {
            if (!SessionStore.isMain(j)) {
                continue;
            }
            var so = L2_HDR + k * L2_SET;
            var done = SessionStore.stStatus(j) == ST_DONE;
            Bytes.put16(r, so, done ? SessionStore.stVKg(j) : SessionStore.stPKg(j));
            Bytes.put16(r, so + 2, done ? SessionStore.stVReps(j) : 0);
            Bytes.put16(r, so + 4, SessionStore.stPReps(j));
            r[so + 6] = done ? L2_DONE : L2_SKIPPED;
            k++;
        }
        return r;
    }

    // sessionUid 멱등 upsert: 같은 uid 면 교체, 아니면 맨 앞에 넣고 최근 3회 유지.
    function upsert(old as ByteArray?, rec as ByteArray) as ByteArray {
        var uid = Bytes.u32(rec, R_UID);
        var n = 0;
        var src = new [0]b;
        if (old != null && l2Valid(old)) {
            src = old;
            n = l2Count(old);
        }
        var keepOff = new Array<Number>[L2_MAX_REC];
        var keepLen = new Array<Number>[L2_MAX_REC];
        var nk = 0;
        var total = 2 + rec.size();
        for (var r = 0; r < n; r++) {
            var o = l2RecOff(src, r);
            if (l2Uid(src, o) == uid || nk >= L2_MAX_REC - 1) {
                continue;
            }
            keepOff[nk] = o;
            keepLen[nk] = l2RecLen(src, o);
            total += keepLen[nk];
            nk++;
        }
        var out = new [total]b;
        out[0] = L2_SCHEMA;
        out[1] = nk + 1;
        Bytes.copy(rec, 0, out, 2, rec.size());
        var w = 2 + rec.size();
        for (var k = 0; k < nk; k++) {
            Bytes.copy(src, keepOff[k], out, w, keepLen[k]);
            w += keepLen[k];
        }
        return out;
    }

    // ---- L1 ----------------------------------------------------------------------------
    function l1Empty(seedRev as Number) as ByteArray {
        var n = Catalog.count();
        var b = new [L1_HDR + n * L1_ENT]b;
        b[0] = L1_SCHEMA;
        b[1] = n;
        Bytes.put16(b, 2, seedRev);
        for (var i = 0; i < n; i++) {
            Bytes.put16(b, L1_HDR + i * L1_ENT + E_DAY, DAY_UNKNOWN);
        }
        return b;
    }

    function l1Valid(v as Object?) as Boolean {
        if (!(v instanceof Lang.ByteArray)) {
            return false;
        }
        var b = v as ByteArray;
        return b.size() == L1_HDR + Catalog.count() * L1_ENT
            && (b[0] & 0xFF) == L1_SCHEMA && (b[1] & 0xFF) == Catalog.count()
            && Bytes.u16(b, 2) == SeedMeta.SEED_REV;
    }

    function l1Find(b as ByteArray, ex as Number) as Number {
        var d = Catalog.dense(ex);
        return d < (b[1] & 0xFF) ? L1_HDR + d * L1_ENT : -1;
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
            var r0 = l2RecOff(l2, 0);
            var cfg0 = l2[r0 + R_CFG] & 0xFF;
            day = (cfg0 & CFG_SEED) != 0 ? DAY_UNKNOWN : dayOf(l2Uid(l2, r0));
            if ((cfg0 & CFG_UNIT_SEC) != 0) {
                flags |= LF_UNIT_SEC;
            }
            if ((cfg0 & CFG_ASSISTED) != 0) {
                flags |= LF_ASSISTED;
            }
            var ns = l2[r0 + R_NSETS] & 0xFF;
            for (var k = 0; k < ns; k++) {
                var so = l2SetOff(r0, k);
                if ((l2[so + 6] & 0xFF) != L2_DONE) {
                    continue;
                }
                nMain++;
                var kg = Bytes.u16(l2, so);
                var reps = Bytes.u16(l2, so + 2);
                var better = (nMain == 1) || (kg != KG_UNSET && (topKg == KG_UNSET || ((cfg0 & CFG_ASSISTED) != 0 ? kg < topKg : kg > topKg))) || (kg == topKg && reps > topReps);
                if (better) {
                    topKg = kg;
                    topReps = reps;
                }
            }
            flags |= (nMain > 0) ? LF_HAS : LF_ALL_SKIPPED;
            for (var r = 0; r < n; r++) {
                var ro = l2RecOff(l2, r);
                if (((l2[ro + R_CFG] ^ cfg0) & CFG_UNIT_SEC) != 0) {
                    flags |= LF_MIXED;
                }
                if (streak == r && l2DoneCount(l2, ro) > 0) {
                    streak++;
                }
            }
        }
        Bytes.put16(b, o + E_DAY, day);
        Bytes.put16(b, o + E_TOPKG, topKg);
        Bytes.put16(b, o + E_TOPREPS, topReps);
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
