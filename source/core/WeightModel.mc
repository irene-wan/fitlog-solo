// core/mc — 균등 격자(min + k·step) / 비균등 무게표 / 보조 중량 / KG_UNSET (docs/10 §2-1).
// 3단 단위 순환 · SCR_WORK 최소단위 고정 · 현실 웜업 처방 · 유효 부하. 모든 값은 kg×10 정수.
// W2D: 종목이 바뀔 때 표의 오프셋만 캐시하고, 클릭마다 정수 산술 O(1)
// (무게표는 이진 탐색 ≤5회). run3 실측: 이전 구현은 Catalog 접근자 체인 ~230회 호출 = 중량 탭당 ~120ms.
import Toybox.Lang;

module Catalog {
    var _gEx = -1;                        // 캐시된 종목
    var _gRev = -1;                       // rev (재적재 감지)
    var _gTbl as ByteArray? = null;
    var _gOff = 0;   // 무게표 kg×10 (엄격 오름차순), 균등 격자면 null
    var _gMin = 0;
    var _gStep = 0;
    var _gMax = 0;                        // 최대 합법 인덱스
    var _gEq = EQ_BODYWEIGHT;

    function _g(ex as Number) as Void {
        if (ex == _gEx && _gRev == rev) {
            return;
        }
        _gEx = ex;
        _gRev = rev;
        _gEq = equip(ex);
        var t = fieldByte(ex, C_TABLE, NO_IDX);
        if (t != NO_IDX) {
            _gTbl = _wt;
            _gOff = _wtOff[t];
            _gMax = _wtLen[t] - 1;
        } else {
            _gTbl = null;
            _gMin = minKg(ex);
            _gStep = stepX10(ex);
            _gMax = (_gStep <= 0) ? 0 : (maxKg(ex) - _gMin) / _gStep;
        }
    }

    // ---- 캐시된 격자 위 O(1) 원시 연산 (_g 이후에만) ------------------------------------
    function _at(i as Number) as Number {
        if (i < 0) {
            i = 0;
        } else if (i > _gMax) {
            i = _gMax;
        }
        var t = _gTbl;
        if (t == null) { return _gMin + i * _gStep; }
        var o = _gOff + (i << 1);
        return t[o] | (t[o + 1] << 8);
    }

    // Return the outer index (-1 or max+1) when there is no legal weight in that direction.
    function _bound(kg as Number, ceil as Boolean) as Number {
        var t = _gTbl;
        if (t != null) {
            var lo = 0;
            var hi = _gMax + 1;
            var last = ceil ? kg - 1 : kg;
            while (lo < hi) {
                var mid = (lo + hi) >> 1;
                var o = _gOff + (mid << 1);
                if ((t[o] | (t[o + 1] << 8)) <= last) {
                    lo = mid + 1;
                } else {
                    hi = mid;
                }
            }
            return ceil ? lo : lo - 1;
        }
        if (_gStep <= 0) { return ceil ? _gMax + 1 : -1; }
        if (kg <= _gMin) { return !ceil && kg < _gMin ? -1 : 0; }
        var delta = kg - _gMin;
        if (ceil) { return (delta + _gStep - 1) / _gStep; }
        var idx = delta / _gStep;
        return idx < _gMax ? idx : _gMax;
    }

    // ---- 공개 API -------------------------------------------------------------------
    // 합법 격자 인덱스 상한 (균등 격자 = (max-min)/step, 표 = L-1).
    // 격자 밖 값(예: 41.3)에서 출발하는 ±n칸: +는 올림 격자, -는 내림 격자 기준.
    //   41.3 +1 → 42.5,  41.3 -1 → 40.0,  42.5 +1 → 45.0.
    function _offset(kg as Number, n as Number) as Number {
        if (kg == KG_UNSET || n == 0) { return kg; }
        var up = n > 0;
        var i = _bound(kg, up);
        if (_at(i) != kg) { n += up ? -1 : 1; }
        return _at(i + n);
    }

    // 계획 간 방향 보존 이월: 직전 계획 aPlan→실제 aKg 의 칸 이동(최소 1칸)을 새 계획 kg 에 옮긴다.
    function carry(ex as Number, kg as Number, aPlan as Number, aKg as Number) as Number {
        if (aPlan == KG_UNSET || aKg == KG_UNSET || aPlan == aKg) {
            return kg;
        }
        _g(ex);
        return _offset(kg, aKg > aPlan ? maxInt(1, _bound(aKg, false) - _bound(aPlan, false))
            : -maxInt(1, _bound(aPlan, true) - _bound(aKg, true)));
    }

    // 준비·휴식 기본 stepIdx: 미설정(KG_UNSET)·0kg 바벨은 ±10(1), 그 외 순환 첫 칸(0).
    function defaultStepIdx(ex as Number, kg as Number) as Number {
        return ((kg == KG_UNSET || kg == 0) && equip(ex) == EQ_BARBELL) ? 1 : 0;
    }

    // 중량 이동. dir = ±1, stepIdx = 3단 순환 위치, minStep = SCR_WORK 최소단위 강제(ARG_MIN_STEP).
    //   무게표: 1/2/3칸 · 균등 격자(덤벨 포함): cycleStep 목표를 진행 방향으로 합법 스냅(최소 1칸 이동).
    //   KG_UNSET: UP = 첫 유효 중량, DOWN = 그대로(증가 금지). 결과가 cur 와 같으면 변화 없음.
    function step(ex as Number, cur as Number, dir as Number, stepIdx as Number, minStep as Boolean) as Number {
        if (dir == 0) {
            return cur;
        }
        _g(ex);
        if (_gEq == EQ_TIMED || _gEq == EQ_BODYWEIGHT) {
            return cur;
        }
        if (cur == KG_UNSET) {
            if (dir < 0) { return KG_UNSET; }
            var first = _bound(1, true);   // 첫 양의 유효 중량
            return _at(first > _gMax ? 0 : first);
        }
        var useCycle = !minStep && _gTbl == null;
        var up = dir > 0;
        var v = _offset(cur, minStep || useCycle ? dir : dir * (stepIdx + 1));
        if (useCycle) {
            // The uniform grid snaps the requested delta and advances at least one legal step.
            var tgt = cur + dir * cycleStep(_gEq, stepIdx);
            var snap = _at(_bound(tgt, !up));
            v = up ? maxInt(v, snap) : minInt(v, snap);
        }
        return up ? maxInt(v, cur) : minInt(v, cur);
    }

    // 현실 웜업 처방 (docs/10 §2-3). 반환 = kgX10 | (reps << 16), 숨김(맨몸·시간·미설정)이면 0.
    //   barbell ≤45kg 빈봉 20×12, >45kg 50% 5kg 반올림×10 · plate_heavy 50% 10kg 반올림×12(최소 10kg)
    //   pin 50% 5kg 반올림×12(최소 5kg) · dumbbell 55% 1kg 최근접×12 · assisted +10kg×10(최대 150kg)
    function warmupSpec(ex as Number, main as Number) as Number {
        var eq = equip(ex);
        if (main == KG_UNSET || main <= 0 || eq == EQ_BODYWEIGHT || eq == EQ_TIMED) {
            return 0;
        }
        if (eq == EQ_DUMBBELL) {
            return nearestScaled(ex, main * 55, 100) | (12 << 16);
        }
        var kg = ((main + 50) / 100) * 50;
        var reps = 12;
        if (eq == EQ_BARBELL) {
            if (main <= 450) { kg = 200; } else { reps = 10; }
        } else if (eq == EQ_PLATE_HEAVY) {
            kg = maxInt(100, ((main + 100) / 200) * 100);
        } else if (eq == EQ_PIN) {
            kg = maxInt(50, kg);
        } else {
            kg = minInt(1500, main + 100);
            reps = 10;
        }
        return nearest(ex, kg) | (reps << 16);
    }

    // Epley 유효 부하: 보조 중량은 체중 − 보조 (값이 클수록 쉬움).
    (:testSupport)
    function effLoad(ex as Number, kg as Number, bodyX10 as Number) as Number {
        if (kg == KG_UNSET) {
            return 0;
        }
        return isAssisted(ex) ? (bodyX10 - kg) : kg;
    }

    // W1 등: 목표값의 합법 격자 최근접 (동률 시 낮은 값).
    function nearest(ex as Number, kg as Number) as Number {
        return nearestScaled(ex, kg, 1);
    }

    function nearestScaled(ex as Number, target as Number, scale as Number) as Number {
        _g(ex);
        var f = _bound(target / scale, false);
        if (f < 0) {
            return _at(0);
        }
        var a = _at(f);
        if (a * scale == target || f >= _gMax) {
            return a;
        }
        var b = _at(f + 1);
        return ((b * scale - target) < (target - a * scale)) ? b : a;
    }

    // 사용자가 '쉬운 쪽'으로 바꿨는가 (보조 중량은 숫자가 클수록 쉬움).
    function easier(ex as Number, fromKg as Number, toKg as Number) as Boolean {
        if (fromKg == KG_UNSET || toKg == KG_UNSET) {
            return false;
        }
        return isAssisted(ex) ? (toKg > fromKg) : (toKg < fromKg);
    }
}
