// core/ProfileStore.mc — 영구 프로필 216B schema 2 / 가변 길이 schema 3 (버전·CRC·A/B 키 3/5 gen 홀짝, docs/10 §3).
//   0 'P' · 1 '2' · 2 schema · 3 예약 · 4 crc16 · 6 len u16 · 8 gen u32 · 12 seedRev u16
//   14 anchor strategy · 15 nPins · 16 bodyKgX10 u16 · 18 nWarm · 19 progression · 20 lastSessionUid u32
//   24.. 휴식 고정 핀 (exId u8, rest5 u8) × 64
//   152..215 웜업 고정 핀 (exId u8, kgX10 u16, reps u8) × 16
//   Optional CRC-covered tail: [routineId, count, (exId, mainCount, rest5) × count].
import Toybox.Lang;

module ProfileStore {
    const LEN = 216;
    const SCHEMA = 3;
    const LEGACY = 2;
    const MAGIC0 = 0x50;   // 'P'
    const MAGIC1 = 0x32;   // '2'
    const P_CRC = 4;
    const P_LEN = 6;
    const P_GEN = 8;
    const P_SEEDREV = 12;
    const P_STRATEGY = 14;
    const P_NPINS = 15;
    const P_BODY = 16;
    const P_PROGRESSION = 19;
    const P_LASTUID = 20;
    const P_NWARM = 18;
    const P_PINS = 24;
    const MAX_PINS = 64;
    const P_WARM = 152;
    const MAX_WARM = 16;

    var buf as ByteArray = new [LEN]b;

    function initDefault(seedRev as Number, bodyX10 as Number) as Void {
        var g = readU32(buf, P_GEN);
        if (buf.size() != LEN) { buf = new [LEN]b; }
        Bytes.fill(buf, 0, LEN, 0);
        buf[0] = MAGIC0;
        buf[1] = MAGIC1;
        buf[2] = LEGACY;
        writeU16(buf, P_LEN, LEN);
        writeU32(buf, P_GEN, g);
        writeU16(buf, P_SEEDREV, seedRev);
        buf[P_STRATEGY] = ANCHOR_DUAL;
        writeU16(buf, P_BODY, bodyX10);
    }

    function progression() as Number { return buf[P_PROGRESSION]; }

    (:testSupport)
    function setProgression(strategy as Number) as Void { buf[P_PROGRESSION] = strategy; }

    function routineOffset(rid as Number) as Number {
        for (var o = LEN; o < buf.size(); o += 2 + buf[o + 1] * 3) {
            if (buf[o] == rid) { return o; }
        }
        return -1;
    }

    function commitRoutine(row as ByteArray) as Void {
        var bytes = Bytes;
        var o = routineOffset(row[0]);
        if (o < 0) { o = buf.size(); }
        var end = o == buf.size() ? o : o + 2 + buf[o + 1] * 3;
        var next = new [buf.size() - (end - o) + row.size()]b;
        bytes.copy(buf, 0, next, 0, o);
        bytes.copy(row, 0, next, o, row.size());
        bytes.copy(buf, end, next, o + row.size(), buf.size() - end);
        buf = next;
        buf[2] = SCHEMA;
        writeU16(buf, P_LEN, buf.size());
    }

    function gen() as Number {
        return readU32(buf, P_GEN);
    }

    function setGen(g as Number) as Void {
        writeU32(buf, P_GEN, g);
    }

    function strategy() as Number {
        return buf[P_STRATEGY];
    }

    function setStrategy(v as Number) as Void {
        buf[P_STRATEGY] = v;
    }

    // 체중 kg×10 (보조 중량 Epley 유효 부하 = 체중 − 보조).
    function bodyX10() as Number {
        return readU16(buf, P_BODY);
    }

    function lastUid() as Number {
        return readU32(buf, P_LASTUID);
    }

    function setLastUid(u as Number) as Void {
        writeU32(buf, P_LASTUID, u);
    }

    function nPins() as Number {
        return buf[P_NPINS];
    }

    function _find(ex as Number, start as Number, width as Number, count as Number) as Number {
        var end = start + width * count;
        for (var o = start; o < end; o += width) {
            if (buf[o] == ex) { return o; }
        }
        return end;
    }

    function pinRest(ex as Number) as Number {
        return _pin(ex, false, 0, 0) * 5;
    }

    function validPin(sec as Number) as Boolean {
        return sec >= PIN_MIN_SEC && sec <= PIN_MAX_SEC && sec % PIN_STEP_SEC == 0;
    }

    function setPin(ex as Number, sec as Number) as Boolean {
        return validPin(sec) && _pin(ex, false, sec / 5, 0) != 0;
    }

    // 웜업 고정 핀: kgX10 | (reps << 16), 없으면 0.
    function warmPin(ex as Number) as Number {
        return _pin(ex, true, 0, 0);
    }

    // 멱등: 같은 값이면 false. 가득 차면 거절 (교체 정책 없음, ≤16종목).
    function setWarmPin(ex as Number, kg as Number, reps as Number) as Boolean {
        return kg > 0 && kg != KG_UNSET && reps >= 1 && reps <= REPS_MAX
            && _pin(ex, true, kg, reps) != 0;
    }

    // A zero value reads the pin. A write returns 1 only if it changed the image.
    function _pin(ex as Number, warm as Boolean, value as Number, reps as Number) as Number {
        var start = warm ? P_WARM : P_PINS;
        var width = warm ? 4 : 2;
        var field = warm ? P_NWARM : P_NPINS;
        var n = buf[field];
        var o = _find(ex, start, width, n);
        var found = o < start + n * width;
        var old = 0;
        if (found) {
            old = warm ? readU16(buf, o + 1) | (buf[o + 3] << 16) : buf[o + 1];
        }
        if (value == 0) { return old; }
        if (ex < 0 || ex >= NO_IDX || old == (value | (reps << 16))) { return 0; }
        if (!found) {
            if (n == (warm ? MAX_WARM : MAX_PINS)) { return 0; }
            buf[field] = n + 1;
            buf[o] = ex;
        }
        if (warm) {
            writeU16(buf, o + 1, value);
            buf[o + 3] = reps;
        } else {
            buf[o + 1] = value;
        }
        return 1;
    }

    function crcOf(b as ByteArray) as Number {
        return Bytes.crc16(b, 0, b.size(), P_CRC, 2);
    }

    function seal() as Void {
        writeU16(buf, P_CRC, crcOf(buf));
    }

    function validate(v as Object?, parity as Number) as Number {
        var bytes = Bytes;
        if (!(v instanceof Lang.ByteArray)) {
            return SessionStore.V_TYPE;
        }
        var b = v as ByteArray;
        if (b.size() < LEN || b.size() > LEN + Catalog.MAX_ROUTINES * (2 + MAX_SLOTS * 3)
            || readU16(b, P_LEN) != b.size()) {
            return SessionStore.V_LEN;
        }
        var version = bytes.imageVersion(b, MAGIC0, SCHEMA);
        if (version != SessionStore.V_OK) { return version; }
        if (b[2] != (b.size() == LEN ? LEGACY : SCHEMA) || crcOf(b) != readU16(b, P_CRC)) {
            return SessionStore.V_CRC;
        }
        var result = bytes.imageParity(b, parity);
        if (result != SessionStore.V_OK) { return result; }
        if (b[P_NPINS] > MAX_PINS || b[P_STRATEGY] > ANCHOR_OFF || b[P_NWARM] > MAX_WARM) {
            return SessionStore.V_BOUNDS;
        }
        if (b[P_PROGRESSION] > Progression.PROG_OFF || !_validRoutines(b)) {
            return SessionStore.V_BOUNDS;
        }
        var seen = new [64]b;
        var nw = b[P_NWARM];
        for (var w = 0; w < nw; w++) {
            var o = P_WARM + w * 4;
            var wx = b[o];
            var wk = readU16(b, o + 1);
            var wr = b[o + 3];
            if (wx == NO_IDX || bytes.seenSet(seen, wx) || wk == 0 || wk == KG_UNSET || wr < 1 || wr > REPS_MAX) {
                return SessionStore.V_BOUNDS;
            }
        }
        var n = b[P_NPINS];
        for (var i = 0; i < n; i++) {
            var ex = b[P_PINS + i * 2];
            var sec = b[P_PINS + i * 2 + 1] * 5;
            if (ex == NO_IDX || bytes.seenSet(seen, ex + 256) || !validPin(sec)) {
                return SessionStore.V_BOUNDS;
            }
        }
        return SessionStore.V_OK;
    }

    function _validRoutines(b as ByteArray) as Boolean {
        var used = 0;
        for (var o = LEN; o < b.size();) {
            if (o + 2 > b.size()) { return false; }
            var r = Catalog.routineIndexOf(b[o]);
            var n = b[o + 1];
            o += 2;
            if (r < 0 || (used & (1 << r)) != 0 || n == 0 || n > MAX_SLOTS || o + n * 3 > b.size()) { return false; }
            used |= 1 << r;
            var seen = new [32]b;
            var total = 0;
            for (var i = 0; i < n; i++) {
                var ex = b[o];
                var count = b[o + 1];
                if (!Catalog.exists(ex) || Bytes.seenSet(seen, ex) || count < 1 || count > MAX_MAIN_PER_SLOT) {
                    return false;
                }
                total += count;
                o += 3;
            }
            if (total > MAX_SETS) { return false; }
        }
        return true;
    }

    function adopt(b as ByteArray) as Void {
        if (b.size() != buf.size()) { buf = new [b.size()]b; }
        Bytes.copy(b, 0, buf, 0, b.size());
    }
}
