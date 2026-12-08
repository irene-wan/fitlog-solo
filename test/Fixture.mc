import Toybox.Lang;

module Fixture {
    const EPOCH = RTC_MIN_EPOCH + 12345;
    const BAR = 0;
    const PIN = 59;
    const DB = 254;
    const ASSIST = 4;
    const TIMED = 5;
    const BODY = 6;
    const PLATE = 14;
    const WIRE = 12;   // Matrix 10lb 와이어 핀로드 (무게표 0)

    function catalog() as Boolean {
        var ids = [BAR, PIN, DB, ASSIST, TIMED, BODY, 7, PLATE, WIRE];
        var fl = [EQ_BARBELL, EQ_PIN, EQ_DUMBBELL, EQ_ASSISTED, EQ_TIMED | Catalog.F_UNIT_SEC, EQ_BODYWEIGHT,
            Catalog.F_TOMBSTONE, EQ_PLATE_HEAVY, EQ_PIN];
        var cat = new [Catalog.CAT_HDR + ids.size() * Catalog.CAT_REC]b;
        cat[0] = Catalog.CAT_SCHEMA;
        cat[1] = ids.size();
        for (var i = 0; i < ids.size(); i++) {
            var o = Catalog.CAT_HDR + i * Catalog.CAT_REC;
            cat[o + Catalog.C_EX] = ids[i];
            cat[o + Catalog.C_FLAGS] = fl[i];
            cat[o + Catalog.C_STEP] = (i == 1) ? 15 : 0;
            cat[o + Catalog.C_TABLE] = i == 8 ? 0 : NO_IDX;
            writeU16(cat, o + Catalog.C_MINKG, KG_UNSET);
            writeU16(cat, o + Catalog.C_MAXKG, KG_UNSET);
            writeU16(cat, o + 10, i == 4 ? 30 : 8);
            writeU16(cat, o + 12, i == 4 ? 60 : 12);
            cat[o + 14] = 30;
            for (var j = 16; j < 20; j++) { cat[o + j] = NO_IDX; }
        }
        var tv = [45, 90, 140, 180, 230, 270, 320, 360, 410, 450, 500, 540, 590, 640, 680, 730, 770, 820, 860, 910];
        var wt = new [2 + tv.size() * 2]b;
        wt[0] = 1;
        wt[1] = tv.size();
        for (var i = 0; i < tv.size(); i++) {
            writeU16(wt, 2 + i * 2, tv[i]);
        }
        var rt = [1, 1, 0, 2, BAR, 2, 8, 0, 12, 0, 30, 0x84, 3, TIMED, 1, 60, 0, 60, 0, 30, 0, 0]b;
        return Catalog.load(cat, wt) && Catalog.loadRoutines(rt);
    }

    function reset() as Void {
        catalog();
        Scheduler.useFake(0, EPOCH);
        Scheduler.sync();
        FitSink.fake = null;
        FitSink.fakeFault = null;
        FitSink.end(false);
        FitSink.fitWarn = false;
        FitSink.enabled = false;
        HrSource.fakeBpm = null;
        HrSource.wanted = false;
        HrSource.sync();
        HrSource.hrAlert = false;
        HrSource.hrBpm = 0;
        CardioEngine.state = 0;
        SessionCore.routineCandidate = null;
        Scheduler.reset();
        Scheduler.onTestSlot = null;
        writeU32(SessionCore.buf, SessionCore.H_GEN, 0);
        writeU32(SessionCore.buf, SessionCore.H_UID, 0);
        writeU16(SessionCore.buf, SessionCore.H_PIN_SEC, 0);
        SessionCore.initEmpty();
        writeU32(ProfileStore.buf, ProfileStore.P_GEN, 0);
        ProfileStore.initDefault(SeedMeta.SEED_REV, SeedMeta.BODY_KG_X10);
        DualAnchor.mode = ANCHOR_DUAL;
        SessionCore.evN = 0;
        Persistence.reset();
        Persistence.initHash();
        Persistence.fakeReadFailKey = -1;
        Scheduler.clearTask();
        Persistence.fakeValues = null;
        Persistence.fakeFailKey = -1;
        Persistence.fakeWrites = 0;
        Persistence.readFailed = false;
        Persistence.loaded = false;
        Persistence.available = false;
        Dispatcher.visible = false;
        Dispatcher.frameDrawn();
        Dispatcher.pendingKey = 0;
        Dispatcher.swallow = 0;
        ViewModel.depth = 0;
        ViewModel.home = 0;
        ViewModel.gate = 0;
        ViewModel._target = NO_IDX;
        InputAdapter.enabled = false;
        InputAdapter.cancel();
        Feedback.cancel();
        InputAdapter.abandoned = 0;
        InputAdapter.suppress = 0;
    }

    // 세션 시작 → PREP(또는 TIMED_PREP) + UiState 기본 stepIdx 동기화 (Dispatcher 경로와 동일).
    function start(ex as Number, kg as Number, reps as Number, n as Number) as Void {
        SessionCore.beginPrep(0, EPOCH);
        slot(ex, kg, reps, n);
        ready();
    }

    function ready() as Void {
        ViewModel.sync(PH_PREPARING, false, SessionCore.ready());
    }

    // PREP → IN_SET → 완료 (현재 draft 그대로).
    function doSet() as Number {
        SessionCore.dispatch(A_ENTER_SET, 0);
        return SessionCore.dispatch(A_COMPLETE_SET, 0);
    }

    // 직전 세션 기록 주입 (Planner 가 L2 에서 채우는 값과 동일 위치).
    function prev(s as Number, kg as Number, reps as Number) as Void {
        var f = SessionCore.slotByte(s, SessionCore.SR_FIRST);
        for (var i = f; i < f + SessionCore.slotByte(s, SessionCore.SR_NSETS); i++) {
            SessionCore.stSetPrevKg(i, kg);
            SessionCore.stSetPrevReps(i, reps);
        }
    }

    function slot(ex as Number, kg as Number, reps as Number, n as Number) as Number {
        var s = SessionCore.addSlot(ex, ex == TIMED ? reps : 8, ex == TIMED ? reps : 12, 30, BADGE_NEW, -25);
        for (var i = 0; i < n; i++) {
            SessionCore.appendSet(s, KIND_MAIN, kg, reps);
        }
        return s;
    }

    function at(ms as Number) as Void {
        Scheduler.useFake(ms, EPOCH + ms / 1000);
        Scheduler.sync();
    }

    function fakeStorage() as Void {
        Persistence.fakeValues = {} as Dictionary<Number, Object>;
    }

    function reload() as Number {
        Persistence.reset();
        writeU32(SessionCore.buf, SessionCore.H_GEN, 0);
        writeU16(SessionCore.buf, SessionCore.H_PIN_SEC, 0);
        SessionCore.initEmpty();
        writeU32(ProfileStore.buf, ProfileStore.P_GEN, 0);
        ProfileStore.initDefault(SeedMeta.SEED_REV, SeedMeta.BODY_KG_X10);
        Persistence._select(Persistence.read(3), 0, true);
        Persistence._select(Persistence.read(5), 1, true);
        Persistence._select(Persistence.read(1), 0, false);
        Persistence._select(Persistence.read(2), 1, false);
        var stored = Persistence.read(Persistence.L1_KEY);
        if (HistoryCodec.l1Valid(stored)) {
            Persistence.l1 = stored as ByteArray;
        }
        return SessionCore.restore();
    }

    function equal(a as ByteArray, b as ByteArray) as Boolean {
        if (a.size() != b.size()) { return false; }
        for (var i = 0; i < a.size(); i++) {
            if (a[i] != b[i]) { return false; }
        }
        return true;
    }
}
