// core/Bytes.mc — 할당 0 리틀 엔디언 코덱 + CRC-16/CCITT-FALSE (docs/10 §1-2.2~3).
// ByteArray reads produce unsigned bytes, including values written as negative bytes.
import Toybox.Lang;

module Bytes {
    var _crcTbl as ByteArray = new [0]b;   // 256 × u16, Preloader 단계 13 에서 1회 계산

    // 부호 있는 16비트 (badgeDelta, timedCorrectionSec 등).
    // 32비트 패턴을 Number 로 반환한다 (FF FF FF FF → -1).
    // CRC 표 선계산: Preloader 부팅 단계 13 (Cold). 선형성 T[p+k] = T[p] ^ T[k] 로 ~255회 XOR.
    function crcInit() as Void {
        if (_crcTbl.size() == 512) {
            return;
        }
        var t = new [512]b;
        var c = 0x1021;
        for (var p = 1; p < 256; p *= 2) {
            writeU16(t, p * 2, c);
            for (var k = 1; k < p; k++) {
                writeU16(t, (p + k) * 2, c ^ readU16(t, k * 2));
            }
            c = ((c << 1) ^ ((c & 0x8000) != 0 ? 0x1021 : 0)) & 0xFFFF;
        }
        _crcTbl = t;
    }

    // CRC-16/CCITT-FALSE (init 0xFFFF, poly 0x1021, 무반사, xorout 0).
    // [from, to) 범위를 검사하되 [skipFrom, skipFrom + skipLen) 은 건너뛴다 (crc 필드 자신).
    function crc16(b as ByteArray, from as Number, to as Number, skipFrom as Number, skipLen as Number) as Number {
        crcInit();   // 부팅 뒤에는 크기 비교 1회. 단위 테스트만 여기서 표를 만든다.
        var crc = _crcRun(b, 0xFFFF, from, skipFrom < to ? skipFrom : to);
        var skipTo = skipFrom + skipLen;
        return _crcRun(b, crc, skipTo > from ? skipTo : from, to) & 0xFFFF;
    }

    function _crcRun(b as ByteArray, crc as Number, i as Number, to as Number) as Number {
        var t = _crcTbl;
        while (i < to) {
            var k = (((crc >> 8) ^ b[i]) & 0xFF) << 1;
            crc = (crc << 8) ^ (t[k] | (t[k + 1] << 8));
            i++;
        }
        return crc;
    }

    function seenSet(seen as ByteArray, index as Number) as Boolean {
        var i = index >> 3;
        var bit = 1 << (index & 7);
        var prior = seen[i];
        seen[i] = prior | bit;
        return (prior & bit) != 0;
    }

    // 세대 비교: 32비트 모듈러, 반 범위 이내에서 a가 b보다 최신인가.
    function genNewer(a as Number, b as Number) as Boolean {
        return (a - b) > 0;
    }

    // Session and profile A/B records share this header and generation field.
    function imageVersion(b as ByteArray, magic as Number, schema as Number) as Number {
        if (b[0] != magic || b[1] != SessionCore.MAGIC1) { return SessionCore.V_MAGIC; }
        return b[2] > schema ? SessionCore.V_FUTURE : SessionCore.V_OK;
    }

    function imageParity(b as ByteArray, parity as Number) as Number {
        return (readU32(b, SessionCore.H_GEN) & 1) == parity
            ? SessionCore.V_OK : SessionCore.V_PARITY;
    }

    // getTimer() 전용 모듈러 시각 비교 (epoch 에 혼용 금지).
    (:testSupport)
    function before(a as Number, b as Number) as Boolean {
        return (a - b) < 0;
    }

    // 같은 버퍼 안에서도 안전한 이동 (memmove).
    function move(b as ByteArray, src as Number, dst as Number, n as Number) as Void {
        if (n <= 0 || src == dst) {
            return;
        }
        var step = 1;
        if (dst > src) {
            src += n - 1;
            dst += n - 1;
            step = -1;
        }
        for (var k = 0; k < n; k++) {
            b[dst] = b[src];
            dst += step;
            src += step;
        }
    }

    function copy(src as ByteArray, so as Number, dst as ByteArray, d as Number, n as Number) as Void {
        for (var i = 0; i < n; i++) {
            dst[d + i] = src[so + i];
        }
    }

    function fill(b as ByteArray, from as Number, n as Number, v as Number) as Void {
        for (var i = 0; i < n; i++) {
            b[from + i] = v;
        }
    }

    (:testSupport)
    function clone(src as ByteArray) as ByteArray {
        var n = src.size();
        var d = new [n]b;
        for (var i = 0; i < n; i++) {
            d[i] = src[i];
        }
        return d;
    }
}

(:testSupport)
function readU8(b as ByteArray, o as Number) as Number {
    return b[o];
}

function readU16(b as ByteArray, o as Number) as Number {
    return b[o] | (b[o + 1] << 8);
}

function readS16(b as ByteArray, o as Number) as Number {
    var n = readU16(b, o);
    return (n >= 0x8000) ? (n - 65536) : n;
}

function readU32(b as ByteArray, o as Number) as Number {
    return b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
}

function writeU16(b as ByteArray, o as Number, v as Number) as Void {
    b[o] = v & 0xFF;
    b[o + 1] = (v >> 8) & 0xFF;
}

function writeU32(b as ByteArray, o as Number, v as Number) as Void {
    b[o] = v & 0xFF;
    b[o + 1] = (v >> 8) & 0xFF;
    b[o + 2] = (v >> 16) & 0xFF;
    b[o + 3] = (v >> 24) & 0xFF;
}
