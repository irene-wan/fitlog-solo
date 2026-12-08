// core/MathUtil.mc — FR55(API 3.4.2) 안전 정수 함수.
// Math.min/max/abs 는 API 6.0.3 이라 절대 사용 금지 (docs/10 §3.4).
import Toybox.Lang;

module MathUtil {
    function iMin(a as Number, b as Number) as Number {
        return (a < b) ? a : b;
    }

    function iMax(a as Number, b as Number) as Number {
        return (a > b) ? a : b;
    }

    function iAbs(a as Number) as Number {
        return (a < 0) ? -a : a;
    }

    function iClamp(v as Number, lo as Number, hi as Number) as Number {
        if (v < lo) {
            return lo;
        }
        return (v > hi) ? hi : v;
    }

    // b > 0. 올림 나눗셈 (음수 a는 0 방향 올림).
    function ceilDiv(a as Number, b as Number) as Number {
        if (a <= 0) {
            return -((-a) / b);
        }
        return (a + b - 1) / b;
    }

    // 정수 제곱근 (내림). 원형 현 폭 계산용.
    function isqrt(n as Number) as Number {
        if (n <= 0) {
            return 0;
        }
        var x = n;
        var y = (x + 1) / 2;
        while (y < x) {
            x = y;
            y = (x + n / x) / 2;
        }
        return x;
    }
}
