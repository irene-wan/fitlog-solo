import Toybox.Graphics;
import Toybox.Lang;

module TextCache {
    const SIZE = 24;
    var _src as Array<String?> = new Array<String?>[SIZE];
    var _out as Array<String?> = new Array<String?>[SIZE];
    var _width as Array<Number> = new Array<Number>[SIZE];
    var _height as Array<Number> = new Array<Number>[SIZE];
    var _font as Array<Graphics.FontDefinition> = new Array<Graphics.FontDefinition>[SIZE];
    var _age as Array<Number> = new Array<Number>[SIZE];
    var _clock = 0;
    var calls = 0;                // fit 호출 수 (운동 핫패스 0회 계약 검증용)

    function width(y as Number) as Number {
        var dy = y - 104;
        var halfSquared = 104 * 104 - dy * dy;
        return MathUtil.iMax(0, (MathUtil.isqrt(16 * halfSquared) + 1) / 2 - 16);
    }

    // (font, y) → 가용 폭·높이 캐시: 화면 좌표는 고정 6종이라 isqrt 2회 + 폰트 높이 질의는 최초 1회만 (W2D).
    const AREAS = 8;
    var _aKey as Array<Number> = [-1, -1, -1, -1, -1, -1, -1, -1];
    var _aW as Array<Number> = [0, 0, 0, 0, 0, 0, 0, 0];
    var _aH as Array<Number> = [0, 0, 0, 0, 0, 0, 0, 0];
    var _aNext = 0;

    function fit(s as String, font as Graphics.FontDefinition, y as Number) as String {
        calls++;
        var key = (y << 5) | (font as Number);
        var w = -1;
        var h = 0;
        for (var a = 0; a < AREAS; a++) {
            if (_aKey[a] == key) {
                w = _aW[a];
                h = _aH[a];
                break;
            }
        }
        if (w < 0) {
            h = Graphics.getFontHeight(font);
            w = MathUtil.iMin(width(y), width(y + h - 1));
            _aKey[_aNext] = key;
            _aW[_aNext] = w;
            _aH[_aNext] = h;
            _aNext = (_aNext + 1) % AREAS;
        }
        _clock++;
        var oldest = 0;
        for (var i = 0; i < SIZE; i++) {
            var current = _src[i];
            // 같은 인스턴스(카탈로그 이름·루틴명 배열)는 참조 비교로 즉시 적중, 아니면 내용 비교.
            if (current != null && _width[i] == w && _height[i] == h && _font[i] == font && (current == s || current.equals(s))) {
                _age[i] = _clock;
                return _out[i] as String;
            }
            if (_src[oldest] != null && (current == null || _age[i] < _age[oldest])) {
                oldest = i;
            }
        }
        var fitted = Graphics.fitTextToArea(s, font, w, h, true);
        var out = fitted == null ? "…" : fitted;
        _src[oldest] = s;
        _out[oldest] = out;
        _width[oldest] = w;
        _height[oldest] = h;
        _font[oldest] = font;
        _age[oldest] = _clock;
        return out;
    }
}
