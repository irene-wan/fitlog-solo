// core/MathUtil.mc — FR55(API 3.4.2) 안전 정수 함수.
// Math.min/max/abs 는 API 6.0.3 이라 절대 사용 금지 (docs/10 §3.4).
import Toybox.Lang;

function minInt(a as Number, b as Number) as Number {
    return (a < b) ? a : b;
}

function maxInt(a as Number, b as Number) as Number {
    return (a > b) ? a : b;
}

function clampInt(v as Number, lo as Number, hi as Number) as Number {
    if (v < lo) {
        return lo;
    }
    return (v > hi) ? hi : v;
}

function ceilDiv(a as Number, b as Number) as Number {
    if (a <= 0) {
        return -((-a) / b);
    }
    return (a + b - 1) / b;
}
