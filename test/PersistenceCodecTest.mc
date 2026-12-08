import Toybox.Lang;
import Toybox.Test;

module PersistenceCodecTest {
    (:test, :suiteB)
    // schema 2 (해시 훅 없음): 1,232B CRC-16 폴백 레코드.
    function sessionValidation(logger as Test.Logger) as Boolean {
        Fixture.reset();
        SessionStore.hasher = null;
        Fixture.start(Fixture.BAR, 900, 8, 2);
        SessionStore.p32(SessionStore.H_GEN, 5);
        var b = _legacyImage();
        if (b.size() != SessionStore.LEN_CRC || SessionStore.validate(b, 1) != SessionStore.V_OK
            || SessionStore.validate(b, 0) != SessionStore.V_PARITY || SessionStore.validate([0]b, 0) != SessionStore.V_LEN
            || SessionStore.validate("x", 0) != SessionStore.V_TYPE || SessionStore.slBadge(0) != -25) { return false; }
        b[0] = 0;
        if (SessionStore.validate(b, 1) != SessionStore.V_MAGIC) { return false; }
        b[0] = SessionStore.MAGIC0;
        b[SessionStore.H_SCHEMA] = SessionStore.SCHEMA + 1;
        if (SessionStore.validate(b, 1) != SessionStore.V_FUTURE) { return false; }
        b[SessionStore.H_SCHEMA] = SessionStore.SCHEMA_CRC;
        b[950] = 255;
        if (SessionStore.validate(b, 1) != SessionStore.V_CRC) { return false; }
        b[950] = 0xFF;
        // SetPrevReps 범위 (횟수 ≤ 99, 없음 = 0xFFFF) · 구 schema 1 (992B) 거절
        var c = Bytes.clone(b);
        Bytes.put16(c, SessionStore.PREVREPS_OFF + 2, 100);
        Bytes.put16(c, SessionStore.H_CRC, SessionStore.crcOf(c));
        if (SessionStore.validate(c, 1) != SessionStore.V_BOUNDS) { return false; }
        Bytes.put16(c, SessionStore.PREVREPS_OFF + 2, 99);
        Bytes.put16(c, SessionStore.H_CRC, SessionStore.crcOf(c));
        if (SessionStore.validate(c, 1) != SessionStore.V_OK || SessionStore.validate(new [992]b, 1) != SessionStore.V_LEN) {
            return false;
        }
        b[SessionStore.H_CURSET] = 255;
        Bytes.put16(b, SessionStore.H_CRC, SessionStore.crcOf(b));
        return SessionStore.validate(b, 1) == SessionStore.V_BOUNDS;
    }

    // schema 3: 1,240B 를 복사 없이 네이티브 SHA-256 태그로 봉인. 정규화된 CRC 칸·본문·태그 끝 바이트 변조 거절.
    (:test, :suiteB)
    function sha256Seal(logger as Test.Logger) as Boolean {
        Fixture.reset();
        if (!Persistence.initHash()) { return false; }
        Fixture.start(Fixture.BAR, 900, 8, 2);
        SessionStore.p32(SessionStore.H_GEN, 5);
        SessionStore.seal();
        var b = Bytes.clone(SessionStore.buf);
        if (b.size() != SessionStore.TAG_OFF + 8 || b[SessionStore.H_SCHEMA] != 3 || SessionStore.validate(b, 1) != SessionStore.V_OK) {
            return false;
        }
        var offs = [SessionStore.H_CRC, 620, SessionStore.LEN - 1];
        for (var i = 0; i < 3; i++) {
            b[offs[i]] ^= 1;
            if (SessionStore.validate(b, 1) != SessionStore.V_CRC) { return false; }
            b[offs[i]] ^= 1;
        }
        // 검증은 태그를 원복한다: 같은 배열이 다시 통과하고 활성 버퍼와 바이트 동일.
        return SessionStore.validate(b, 1) == SessionStore.V_OK && Fixture.equal(b, SessionStore.buf);
    }

    (:suiteB)
    function _legacyImage() as ByteArray {
        var b = SessionStore.buf.slice(0, SessionStore.LEN_CRC);
        b[SessionStore.H_SCHEMA] = SessionStore.SCHEMA_CRC;
        Bytes.put16(b, SessionStore.H_LEN, SessionStore.LEN_CRC);
        Bytes.put16(b, SessionStore.H_CRC, SessionStore.crcOf(b));
        return b;
    }

    // schema 2 gen1 → 해시 활성 후 다음 세대만 schema 3 로 기록(직전 슬롯 보존) → 혼재 중 최신 세대 채택,
    // 새 슬롯 손상 시 schema 2 로 복귀, 해시 초기화 실패 + schema 3 존재 시 잠금·쓰기 0.
    (:test, :suiteB)
    function schemaMigration(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        SessionStore.hasher = null;
        Fixture.start(Fixture.BAR, 900, 8, 2);
        SessionStore.p32(SessionStore.H_GEN, 1);
        var old = _legacyImage();
        Persistence.write(2, old);
        Persistence.initHash();
        Fixture.reload();
        SessionCore.dispatch(A_ADJ_REPS, 1);
        Persistence.dirty = true;
        Persistence.step();
        var neu = Preloader.read(1) as ByteArray;
        if (old.size() != SessionStore.LEN_CRC || neu.size() != SessionStore.LEN
            || !Fixture.equal(Preloader.read(2) as ByteArray, old)) { return false; }
        Fixture.reload();
        if (SessionStore.gen() != 2 || DualAnchor.repsOf(SessionCore.draft()) != 9) { return false; }
        neu[620] ^= 1;
        Fixture.reload();
        if (SessionStore.gen() != 1 || DualAnchor.repsOf(SessionCore.draft()) != 8) { return false; }
        neu[620] ^= 1;
        SessionStore.hasher = null;
        Fixture.reload();
        var writes = Persistence.fakeWrites;
        Persistence.dirty = true;
        Persistence.step();
        return Persistence.sessionLocked && Persistence.fakeWrites == writes;
    }

    (:test, :suiteB)
    function abDamageAndDiscard(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        Persistence.dirty = true;
        Persistence.step();
        SessionCore.dispatch(A_ADJ_REPS, 1);
        Persistence.dirty = true;
        Persistence.step();
        var a = Preloader.read(1) as ByteArray;
        var b = Preloader.read(2) as ByteArray;
        var validA = Bytes.clone(a);
        var validB = Bytes.clone(b);
        a[a.size() - 1] = 0;   // 끝 바이트 (schema 3 태그 / schema 2 미사용 SetPrevReps 0xFF) 손상
        Fixture.reload();
        if (SessionStore.gen() != 1 || DualAnchor.repsOf(SessionCore.draft()) != 8) { return false; }
        Persistence.write(1, validA);
        b[b.size() - 1] = 0;
        Fixture.reload();
        if (SessionStore.gen() != 2 || DualAnchor.repsOf(SessionCore.draft()) != 9) { return false; }
        Persistence.write(2, validB);
        Lifecycle.action(A_DISCARD_SESSION, 0);
        Persistence.fakeFailKey = 2;
        Persistence.step();
        if (!Persistence.discarding || SessionStore.kind() == SK_EMPTY || Persistence.error != Persistence.ERR_FULL) {
            return false;
        }
        Persistence.fakeFailKey = -1;
        Persistence.step();
        Fixture.reload();
        return SessionStore.kind() == SK_EMPTY && SessionStore.gen() == 3;
    }

    (:test, :suiteB)
    function historyWidths(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.TIMED, 0, 300, 4);
        var pattern = [254, 255, 256, 300];
        for (var i = 0; i < pattern.size(); i++) {
            SessionStore.stSetStatus(i, ST_DONE);
            SessionStore.stSetVal(i, 0, pattern[i]);
        }
        var l2 = HistoryCodec.upsert(null, 0, Fixture.EPOCH) as ByteArray;
        if (!HistoryCodec.l2Valid(l2) || l2.size() != 2 + 15 + 4 * 7) { return false; }
        for (var j = 0; j < pattern.size(); j++) {
            if (Bytes.u16(l2, HistoryCodec.l2SetOff(2, j) + 2) != pattern[j]) { return false; }
        }
        var l1 = HistoryCodec.l1Empty(SeedMeta.SEED_REV);
        HistoryCodec.l1Update(l1, Fixture.TIMED, l2);
        return l1.size() == 4 + Catalog.count() * 9 && HistoryCodec.l1Valid(l1)
            && Bytes.u16(l1, HistoryCodec.l1Find(l1, Fixture.TIMED) + HistoryCodec.E_TOPREPS) == 300
            && Fixture.equal(l2, HistoryCodec.upsert(l2, 0, Fixture.EPOCH) as ByteArray);
    }

    (:test, :suiteB)
    function finishPowerLossBoundaries(logger as Test.Logger) as Boolean {
        for (var cut = 0; cut <= 7; cut++) {
            Fixture.reset();
            Fixture.fakeStorage();
            SessionCore.beginPrep(0, Fixture.EPOCH);
            Fixture.slot(Fixture.BAR, 900, 8, 2);
            Fixture.slot(Fixture.DB, 150, 8, 2);
            Fixture.ready();
            Fixture.doSet();
            Persistence.dirty = true;
            Persistence.step();
            SessionCore.dispatch(A_FINISH_SESSION, 0);
            for (var i = 0; i < cut; i++) { Persistence.step(); }
            Fixture.reload();
            if (cut == 0) {
                if (SessionCore.phase() != PH_REST_RUNNING || Preloader.history(Fixture.BAR) != null) { return false; }
                SessionCore.dispatch(A_FINISH_SESSION, 0);
            }
            for (var pass = 0; pass < 20 && Persistence.busy(); pass++) { Persistence.step(); }
            Fixture.reload();
            var a = Preloader.history(Fixture.BAR);
            var b = Preloader.history(Fixture.DB);
            if (SessionStore.kind() != SK_EMPTY || a == null || b == null || HistoryCodec.l2Count(a) != 1
                || HistoryCodec.l2Count(b) != 1 || HistoryCodec.l2DoneCount(a, 2) != 1
                || HistoryCodec.l2DoneCount(b, 2) != 0
                || HistoryCodec.l1Flags(Persistence.l1, Fixture.DB) != HistoryCodec.LF_ALL_SKIPPED) {
                logger.debug("Power cut pass " + cut);
                return false;
            }
        }
        return true;
    }

    (:test, :suiteB)
    function pinIntentAndProfileRecovery(logger as Test.Logger) as Boolean {
        for (var cut = 0; cut < 4; cut++) {
            Fixture.reset();
            Fixture.fakeStorage();
            Fixture.start(Fixture.BAR, 900, 8, 2);
            Persistence.dirty = true;
            Persistence.step();
            SessionCore.dispatch(A_REST_PIN, 180);
            for (var i = 0; i < cut; i++) { Persistence.step(); }
            Fixture.reload();
            if (cut == 0) {
                if (ProfileStore.pinRest(Fixture.BAR) != 0 || SessionStore.slRestSec(0) != 150) { return false; }
                SessionCore.dispatch(A_REST_PIN, 180);
            }
            for (var pass = 0; pass < 5 && Persistence.pending(); pass++) { Persistence.step(); }
            Fixture.reload();
            if (SessionStore.h8(SessionStore.H_PIN_SLOT) != NO_IDX || ProfileStore.pinRest(Fixture.BAR) != 180
                || SessionStore.slRestSec(0) != 180 || ProfileStore.gen() != 1) { return false; }
            var profile = Preloader.read(5) as ByteArray;
            if (ProfileStore.validate(profile, 1) != SessionStore.V_OK || ProfileStore.validate(profile, 0) != SessionStore.V_PARITY) {
                return false;
            }
            ProfileStore.setStrategy(ANCHOR_OFF);
            Persistence.profileDirty = true;
            Persistence.step();
            var newer = Preloader.read(3) as ByteArray;
            newer[ProfileStore.P_STRATEGY] = 0;
            Fixture.reload();
            if (ProfileStore.strategy() != ANCHOR_DUAL || ProfileStore.gen() != 1) { return false; }
            profile[2] = ProfileStore.SCHEMA + 1;
            Fixture.reload();
            if (!Persistence.profileLocked || Persistence.error != Persistence.ERR_FUTURE) { return false; }
        }
        return true;
    }

    // 프로필 schema 2: warmupPins (exId, kgX10, reps) × ≤16 A/B 왕복 + 경계 검증.
    (:test, :suiteB)
    function profileWarmPins(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        if (ProfileStore.LEN != 216 || !ProfileStore.setWarmPin(Fixture.BAR, 450, 10)
            || ProfileStore.setWarmPin(Fixture.BAR, 450, 10) || !ProfileStore.setWarmPin(Fixture.BAR, 475, 10)
            || ProfileStore.setWarmPin(Fixture.DB, 0, 12) || ProfileStore.setWarmPin(Fixture.DB, 100, 0)
            || ProfileStore.setWarmPin(Fixture.DB, KG_UNSET, 12)) { return false; }
        for (var ex = 100; ex < 115; ex++) {
            if (!ProfileStore.setWarmPin(ex, 200, 12)) { return false; }
        }
        if (ProfileStore.setWarmPin(115, 200, 12) || !ProfileStore.setWarmPin(Fixture.BAR, 500, 8)) { return false; }
        Persistence.profileDirty = true;
        Persistence.step();
        Fixture.reload();
        if (ProfileStore.gen() != 1 || ProfileStore.warmPin(Fixture.BAR) != 500 + (8 << 16)
            || ProfileStore.warmPin(114) != 200 + (12 << 16) || ProfileStore.warmPin(Fixture.DB) != 0
            || ProfileStore.bodyX10() != SeedMeta.BODY_KG_X10) { return false; }
        var raw = Bytes.clone(Preloader.read(5) as ByteArray);
        raw[ProfileStore.P_WARM + 4] = raw[ProfileStore.P_WARM];   // 중복 exId
        Bytes.put16(raw, ProfileStore.P_CRC, ProfileStore.crcOf(raw));
        if (ProfileStore.validate(raw, 1) != SessionStore.V_BOUNDS) { return false; }
        raw = Bytes.clone(Preloader.read(5) as ByteArray);
        raw[ProfileStore.P_WARM + 3] = 0;   // reps 0
        Bytes.put16(raw, ProfileStore.P_CRC, ProfileStore.crcOf(raw));
        return ProfileStore.validate(raw, 1) == SessionStore.V_BOUNDS && ProfileStore.validate(new [152]b, 1) == SessionStore.V_LEN;
    }

    (:test, :suiteB)
    function thirtyCheckpointRestarts(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        Persistence.dirty = true;
        Persistence.step();
        var expectedKg = 900;
        var expectedGen = SessionStore.gen();
        var rng = 123;
        for (var trial = 0; trial < 30; trial++) {
            Fixture.at((trial + 1) * 3000);
            rng = (rng * 25173 + 13849) & 0xFFFF;
            SessionCore.dispatch(A_ADJ_WEIGHT, (rng & 4) == 0 ? 1 : -1);
            Persistence.markDirty(true, false, false);
            if ((rng % 3) == 0) {
                Persistence.fakeFailKey = 1 + ((expectedGen + 1) & 1);
                Persistence.step();
                Persistence.fakeFailKey = -1;
            } else if ((rng % 3) == 1) {
                Persistence.step();
                expectedKg = DualAnchor.kgOf(SessionCore.draft());
                expectedGen++;
            }
            Fixture.reload();
            if (SessionStore.gen() != expectedGen || DualAnchor.kgOf(SessionCore.draft()) != expectedKg) {
                logger.debug("Checkpoint restart " + trial);
                return false;
            }
        }
        return true;
    }

    (:test, :suiteB)
    function debounceAndRetry(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        for (var i = 0; i < 10; i++) {
            Fixture.at(i * 100);
            SessionCore.dispatch(A_ADJ_REPS, 1);
            Persistence.markDirty(true, false, false);
        }
        if (Scheduler.dueOf(Scheduler.S_FLUSH) != 3400 || Persistence.fakeWrites != 0) { return false; }
        Fixture.at(3400);
        Persistence.fakeFailKey = 2;
        Persistence.step();
        if (!Persistence.dirty || SessionStore.gen() != 0) { return false; }
        SessionCore.dispatch(A_ADJ_REPS, -1);
        Persistence.markDirty(true, false, false);
        Persistence.fakeFailKey = -1;
        Persistence.step();
        Fixture.reload();
        return Persistence.fakeWrites == 1 && DualAnchor.repsOf(SessionCore.draft()) == 17;
    }

    // 종료 요청을 Dispatcher 경로로 넣고 실제 S_FLUSH 예약만으로 커밋을 진행한다.
    (:suiteB)
    function _end(code as Number) as Void {
        var p = SessionCore.phase();
        Dispatcher._effects(p, Lifecycle.action(code, 0));
        for (var i = 0; i < 40 && Scheduler.fireNext(); i++) {}
    }

    // W1만 완료 + 웜업 고정 후 종료: 기존 L1·L2 바이트 불변, 세션 EMPTY, 고정 유지.
    (:test, :suiteB)
    function warmupOnlyFinishKeepsHistory(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        Fixture.doSet();
        _end(A_FINISH_SESSION);
        var l2 = Bytes.clone(Preloader.history(Fixture.BAR) as ByteArray);
        var l1 = Bytes.clone(Preloader.read(Persistence.L1_KEY) as ByteArray);
        Fixture.start(Fixture.BAR, 900, 8, 2);
        SessionCore.dispatch(A_INSERT_SET, KIND_WARMUP);
        Dispatcher._effects(PH_PREP, SessionCore.dispatch(A_PIN_WARMUP, 0));
        Fixture.doSet();
        _end(A_FINISH_SESSION);
        Fixture.reload();
        return SessionStore.kind() == SK_EMPTY && ProfileStore.warmPin(Fixture.BAR) == 450 + (10 << 16)
            && Fixture.equal(Preloader.history(Fixture.BAR) as ByteArray, l2)
            && Fixture.equal(Preloader.read(Persistence.L1_KEY) as ByteArray, l1);
    }

    // 휴식 고정 대기 중 종료: 미래 프로필(0) · 프로필 쓰기 실패 + 저장 종료(1) / 폐기(2).
    (:test, :suiteB)
    function finishSurvivesProfileFaults(logger as Test.Logger) as Boolean {
        for (var m = 0; m < 3; m++) {
            Fixture.reset();
            Fixture.fakeStorage();
            var fut = Bytes.clone(ProfileStore.buf);
            fut[2] = ProfileStore.SCHEMA + 1;
            if (m == 0) {
                Persistence.write(3, fut);
                Fixture.reload();
            } else {
                Persistence.fakeFailKey = 5;
            }
            Fixture.start(Fixture.BAR, 900, 8, 2);
            Fixture.doSet();
            SessionCore.dispatch(A_REST_PIN, 180);
            _end(m == 2 ? A_DISCARD_SESSION : A_FINISH_SESSION);
            Fixture.reload();
            if (SessionStore.kind() != SK_EMPTY || (Preloader.history(Fixture.BAR) == null) != (m == 2)
                || Preloader.read(5) != null || (m == 0 && !Fixture.equal(Preloader.read(3) as ByteArray, fut))) {
                logger.debug("Profile fault " + m);
                return false;
            }
            if (SessionStore.h8(SessionStore.H_PIN_SLOT) != Fixture.BAR
                || SessionStore.h16(SessionStore.H_PIN_SEC) != 180) { return false; }
            if (m != 0) {
                Persistence.step();
                if (Persistence.error != Persistence.ERR_FULL) { return false; }
                Persistence.fakeFailKey = -1;
                Persistence.step();
                Fixture.reload();
                Persistence.step();   // replay the EMPTY intent after power loss
                if (Persistence.pending() || ProfileStore.pinRest(Fixture.BAR) != 180) { return false; }
            }
        }
        return true;
    }
}
