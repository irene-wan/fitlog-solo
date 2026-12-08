import Toybox.Application;
import Toybox.Application.Storage;
import Toybox.Lang;
import Toybox.StringUtil;

module Persistence {
    var loaded = false;
    var available = false;
    var readFailed = false;
    var _r = 0;
    var _loadedGroups = 0;
    var _nameIds as Array<ResourceId> = [
        Rez.JsonData.names0, Rez.JsonData.names1, Rez.JsonData.names2,
        Rez.JsonData.names3, Rez.JsonData.names4, Rez.JsonData.names5
    ];
    var _seed as ByteArray? = null;
    var _catSeed as ByteArray? = null;
    var _seedOffset = 2;
    var _seedNeeded = false;
    var _rebuildIndex = false;

    (:testSupport) var fakeReadFailKey = -1;

    (:device)
    function read(key as Number) as Object? {
        return _load(key, null);
    }

    (:testSupport)
    function read(key as Number) as Object? {
        var fake = fakeValues;
        if (fake == null) { return _load(key, null); }
        readFailed = key == fakeReadFailKey;
        if (readFailed) {
            error = ERR_IO;
            return null;
        }
        return fake.get(key);
    }

    function _load(key as Number, id as ResourceId?) as Object? {
        var result = null;
        var size = 0;
        if (id == null) { readFailed = false; }
        Perf.ioBegin();
        try {
            result = id == null ? Storage.getValue(key) : Application.loadResource(id);
            if (Perf.ENABLED) {
                size = id == null
                    ? (result instanceof Lang.ByteArray ? (result as ByteArray).size() : (result == null ? 0 : 4))
                    : (result instanceof Lang.String ? (result as String).length() : 0);
            }
        } catch (e) {
            if (id == null) { readFailed = true; }
            error = id == null ? ERR_IO : ERR_SEED;
            result = null;
        }
        Perf.ioEnd(false, key, size, 0);
        return result;
    }

    function blob(id as ResourceId) as ByteArray {
        var s = _load(0, id);
        if (!(s instanceof Lang.String)) {
            return new [0]b;
        }
        // Cold seed decoding. The encoded string is released at return.
        return StringUtil.convertEncodedString(s as String, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_BASE64, // cold-ok
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY // cold-ok
        }) as ByteArray;
    }

    function history(ex as Number) as ByteArray? {
        var raw = read(L2_BASE + ex);
        if (HistoryCodec.l2Valid(raw)) {
            return raw as ByteArray;
        }
        if (raw instanceof Lang.ByteArray) {
            var b = raw as ByteArray;
            if (b.size() > 0 && b[0] > HistoryCodec.L2_SCHEMA) {
                readFailed = true;
                error = ERR_FUTURE;
            }
        }
        if (raw != null && !readFailed) {
            readFailed = true;
            error = ERR_IO;
        }
        return null;
    }

    function clearNames() as Void {
        _loadedGroups = 0;
        Catalog.clearNames();
    }

    function loadNames(ex as Number) as Boolean {
        var group = Catalog.fieldByte(ex, Catalog.C_MUSCLE, 0);
        var bit = 1 << group;
        if ((_loadedGroups & bit) != 0) {
            return true;
        }
        groupNames(group, loaded ? _r : -1, false);
        _loadedGroups |= bit;
        return false; // Loading the next L2 gets its own pass.
    }

    function groupNames(group as Number, routine as Number, active as Boolean) as Void {
        var names = _load(0, _nameIds[group]);
        if (names instanceof Lang.Array) { Catalog.setNameGroup(group, names as Array<String>, routine, active); }
    }

    function boot() as Void {
        loaded = false;
        available = false;
        _loadedGroups = 0;
        _seed = null;
        _seedOffset = 2;
        _catSeed = null;
        Scheduler.queueTask(Scheduler.BOOT, 0);
    }

    const B_CANDIDATE = 5;
    const B_SEED = 11;
    const B_REBUILD = 20;
    const B_NAMES = 90;

    // Cold 부팅 단계: 단계마다 1패스, 다음 단계를 S_TASK 로 다시 예약. 그릴 준비가 되면 변경 마스크 반환.
    function bootStep(stage as Number) as Number {
        var next = stage + 1;
        if (stage >= B_CANDIDATE && stage < 9) {
            var profile = stage < 7;
            var parity = (stage - B_CANDIDATE) & 1;
            _select(read(profile ? 3 + parity * 2 : 1 + parity), parity, profile);
        } else if (stage == 0) {
            _catSeed = blob(Rez.JsonData.catBin);
        } else if (stage == 1) {
            available = Catalog.load(_catSeed as ByteArray, blob(Rez.JsonData.wtBin));
            _catSeed = null;
        } else if (stage == 2) {
            available = available && Catalog.loadRoutines(blob(Rez.JsonData.rtBin));
            if (!available) {
                error = ERR_SEED;
                loaded = true;
                return CM_UI;
            }
        } else if (stage == 3) {
            var session = SessionCore.buf;
            var names = _load(0, Rez.JsonData.rtNames);
            var preview = _load(0, Rez.JsonData.rtPreview);
            if (names instanceof Lang.Array && preview instanceof Lang.Array) {
                Catalog._rtNames = names as Array<String>;
                Catalog._rtPreview = preview as Array<String>;
            }
            reset();
            writeU32(session, SessionCore.H_GEN, 0);
            writeU32(session, SessionCore.H_UID, 0);
            writeU16(session, SessionCore.H_PIN_SEC, 0);
            SessionCore.initEmpty();
            writeU32(ProfileStore.buf, ProfileStore.P_GEN, 0);
            ProfileStore.initDefault(SeedMeta.SEED_REV, SeedMeta.BODY_KG_X10);
        } else if (stage == 4) {
            Bytes.crcInit();
            if (!initHash()) {
                sessionLocked = true;
                error = ERR_IO;
            }
        } else if (stage == 9) {
            var index = read(L1_KEY);
            _rebuildIndex = !HistoryCodec.l1Valid(index);
            if (!_rebuildIndex) { l1 = index as ByteArray; }
        } else if (stage == 10) {
            _seedNeeded = read(SEED_KEY) == null && !readFailed;
            if (_seedNeeded) {
                _seed = blob(Rez.JsonData.histBin);
                _seedOffset = 2;
            } else {
                next = _rebuildIndex ? B_REBUILD : B_NAMES;
            }
        } else if (stage == B_SEED) {
            // 시드 L2 1건/패스. 이미 있는 키는 덮어쓰지 않는다.
            var seed = _seed as ByteArray;
            var pos = _seedOffset;
            var end = seed.size();
            var validHead = end >= 2 && seed[0] == 1;
            next = B_NAMES;
            if (pos == end && validHead) {
                next = B_REBUILD;
            } else if (pos + 3 <= end && validHead) {
                var stop = pos + 3 + readU16(seed, pos + 1);
                if (stop <= end) {
                    var key = L2_BASE + seed[pos];
                    var existing = read(key);
                    var l2 = existing == null && !readFailed ? seed.slice(pos + 3, stop) : null;
                    if (!readFailed && (existing != null || (HistoryCodec.l2Valid(l2) && write(key, l2 as ByteArray)))) {
                        _seedOffset = stop;
                        next = B_SEED;
                    }
                }
            }
            if (next != B_SEED) {
                _seed = null;
                if (next == B_NAMES && error == ERR_NONE) { error = ERR_SEED; }
            }
        } else if (stage == 12) {
            write(SEED_KEY, SeedMeta.SEED_REV);
            next = B_NAMES;
        } else if (stage < B_NAMES) {
            // L1 재색인: 종목 1개/패스.
            var dense = stage - B_REBUILD;
            if (dense >= Catalog.count()) {
                next = write(L1_KEY, l1) && _seedNeeded ? 12 : B_NAMES;
            } else {
                var ex = Catalog.exAt(dense);
                var l2 = history(ex);
                if (readFailed) {
                    next = B_NAMES;
                } else if (l2 != null) {
                    HistoryCodec.l1Update(l1, ex, l2);
                }
            }
        } else {
            // 활성 세션 종목 이름 그룹 → 복원 완료.
            var session = SessionCore.buf;
            var slot = stage - B_NAMES;
            if (slot < session[SessionCore.H_NSLOTS]) {
                if (!loadNames(SessionCore.slotByte(slot, SessionCore.SR_EX))) { next = stage; }
            } else {
                loaded = true;
                DualAnchor.mode = ProfileStore.buf[ProfileStore.P_STRATEGY];
                Scheduler.sync();
                var changed = SessionCore.restore();
                if (session[SessionCore.H_KIND] == SK_EMPTY) {
                    ViewModel.advanceHome(session[SessionCore.H_ROUTINE]);
                }
                if (pending()) {
                    Scheduler.set(Scheduler.S_FLUSH, Scheduler.MIN_DELAY);
                }
                Perf.mem(1);
                return changed | CM_UI | CM_TIMERS;
            }
        }
        Scheduler.queueTask(Scheduler.BOOT, next);
        return 0;
    }

    var _aValid = false;

    function _select(raw as Object?, parity as Number, profile as Boolean) as Void {
        var store = SessionCore;
        var v = profile ? ProfileStore.validate(raw, parity) : store.validate(raw, parity);
        var future = v == SessionCore.V_FUTURE;
        if (v == SessionCore.V_LEN && raw instanceof Lang.ByteArray) {
            // Protect recognizable newer records even when their declared layout length changed.
            var rb = raw as ByteArray;
            future = rb.size() >= 8 && readU16(rb, 6) == rb.size()
                && Bytes.imageVersion(rb, profile ? ProfileStore.MAGIC0 : SessionCore.MAGIC0,
                    profile ? ProfileStore.SCHEMA : SessionCore.SCHEMA) == SessionCore.V_FUTURE;
        }
        if (future || readFailed || v == SessionCore.V_NOHASH) {
            if (profile) { profileLocked = true; } else { sessionLocked = true; }
            error = future ? ERR_FUTURE : ERR_IO;
        } else if (v == SessionCore.V_OK) {
            var b = raw as ByteArray;
            var gen = profile ? readU32(ProfileStore.buf, ProfileStore.P_GEN) : readU32(SessionCore.buf, SessionCore.H_GEN);
            if (parity == 0 || !_aValid || Bytes.genNewer(readU32(b, SessionCore.H_GEN), gen)) {
                if (profile) { ProfileStore.adopt(b); } else { store.adopt(b); }
            }
        }
        if (parity == 0) { _aValid = v == SessionCore.V_OK; }
    }

    function startPlan(r as Number) as Boolean {
        _r = r;
        clearNames();
        // A new START is the retry after a transient history read fault.
        if (!profileLocked && (error == ERR_IO || error == ERR_FUTURE)) {
            error = ERR_NONE;
        }
        return Scheduler.queueTask(Scheduler.PLAN, 0);
    }

    function planStep(k as Number) as Number {
        if (SessionCore.phase() != PH_PREPARING) {
            return 0;
        }
        if (k == Catalog.itemCount(_r)) {
            return SessionCore.ready();
        }
        var ex = Catalog.itemEx(_r, k);
        if (!loadNames(ex)) {
            Scheduler.queueTask(Scheduler.PLAN, k);
            return 0;
        }
        var data = history(ex);
        Perf.mem(2);
        var failed = readFailed;
        if (failed || Catalog.planItem(_r, k, data) < 0 || !Scheduler.queueTask(Scheduler.PLAN, k + 1)) {
            if (!failed) { error = ERR_SEED; }
            SessionCore.initEmpty();
            return CM_PHASE | CM_UI;
        }
        return 0;
    }
}
