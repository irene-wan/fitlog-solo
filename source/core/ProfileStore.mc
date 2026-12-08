// core/ProfileStore.mc — 영구 프로필 216B schema 2 (버전·CRC·A/B 키 3/5 gen 홀짝, docs/10 §3).
//   0 'P' · 1 '2' · 2 schema · 3 예약 · 4 crc16 · 6 len u16 · 8 gen u32 · 12 seedRev u16
//   14 strategy u8 · 15 nPins u8 · 16 bodyKgX10 u16 · 18 nWarm u8 · 19 예약 · 20 lastSessionUid u32
//   24.. 휴식 고정 핀 (exId u8, rest5 u8) × 64
//   152.. 웜업 고정 핀 warmupPins (exId u8, kgX10 u16, reps u8) × 16 = 64B
import Toybox.Lang;

module ProfileStore {
    const LEN = 216;
    const SCHEMA = 2;
    const MAGIC0 = 0x50;   // 'P'
    const MAGIC1 = 0x32;   // '2'
    const P_CRC = 4;
    const P_LEN = 6;
    const P_GEN = 8;
    const P_SEEDREV = 12;
    const P_STRATEGY = 14;
    const P_NPINS = 15;
    const P_BODY = 16;
    const P_LASTUID = 20;
    const P_NWARM = 18;
    const P_PINS = 24;
    const MAX_PINS = 64;
    const P_WARM = 152;
    const MAX_WARM = 16;

    var buf as ByteArray = new [LEN]b;

    function initDefault(seedRev as Number, bodyX10 as Number) as Void {
        var g = Bytes.u32(buf, P_GEN);
        Bytes.fill(buf, 0, LEN, 0);
        buf[0] = MAGIC0;
        buf[1] = MAGIC1;
        buf[2] = SCHEMA;
        Bytes.put16(buf, P_LEN, LEN);
        Bytes.put32(buf, P_GEN, g);
        Bytes.put16(buf, P_SEEDREV, seedRev);
        buf[P_STRATEGY] = ANCHOR_DUAL;
        Bytes.put16(buf, P_BODY, bodyX10);
    }

    function gen() as Number {
        return Bytes.u32(buf, P_GEN);
    }

    function setGen(g as Number) as Void {
        Bytes.put32(buf, P_GEN, g);
    }

    function strategy() as Number {
        return buf[P_STRATEGY] & 0xFF;
    }

    function setStrategy(v as Number) as Void {
        buf[P_STRATEGY] = v;
    }

    // 체중 kg×10 (보조 중량 Epley 유효 부하 = 체중 − 보조).
    function bodyX10() as Number {
        return Bytes.u16(buf, P_BODY);
    }

    function lastUid() as Number {
        return Bytes.u32(buf, P_LASTUID);
    }

    function setLastUid(u as Number) as Void {
        Bytes.put32(buf, P_LASTUID, u);
    }

    function nPins() as Number {
        return buf[P_NPINS] & 0xFF;
    }

    // 고정된 휴식(초), 없으면 0.
    function pinRest(ex as Number) as Number {
        var n = nPins();
        for (var k = 0; k < n; k++) {
            var o = P_PINS + k * 2;
            if ((buf[o] & 0xFF) == ex) {
                return (buf[o + 1] & 0xFF) * 5;
            }
        }
        return 0;
    }

    // 멱등: 이미 같은 값이면 false (쓰기 불필요).
    function setPin(ex as Number, sec as Number) as Boolean {
        if (ex < 0 || ex >= NO_IDX || sec < PIN_MIN_SEC || sec > PIN_MAX_SEC || sec % PIN_STEP_SEC != 0) {
            return false;
        }
        var r5 = sec / 5;
        var n = nPins();
        for (var k = 0; k < n; k++) {
            var o = P_PINS + k * 2;
            if ((buf[o] & 0xFF) == ex) {
                if ((buf[o + 1] & 0xFF) == r5) {
                    return false;
                }
                buf[o + 1] = r5;
                return true;
            }
        }
        if (n >= MAX_PINS) {
            return false;
        }
        var p = P_PINS + n * 2;
        buf[p] = ex;
        buf[p + 1] = r5;
        buf[P_NPINS] = n + 1;
        return true;
    }

    // 웜업 고정 핀: kgX10 | (reps << 16), 없으면 0.
    function warmPin(ex as Number) as Number {
        var n = buf[P_NWARM] & 0xFF;
        for (var k = 0; k < n; k++) {
            var o = P_WARM + k * 4;
            if ((buf[o] & 0xFF) == ex) {
                return Bytes.u16(buf, o + 1) | ((buf[o + 3] & 0xFF) << 16);
            }
        }
        return 0;
    }

    // 멱등: 같은 값이면 false. 가득 차면 거절 (교체 정책 없음, ≤16종목).
    function setWarmPin(ex as Number, kg as Number, reps as Number) as Boolean {
        if (ex < 0 || ex >= NO_IDX || kg <= 0 || kg == KG_UNSET || reps < 1 || reps > REPS_MAX
            || warmPin(ex) == (kg | (reps << 16))) {
            return false;
        }
        var n = buf[P_NWARM] & 0xFF;
        var k = 0;
        while (k < n && (buf[P_WARM + k * 4] & 0xFF) != ex) {
            k++;
        }
        if (k >= MAX_WARM) {
            return false;
        }
        var o = P_WARM + k * 4;
        buf[o] = ex;
        Bytes.put16(buf, o + 1, kg);
        buf[o + 3] = reps;
        if (k == n) {
            buf[P_NWARM] = n + 1;
        }
        return true;
    }

    function crcOf(b as ByteArray) as Number {
        return Bytes.crc16(b, 0, LEN, P_CRC, 2);
    }

    function seal() as Void {
        Bytes.put16(buf, P_CRC, crcOf(buf));
    }

    function validate(v as Object?, parity as Number) as Number {
        if (!(v instanceof Lang.ByteArray)) {
            return SessionStore.V_TYPE;
        }
        var b = v as ByteArray;
        if (b.size() != LEN || Bytes.u16(b, P_LEN) != LEN) {
            return SessionStore.V_LEN;
        }
        if ((b[0] & 0xFF) != MAGIC0 || (b[1] & 0xFF) != MAGIC1) {
            return SessionStore.V_MAGIC;
        }
        var sc = b[2] & 0xFF;
        if (sc > SCHEMA) {
            return SessionStore.V_FUTURE;
        }
        if (sc != SCHEMA || crcOf(b) != Bytes.u16(b, P_CRC)) {
            return SessionStore.V_CRC;
        }
        if ((Bytes.u32(b, P_GEN) & 1) != parity) {
            return SessionStore.V_PARITY;
        }
        if ((b[P_NPINS] & 0xFF) > MAX_PINS || (b[P_STRATEGY] & 0xFF) > ANCHOR_OFF || (b[P_NWARM] & 0xFF) > MAX_WARM) {
            return SessionStore.V_BOUNDS;
        }
        var seen = new [255]b;
        var nw = Bytes.u8(b, P_NWARM);
        for (var w = 0; w < nw; w++) {
            var o = P_WARM + w * 4;
            var wx = Bytes.u8(b, o);
            var wk = Bytes.u16(b, o + 1);
            var wr = Bytes.u8(b, o + 3);
            if (wx == NO_IDX || seen[wx] != 0 || wk == 0 || wk == KG_UNSET || wr < 1 || wr > REPS_MAX) {
                return SessionStore.V_BOUNDS;
            }
            seen[wx] = 1;
        }
        seen = new [255]b;
        var n = Bytes.u8(b, P_NPINS);
        for (var i = 0; i < n; i++) {
            var ex = Bytes.u8(b, P_PINS + i * 2);
            var sec = Bytes.u8(b, P_PINS + i * 2 + 1) * 5;
            if (ex == NO_IDX || seen[ex] != 0 || sec < PIN_MIN_SEC || sec > PIN_MAX_SEC || sec % PIN_STEP_SEC != 0) {
                return SessionStore.V_BOUNDS;
            }
            seen[ex] = 1;
        }
        return SessionStore.V_OK;
    }

    function adopt(b as ByteArray) as Void {
        Bytes.copy(b, 0, buf, 0, LEN);
    }
}
