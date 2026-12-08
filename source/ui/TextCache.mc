// ui/TextCache.mc — 1줄 텍스트 맞춤의 유일한 측정 지점 (lint L3). 밴드별 maxW 는 docs/15 §1-3 상수를 호출자가 넘긴다.
// FR55 16B/18B.cft 에 「…」 글리프가 없다 → 맞춤 실패 폴백은 ASCII ".." (docs/15 §0 #7).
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

    (:testSupport)
    function fit(s as String, font as Graphics.FontDefinition, w as Number, id as Number) as String {
        calls++;
        return _fit(s, font, w, id);
    }

    (:device)
    function fit(s as String, font as Graphics.FontDefinition, w as Number, id as Number) as String {
        return _fit(s, font, w, id);
    }

    // IDs are namespaced by caller (exercise, list row or standalone field); the source is compared too
    // because one ID can describe changing detail text. w <= 255 (band maxW).
    function _fit(s as String, font as Graphics.FontDefinition, w as Number, id as Number) as String {
        var key = (id << 12) | ((font as Number) << 8) | w;
        for (var i = 0; i < SIZE; i++) {
            var current = _src[i];
            if (_key[i] == key && current != null && (current == s || current.equals(s))) {
                return _out[i] as String;
            }
        }
        var out = Graphics.fitTextToArea(s, font, w, Graphics.getFontHeight(font), true);
        if (out == null) { out = ".."; }
        var slot = _next;
        _next = (_next + 1) & 7;
        _src[slot] = s;
        _key[slot] = key;
        _out[slot] = out;
        return out;
    }
}
