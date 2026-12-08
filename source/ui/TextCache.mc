import Toybox.Graphics;
import Toybox.Lang;

module TextCache {
    const SIZE = 8;
    var _src as Array<String?> = new Array<String?>[SIZE];
    var _out as Array<String?> = new Array<String?>[SIZE];
    var _key as Array<Number> = new Array<Number>[SIZE];
    var _next = 0;
    (:testSupport) var calls = 0;

    function clear() as Void {
        for (var i = 0; i < SIZE; i++) {
            _src[i] = null;
            _out[i] = null;
        }
    }

    function width(y as Number) as Number {
        var dy = y - 104;
        var halfSquared = 104 * 104 - dy * dy;
        return MathUtil.iMax(0, (MathUtil.isqrt(16 * halfSquared) + 1) / 2 - 16);
    }

    // (font, y) → 가용 폭·높이 캐시: 화면 좌표는 고정 6종이라 isqrt 2회 + 폰트 높이 질의는 최초 1회만 (W2D).
    const AREAS = 8;
    var _area as Array<Number> = new Array<Number>[AREAS];
    var _aNext = 0;

    (:testSupport)
    function fit(s as String, font as Graphics.FontDefinition, y as Number, id as Number) as String {
        calls++;
        return _fit(s, font, y, id);
    }

    (:device)
    function fit(s as String, font as Graphics.FontDefinition, y as Number, id as Number) as String {
        return _fit(s, font, y, id);
    }

    function _fit(s as String, font as Graphics.FontDefinition, y as Number, id as Number) as String {
        var key = (y << 5) | (font as Number);
        var area = 0;
        for (var a = 0; a < AREAS; a++) {
            var cached = _area[a];
            if (cached != null && (cached >> 16) == key) {
                area = cached & 0xFFFF;
                break;
            }
        }
        if (area == 0) {
            var height = Graphics.getFontHeight(font);
            area = (height << 8) | MathUtil.iMin(width(y), width(y + height - 1));
            _area[_aNext] = (key << 16) | area;
            _aNext = (_aNext + 1) & 7;
        }
        // IDs are namespaced by caller (exercise, list row or standalone field).
        // Compare the source as well because an ID can describe changing detail text.
        key = (id << 21) | ((font as Number) << 16) | area;
        for (var i = 0; i < SIZE; i++) {
            var current = _src[i];
            if (_key[i] == key && current != null && (current == s || current.equals(s))) {
                return _out[i] as String;
            }
        }
        var fitted = Graphics.fitTextToArea(s, font, area & 0xFF, area >> 8, true);
        var slot = _next;
        _next = (_next + 1) & 7;
        _src[slot] = s;
        _key[slot] = key;
        _out[slot] = fitted == null ? "…" : fitted;
        return _out[slot] as String;
    }
}
