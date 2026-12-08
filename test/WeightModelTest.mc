import Toybox.Lang;
import Toybox.Test;

module WeightModelTest {
    (:test, :suiteA)
    function sparseCatalog(logger as Test.Logger) as Boolean {
        if (!Fixture.catalog() || Catalog.dense(0) != 0 || Catalog.dense(59) != 1
            || Catalog.dense(254) != 2 || Catalog.dense(255) != NO_IDX || Catalog.exists(7)
            || Catalog.equip(Fixture.PLATE) != EQ_PLATE_HEAVY) { return false; }
        var base = Bytes.clone(Catalog._cat);
        var wt = Catalog._wt;   // 정상 무게표로 재로드 가능 → 아래 실패는 각 결함 자체가 원인
        if (Catalog.load(base, [1, 0]b) || Catalog.tableId(Fixture.WIRE) != NO_IDX || !Catalog.load(Bytes.clone(base), wt)
            || Catalog.tableId(Fixture.WIRE) != 0 || Catalog.tblKg(0, 19) != 910) { return false; }
        var cat = Bytes.clone(base);
        cat[Catalog.CAT_HDR + Catalog.C_FLAGS] = 7;   // equip 7 = 미정의
        if (Catalog.load(cat, wt)) { return false; }
        cat = Bytes.clone(base);
        cat[Catalog.CAT_HDR] = 255;
        return !Catalog.load(cat, wt) && Catalog.dense(255) == NO_IDX;
    }

    // 기구별 3단 순환 (W2C) + SCR_WORK 최소단위 고정.
    (:test, :suiteA)
    function cycleStepsAndMinStep(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var B = Fixture.BAR;
        var L = Fixture.PLATE;
        var D = Fixture.DB;
        var W = Fixture.WIRE;
        // barbell: 빈봉 20kg 바닥 · ±5 → ±10 → ±2.5, 기록 고정 ±2.5
        if (WeightModel.step(B, 900, 1, 0, false) != 950 || WeightModel.step(B, 900, 1, 1, false) != 1000
            || WeightModel.step(B, 900, 1, 2, false) != 925 || WeightModel.step(B, 900, -1, 1, false) != 800
            || WeightModel.step(B, 900, 1, 1, true) != 925 || WeightModel.step(B, 200, -1, 0, false) != 200
            || Catalog.minKg(B) != 200) { return false; }
        // plate_heavy: ±10 → ±5 → ±2.5, 기록 고정 ±2.5, 범위 0~500kg
        if (WeightModel.step(L, 1000, 1, 0, false) != 1100 || WeightModel.step(L, 1000, 1, 1, false) != 1050
            || WeightModel.step(L, 1000, 1, 2, false) != 1025 || WeightModel.step(L, 1000, -1, 0, false) != 900
            || WeightModel.step(L, 1000, 1, 0, true) != 1025 || WeightModel.step(L, 4950, 1, 0, false) != 5000
            || Catalog.presetMax(EQ_PLATE_HEAVY) != 5000 || Catalog.stepX10(L) != 25) { return false; }
        // pin (격자 1.5kg 오버라이드): ±5 → ±10 → ±1 목표를 진행 방향 합법 스냅, 최소 1칸
        if (WeightModel.step(Fixture.PIN, 150, 1, 0, false) != 195 || WeightModel.step(Fixture.PIN, 150, 1, 1, false) != 240
            || WeightModel.step(Fixture.PIN, 150, 1, 2, false) != 165 || WeightModel.step(Fixture.PIN, 150, 1, 0, true) != 165) {
            return false;
        }
        // dumbbell 균등 1kg: 13→14→…→18 (17.5 없음) · ±2 13→15→17 · ±5 13→18→23 · 1~60kg
        var k = 130;
        for (var i = 0; i < 5; i++) {
            var n = WeightModel.step(D, k, 1, 0, false);
            if (n != k + 10) { return false; }
            k = n;
        }
        if (WeightModel.step(D, 130, 1, 1, false) != 150 || WeightModel.step(D, 150, 1, 1, false) != 170
            || WeightModel.step(D, 130, 1, 2, false) != 180 || WeightModel.step(D, 180, 1, 2, false) != 230
            || WeightModel.step(D, 150, 1, 2, false) != 200 || WeightModel.step(D, 180, -1, 2, false) != 130
            || WeightModel.step(D, 130, 1, 2, true) != 140 || WeightModel.step(D, 10, -1, 0, false) != 10
            || WeightModel.step(D, KG_UNSET, 1, 0, false) != 10 || WeightModel.step(D, 600, 1, 2, false) != 600) {
            return false;
        }
        // Matrix 10lb 와이어 핀: 1칸 → 2칸 → 3칸, 격자 밖 39/41.3 은 실제 핀 구멍으로
        k = 45;
        for (var i = 0; i < 19; i++) {
            k = WeightModel.step(W, k, 1, 0, false);
        }
        if (k != 910 || WeightModel.step(W, 910, 1, 0, false) != 910 || WeightModel.step(W, 45, 1, 1, false) != 140
            || WeightModel.step(W, 45, 1, 2, false) != 180 || WeightModel.step(W, 360, 1, 0, false) != 410
            || WeightModel.step(W, 360, -1, 0, false) != 320 || WeightModel.step(W, 230, 1, 2, true) != 270
            || WeightModel.step(W, 390, 1, 0, false) != 410 || WeightModel.step(W, 390, -1, 0, false) != 360
            || WeightModel.step(W, 413, 1, 0, false) != 450 || WeightModel.step(W, 413, -1, 0, false) != 410) {
            return false;
        }
        // timed 5 → 10 → 1초 · bodyweight 비활성 · assisted ±5 → ±10 → ±2.5
        return Catalog.cycleStep(EQ_TIMED, 0) == 5 && Catalog.cycleStep(EQ_TIMED, 1) == 10 && Catalog.cycleStep(EQ_TIMED, 2) == 1
            && WeightModel.step(Fixture.BODY, 0, 1, 0, false) == 0
            && WeightModel.step(Fixture.ASSIST, 400, 1, 0, false) == 450
            && WeightModel.step(Fixture.ASSIST, 400, 1, 1, false) == 500
            && WeightModel.step(Fixture.ASSIST, 400, 1, 2, false) == 425
            && WeightModel.easier(Fixture.ASSIST, 400, 425) && !WeightModel.easier(Fixture.ASSIST, 400, 375)
            && WeightModel.defaultStepIdx(B, KG_UNSET) == 1 && WeightModel.defaultStepIdx(B, 0) == 1
            && WeightModel.defaultStepIdx(B, 900) == 0 && WeightModel.defaultStepIdx(Fixture.PIN, KG_UNSET) == 0
            && WeightModel.defaultStepIdx(D, KG_UNSET) == 0 && WeightModel.defaultStepIdx(L, KG_UNSET) == 0
            && WeightModel.defaultStepIdx(Fixture.TIMED, 0) == 0;
    }

    (:test, :suiteA)
    function unsetAndOffGrid(logger as Test.Logger) as Boolean {
        Fixture.reset();
        return WeightModel.step(Fixture.BAR, KG_UNSET, 1, 1, false) == 200
            && WeightModel.step(Fixture.BAR, KG_UNSET, -1, 1, false) == KG_UNSET
            && WeightModel.step(Fixture.BAR, 413, -1, 0, true) == 400
            && WeightModel.step(Fixture.BAR, 413, 1, 0, true) == 425
            && WeightModel.step(Fixture.BAR, 413, 1, 0, false) == 450
            && WeightModel.step(Fixture.BAR, 3001, 1, 0, false) == 3001
            && WeightModel.step(Fixture.BAR, 0, -1, 0, false) == 0
            && WeightModel.step(Fixture.BAR, 0, 1, 0, false) == 200
            && WeightModel.nearest(Fixture.BAR, 540) == 550
            && WeightModel.nearest(Fixture.DB, 135) == 130;
    }

    // 현실 웜업 처방 (docs/10 §2-3) + 유효 부하.
    (:test, :suiteC)
    function warmupSpecs(logger as Test.Logger) as Boolean {
        Fixture.reset();
        var R = 1 << 16;
        return WeightModel.warmupSpec(Fixture.BAR, 400) == 200 + 12 * R
            && WeightModel.warmupSpec(Fixture.BAR, 450) == 200 + 12 * R
            && WeightModel.warmupSpec(Fixture.BAR, 600) == 300 + 10 * R
            && WeightModel.warmupSpec(Fixture.BAR, 925) == 450 + 10 * R
            && WeightModel.warmupSpec(Fixture.PLATE, 1000) == 500 + 12 * R
            && WeightModel.warmupSpec(Fixture.PLATE, 1500) == 800 + 12 * R
            && WeightModel.warmupSpec(Fixture.PLATE, 150) == 100 + 12 * R
            && WeightModel.warmupSpec(Fixture.PIN, 500) == 255 + 12 * R
            && WeightModel.warmupSpec(Fixture.PIN, 60) == 45 + 12 * R
            && WeightModel.warmupSpec(Fixture.DB, 200) == 110 + 12 * R
            && WeightModel.warmupSpec(Fixture.WIRE, 500) == 230 + 12 * R
            && WeightModel.warmupSpec(Fixture.ASSIST, 400) == 500 + 10 * R
            && WeightModel.warmupSpec(Fixture.ASSIST, 1450) == 1500 + 10 * R
            && WeightModel.warmupSpec(Fixture.BODY, 0) == 0
            && WeightModel.warmupSpec(Fixture.TIMED, 0) == 0
            && WeightModel.warmupSpec(Fixture.BAR, KG_UNSET) == 0
            && WeightModel.effLoad(Fixture.ASSIST, 400, 630) == 230
            && WeightModel.effLoad(Fixture.BAR, 400, 630) == 400;
    }
}
