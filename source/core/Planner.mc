// core/Planner.mc — Phase 1 스텁 (docs/09 P1: 확인된 동일 종목·단위의 최근값 또는 루틴값).
// 세션 시작(Warm) 시 루틴 항목마다 1회: L2 최신 회차(단위 일치 + 완료 1세트 이상)를 계획으로 복사하고
// 같은 회차로 세트별 SetPrevKg/SetPrevReps 쌍(직전 기록·Epley 앵커)을 채운다 → 운동 중 I/O 0회.
// 최근 회차가 전부 생략이면 루틴 기본값으로 돌아온다. warmupPins 고정 종목은 W1 을 맨 앞에 자동 삽입.
import Toybox.Lang;

module Planner {
    // 루틴 r 의 항목 k 를 슬롯으로 추가. 성공 시 슬롯 인덱스, 실패(용량) 시 -1.
    function planItem(r as Number, k as Number, l2 as ByteArray?) as Number {
        var ex = Catalog.itemEx(r, k);
        var nSets = Catalog.itemSets(r, k);
        var minR = Catalog.itemMin(r, k);
        var maxR = Catalog.itemMax(r, k);
        var rest5 = Catalog.itemRestSec(r, k) / 5;
        var timed = Catalog.isTimed(ex);
        var defKg = timed ? 0 : Catalog.itemStartKg(r, k);
        if (!Catalog.usesWeight(ex) && defKg == KG_UNSET) {
            defKg = 0;
        }
        var defReps = timed ? MathUtil.iClamp(minR, SEC_MIN, SEC_MAX) : MathUtil.iClamp(minR, 0, REPS_MAX);
        if (nSets > MAX_MAIN_PER_SLOT) {
            nSets = MAX_MAIN_PER_SLOT;
        }
        if (SessionStore.nSets() + nSets > MAX_SETS) {
            return -1;
        }

        // 히스토리 회차 선택
        var ro = -1;
        if (l2 != null && HistoryCodec.l2Valid(l2) && HistoryCodec.l2Count(l2) > 0) {
            var o = HistoryCodec.l2RecOff(l2, 0);
            var unitSec = (l2[o + HistoryCodec.R_CFG] & HistoryCodec.CFG_UNIT_SEC) != 0;
            if (unitSec == timed && HistoryCodec.l2DoneCount(l2, o) > 0) {
                ro = o;
            }
        }

        var badge = BADGE_NEW;
        var delta = 0;
        var firstKg = defKg;
        var firstReps = defReps;
        if (ro >= 0) {
            var h = l2 as ByteArray;
            var hk = _histSet(h, ro, 0);
            var hKg = Bytes.u16(h, hk);
            var hReps = Bytes.u16(h, hk + 2);
            firstKg = _planKg(ex, timed, hKg, defKg);
            firstReps = _planReps(timed, hReps, minR, maxR);
            if (firstKg != hKg && firstKg != KG_UNSET && hKg != KG_UNSET) {
                badge = BADGE_KG;
                delta = firstKg - hKg;
            } else if (firstReps != hReps) {
                badge = BADGE_REPS;
                delta = firstReps - hReps;
            } else {
                badge = BADGE_HOLD;
            }
        }
        var fl = badge | ((ro >= 0) ? SLF_FROM_HIST : 0);
        var s = SessionStore.addSlot(ex, minR, maxR, rest5, fl, delta);
        if (s < 0) {
            return -1;
        }
        var w = ProfileStore.warmPin(ex);
        if (w != 0 && !timed && Catalog.usesWeight(ex) && SessionStore.nSets() + nSets < MAX_SETS) {
            SessionStore.appendSet(s, KIND_WARMUP, w & 0xFFFF, w >> 16);
        }
        var hn = (ro >= 0) ? ((l2 as ByteArray)[ro + HistoryCodec.R_NSETS] & 0xFF) : 0;
        for (var j = 0; j < nSets; j++) {
            var pk = defKg;
            var pr = defReps;
            if (ro >= 0) {
                var h2 = l2 as ByteArray;
                var so = _histSet(h2, ro, j);
                pk = _planKg(ex, timed, Bytes.u16(h2, so), defKg);
                pr = _planReps(timed, Bytes.u16(h2, so + 2), minR, maxR);
            }
            var i = SessionStore.appendSet(s, KIND_MAIN, pk, pr);
            if (j < hn) {
                // 같은 세트의 (무게, 횟수) 쌍. 부팅 검증 범위 밖 무게(미설정 포함)는 쌍째 비워 계획값 폴백.
                var ho = HistoryCodec.l2SetOff(ro, j);
                var h3 = l2 as ByteArray;
                var hkg = Bytes.u16(h3, ho);
                if ((h3[ho + 6] & 0xFF) == HistoryCodec.L2_DONE && hkg <= Catalog.maxKg(ex)) {
                    SessionStore.stSetPrevKg(i, hkg);
                    SessionStore.stSetPrevReps(i, Bytes.u16(h3, ho + 2));
                }
            }
        }
        return s;
    }

    // 같은 인덱스의 완료 세트, 없으면 마지막 완료 세트의 오프셋.
    function _histSet(h as ByteArray, ro as Number, j as Number) as Number {
        var ns = h[ro + HistoryCodec.R_NSETS] & 0xFF;
        var last = -1;
        for (var k = 0; k < ns; k++) {
            var so = HistoryCodec.l2SetOff(ro, k);
            if ((h[so + 6] & 0xFF) == HistoryCodec.L2_DONE) {
                if (k == j) {
                    return so;
                }
                last = so;
            }
        }
        return last;
    }

    function _planKg(ex as Number, timed as Boolean, hKg as Number, defKg as Number) as Number {
        if (timed) {
            return 0;
        }
        if (!Catalog.usesWeight(ex)) {
            return (hKg == KG_UNSET) ? 0 : hKg;
        }
        return (hKg == KG_UNSET) ? defKg : hKg;
    }

    function _planReps(timed as Boolean, v as Number, minR as Number, maxR as Number) as Number {
        if (timed) {
            return MathUtil.iClamp(v, SEC_MIN, SEC_MAX);
        }
        var lo = MathUtil.iMax(minR, 1);
        var hi = MathUtil.iMax(lo, MathUtil.iMin(maxR, REPS_MAX));
        return MathUtil.iClamp(v, lo, hi);
    }
}
