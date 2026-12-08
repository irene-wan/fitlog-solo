// core/Bytes.mc — 할당 0 리틀 엔디언 코덱 + CRC-16/CCITT-FALSE (docs/10 §1-2.2~3).
// 매 바이트 읽기는 b[o] & 0xFF 로 정규화한다.
import Toybox.Lang;

module Bytes {
    var _crcTbl as Array<Number> = new Array<Number>[0];   // 256 × u16, Preloader 단계 13 에서 1회 계산

    function u8(b as ByteArray, o as Number) as Number {
        return b[o] & 0xFF;
    }

    function u16(b as ByteArray, o as Number) as Number {
        return (b[o] & 0xFF) | ((b[o + 1] & 0xFF) << 8);
    }

    // 부호 있는 16비트 (badgeDelta, timedCorrectionSec 등).
    function s16(b as ByteArray, o as Number) as Number {
        var n = u16(b, o);
        return (n >= 0x8000) ? (n - 65536) : n;
    }

    // 32비트 패턴을 Number 로 반환한다 (FF FF FF FF → -1).
    function u32(b as ByteArray, o as Number) as Number {
        return (b[o] & 0xFF) | ((b[o + 1] & 0xFF) << 8) | ((b[o + 2] & 0xFF) << 16) | ((b[o + 3] & 0xFF) << 24);
    }

    function put16(b as ByteArray, o as Number, v as Number) as Void {
        b[o] = v & 0xFF;
        b[o + 1] = (v >> 8) & 0xFF;
    }

    function put32(b as ByteArray, o as Number, v as Number) as Void {
        b[o] = v & 0xFF;
        b[o + 1] = (v >> 8) & 0xFF;
        b[o + 2] = (v >> 16) & 0xFF;
        b[o + 3] = (v >> 24) & 0xFF;
    }

    // CRC 표 선계산: Preloader 부팅 단계 13 (Cold). 선형성 T[p+k] = T[p] ^ T[k] 로 ~255회 XOR.
    function crcInit() as Void {
        if (_crcTbl.size() == 256) {
            return;
        }
        var t = new Array<Number>[256];
        t[0] = 0;
        var c = 0x1021;
        for (var p = 1; p < 256; p *= 2) {
            t[p] = c;
            for (var k = 1; k < p; k++) {
                t[p + k] = c ^ t[k];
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

    // 분기 없는 4바이트 언롤. crc 상위 비트는 버려도 하위 16비트가 정확하므로 마스크는 색인 1회뿐이다.
    function _crcRun(b as ByteArray, crc as Number, i as Number, to as Number) as Number {
        var t = _crcTbl;
        for (var n = to - 3; i < n; i += 4) {
            crc = (crc << 8) ^ t[((crc >> 8) ^ b[i]) & 0xFF];
            crc = (crc << 8) ^ t[((crc >> 8) ^ b[i + 1]) & 0xFF];
            crc = (crc << 8) ^ t[((crc >> 8) ^ b[i + 2]) & 0xFF];
            crc = (crc << 8) ^ t[((crc >> 8) ^ b[i + 3]) & 0xFF];
        }
        while (i < to) {
            crc = (crc << 8) ^ t[((crc >> 8) ^ b[i]) & 0xFF];
            i++;
        }
        return crc;
    }

    // 세대 비교: 32비트 모듈러, 반 범위 이내에서 a가 b보다 최신인가.
    function genNewer(a as Number, b as Number) as Boolean {
        return (a - b) > 0;
    }

    // getTimer() 전용 모듈러 시각 비교 (epoch 에 혼용 금지).
    function before(a as Number, b as Number) as Boolean {
        return (a - b) < 0;
    }

    // 같은 버퍼 안에서도 안전한 이동 (memmove).
    function move(b as ByteArray, src as Number, dst as Number, n as Number) as Void {
        if (n <= 0 || src == dst) {
            return;
        }
        if (dst > src) {
            for (var i = n - 1; i >= 0; i--) {
                b[dst + i] = b[src + i];
            }
        } else {
            for (var j = 0; j < n; j++) {
                b[dst + j] = b[src + j];
            }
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

    function clone(src as ByteArray) as ByteArray {
        var n = src.size();
        var d = new [n]b;
        for (var i = 0; i < n; i++) {
            d[i] = src[i];
        }
        return d;
    }
}
