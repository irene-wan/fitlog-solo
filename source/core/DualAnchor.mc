// core/DualAnchor.mc — 순수 O(1) draft 파생 + 정수 Epley 1RM (docs/10 §2-2, docs/08 §4-2 결정표).
// draft 는 저장하지 않는다. 입력 = (plan[i], manual 플래그·val[i], 오늘 앵커=slot.lastDone,
// 직전 세션 앵커=같은 세트의 SetPrevKg/SetPrevReps 쌍, 종목 메타, 전략, 체중).
// 패킹: kgX10(0..15) | repsSec(16..27, 12b) | hint(28..29) | isEpley(bit30), bit31 = 0 (부호 확장 없음).
import Toybox.Lang;

module DualAnchor {
    const EPLEY_BIT = 0x40000000;
    const REF_PLAN = 0;    // ref() 출처 (hint 필드 재사용): 계획값 폴백
    const REF_PREV = 1;    // 직전 세션 동일 세트
    const REF_TODAY = 2;   // 오늘 직전 완료 본세트(비이상치 미달)

    var mode as Number = ANCHOR_DUAL;   // 프로필 strategy 바이트 (실행 중 전환 가능)

    function pack(kg as Number, reps as Number, hint as Number) as Number {
        return (kg & 0xFFFF) | ((reps & 0xFFF) << 16) | ((hint & 3) << 28);
    }

    function kgOf(d as Number) as Number {
        return d & 0xFFFF;
    }

    function repsOf(d as Number) as Number {
        return (d >> 16) & 0xFFF;
    }

    function hintOf(d as Number) as Number {
        return (d >> 28) & 3;
    }

    function isEpley(d as Number) as Boolean {
        return (d & EPLEY_BIT) != 0;
    }

    // 정수 Epley: (refKg × refReps) → newKg 에서 같은 1RM 을 내는 횟수. 환산 불가면 0.
    function epley(ex as Number, refKg as Number, refReps as Number, newKg as Number) as Number {
        if (refKg == KG_UNSET || newKg == KG_UNSET || refReps <= 0) {
            return 0;
        }
        var r = refKg;
        var n = newKg;
        if (Catalog.isAssisted(ex)) {
            var body = ProfileStore.bodyX10();
            r = body - refKg;
            n = body - newKg;
        }
        if (r <= 0 || n <= 0) {
            return 0;
        }
        return MathUtil.iClamp((r * (30 + refReps) + n / 2) / n - 30, EPLEY_MIN, EPLEY_MAX);
    }

    // 세트 버퍼 u16 직접 읽기 (핫패스: SessionStore 접근자 3단 체인 대신 호출 0회 인라인과 같은 비용).
    // Epley 기준 앵커 (refKg, refReps, 출처). 오늘 비이상치 미달이면 오늘 앵커, 아니면 직전 세션, 없으면 계획.
    function ref(i as Number) as Number {
        var b = SessionStore.buf;
        var o = SessionStore.SET_OFF + i * SessionStore.SET_REC;
        var so = SessionStore.SLOT_OFF + (b[o] & 0xFF) * SessionStore.SLOT_REC;
        var p = b[so + SessionStore.SR_LASTDONE] & 0xFF;
        if (p != NO_IDX) {
            var po = SessionStore.SET_OFF + p * SessionStore.SET_REC;
            var aReps = (b[po + 10] & 0xFF) | ((b[po + 11] & 0xFF) << 8);
            var minR = (b[so + 6] & 0xFF) | ((b[so + 7] & 0xFF) << 8);
            if (aReps < ((b[po + 6] & 0xFF) | ((b[po + 7] & 0xFF) << 8)) && aReps >= MathUtil.iMax(3, minR / 2)) {
                return pack((b[po + 8] & 0xFF) | ((b[po + 9] & 0xFF) << 8), aReps, REF_TODAY);
            }
        }
        var k = SessionStore.PREVKG_OFF + i * 2;
        var r = SessionStore.PREVREPS_OFF + i * 2;
        var pk = (b[k] & 0xFF) | ((b[k + 1] & 0xFF) << 8);
        var pr = (b[r] & 0xFF) | ((b[r + 1] & 0xFF) << 8);
        if (pk != KG_UNSET && pr != PREV_NONE) {
            return pack(pk, pr, REF_PREV);
        }
        return pack((b[o + 4] & 0xFF) | ((b[o + 5] & 0xFF) << 8), (b[o + 6] & 0xFF) | ((b[o + 7] & 0xFF) << 8), REF_PLAN);
    }

    // 핫패스 (클릭·프레임마다 1회): 버퍼 직접 읽기 + 캐시된 WeightModel 격자. 의미는 v2.4 결정표 그대로.
    function derive(i as Number) as Number {
        var b = SessionStore.buf;
        var o = SessionStore.SET_OFF + i * SessionStore.SET_REC;
        var f = b[o + 1] & 0xFF;
        var vKg = (b[o + 8] & 0xFF) | ((b[o + 9] & 0xFF) << 8);
        var vReps = (b[o + 10] & 0xFF) | ((b[o + 11] & 0xFF) << 8);
        if ((f & SET_ST_MASK) != ST_PENDING) {
            return pack(vKg, vReps, HINT_NONE);
        }
        var so = SessionStore.SLOT_OFF + (b[o] & 0xFF) * SessionStore.SLOT_REC;
        var ex = b[so] & 0xFF;
        var timed = Catalog.isTimed(ex);
        var planKg = (b[o + 4] & 0xFF) | ((b[o + 5] & 0xFF) << 8);
        var planReps = (b[o + 6] & 0xFF) | ((b[o + 7] & 0xFF) << 8);
        var isMainSet = (f & SET_KIND_MASK) == 0;
        var p = isMainSet ? (b[so + SessionStore.SR_LASTDONE] & 0xFF) : NO_IDX;   // 웜업·드롭은 앵커 없음 (I6)
        var manualKg = (f & SF_MANUAL_KG) != 0;

        var minR = (b[so + 6] & 0xFF) | ((b[so + 7] & 0xFF) << 8);
        var po = SessionStore.SET_OFF + (p == NO_IDX ? 0 : p) * SessionStore.SET_REC;
        var aReps = p == NO_IDX ? 0 : ((b[po + 10] & 0xFF) | ((b[po + 11] & 0xFF) << 8));
        var aKg = p == NO_IDX ? KG_UNSET : ((b[po + 8] & 0xFF) | ((b[po + 9] & 0xFF) << 8));
        var outlier = p != NO_IDX && aReps < MathUtil.iMax(3, minR / 2);

        // ① 중량: 앵커의 계획→실제 격자 이동을 전파. 같은 계획이면 실제값 직접 상속(격자 밖 오차 0).
        // auto = 수동 조정 전 이 세트의 자동 중량 (Epley 분기 기준, 피라미드에서 오늘 실측과 다를 수 있다).
        var auto = planKg;
        if (p != NO_IDX && !timed) {
            var aPlan = (b[po + 4] & 0xFF) | ((b[po + 5] & 0xFF) << 8);
            auto = (planKg == aPlan) ? aKg : WeightModel.offset(ex, planKg, WeightModel.stepDelta(ex, aPlan, aKg));
            if (outlier && WeightModel.easier(ex, planKg, auto)) {
                auto = planKg;
            }
        }
        var kg = manualKg ? vKg : auto;

        // ② 횟수: 수동 > 중량 수동 변경 Epley > 이상치 보호 > 동일 중량 미달 > 초과 달성(Dual)
        if ((f & SF_MANUAL_REPS) != 0) {
            return pack(kg, vReps, HINT_NONE);
        }
        if (!isMainSet || timed || mode == ANCHOR_OFF) {
            return pack(kg, planReps, HINT_NONE);
        }
        var dual = (mode == ANCHOR_DUAL);
        if (manualKg && kg != auto) {
            var r = ref(i);
            var e = epley(ex, r & 0xFFFF, (r >> 16) & 0xFFF, kg);
            return (e > 0) ? (pack(kg, e, HINT_NONE) | EPLEY_BIT) : pack(kg, planReps, HINT_NONE);
        }
        var reps = planReps;
        var hint = HINT_NONE;
        if (p != NO_IDX) {
            var hv = Catalog.isAssisted(ex) ? HINT_MORE_ASSIST : HINT_LESS_WEIGHT;
            if (outlier) {
                if (dual) {
                    hint = hv;   // 자동 하향 전파 억제, 힌트만 비침습 표시
                }
            } else if (kg == aKg && aReps < planReps) {
                reps = aReps;
                if (dual && (aReps < 5 || aReps <= minR - 2)) {
                    hint = hv;
                }
            } else if (dual && kg == aKg && aReps >= ((b[po + 6] & 0xFF) | ((b[po + 7] & 0xFF) << 8)) + 2) {
                reps = MathUtil.iMin((b[so + 8] & 0xFF) | ((b[so + 9] & 0xFF) << 8), MathUtil.iMax(planReps, aReps - 1));
            }
        }
        return pack(kg, reps, hint);
    }

    // 「N회 추천」 기준선 = 수동 횟수를 무시한 derive. 수동 중량은 반영하므로 무게를 바꿀 때만 Epley 로 다시 계산되고,
    // 기록 횟수 UP/DOWN 에는 움직이지 않는다. derive 복제 대신 flags 의 수동 횟수 비트를 호출 동안만 내린다 (할당·I/O 0).
    function recommend(i as Number) as Number {
        var b = SessionStore.buf;
        var o = SessionStore.SET_OFF + i * SessionStore.SET_REC + 1;
        var f = b[o] & 0xFF;
        b[o] = f & ~SF_MANUAL_REPS;
        var d = derive(i);
        b[o] = f;
        return d;
    }
}
