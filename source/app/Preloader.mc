import Toybox.Application;
import Toybox.Application.Storage;
import Toybox.Lang;
import Toybox.StringUtil;

module Preloader {
    var loaded = false;
    var available = false;
    var readFailed = false;
    var _r = 0;
    var _loadedGroups = 0;
    var _seed as ByteArray? = null;
    var _catSeed as ByteArray? = null;
    var _seedOffset = 2;
    var _seedNeeded = false;
    var _rebuildIndex = false;

    function read(key as Number) as Object? {
        readFailed = false;
        var fake = Persistence.fakeValues;
        if (fake != null) {
            return fake.get(key);
        }
        var size = 0;
        Perf.ioBegin();
        try {
            var result = Storage.getValue(key);
            size = result instanceof Lang.ByteArray ? (result as ByteArray).size() : (result == null ? 0 : 4);
            return result;
        } catch (e) {
            Persistence.error = Persistence.ERR_IO;
            readFailed = true;
            return null;
        } finally {
            Perf.ioEnd(false, key, size, 0);
        }
    }

    function resource(id as ResourceId) as Object? {
        var size = 0;
        Perf.ioBegin();
        try {
            var result = Application.loadResource(id);
            size = result instanceof Lang.String ? (result as String).length() : 0;
            return result;
        } catch (e) {
            Persistence.error = Persistence.ERR_SEED;
            return null;
        } finally {
            Perf.ioEnd(false, 0, size, 0);
        }
    }

    function blob(id as ResourceId) as ByteArray {
        var s = resource(id);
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
        var raw = read(Persistence.L2_BASE + ex);
        if (HistoryCodec.l2Valid(raw)) {
            return raw as ByteArray;
        }
        if (raw instanceof Lang.ByteArray) {
            var b = raw as ByteArray;
            if (b.size() > 0 && Bytes.u8(b, 0) > HistoryCodec.L2_SCHEMA) {
                readFailed = true;
                Persistence.error = Persistence.ERR_FUTURE;
            }
        }
        return null;
    }

    function loadNames(ex as Number) as Boolean {
        var group = Catalog.muscle(ex);
        var bit = 1 << group;
        if ((_loadedGroups & bit) != 0) {
            return true;
        }
        var id = Rez.JsonData.names0;
        switch (group) {
            case 1: id = Rez.JsonData.names1; break;
            case 2: id = Rez.JsonData.names2; break;
            case 3: id = Rez.JsonData.names3; break;
            case 4: id = Rez.JsonData.names4; break;
            case 5: id = Rez.JsonData.names5; break;
        }
        var names = resource(id);
        if (names instanceof Lang.Array) {
            Catalog.setNameGroup(group, names as Array<String>);
        }
        _loadedGroups |= bit;
        return false; // Loading the next L2 gets its own pass.
    }

    function boot() as Void {
        loaded = false;
        available = false;
        _loadedGroups = 0;
        _seed = null;
        _seedOffset = 2;
        TaskQueue.push(TaskQueue.BOOT, 0);
    }

    function _bootNext(stage as Number) as Number {
        TaskQueue.push(TaskQueue.BOOT, stage);
        return 0;
    }

    function bootStep(stage as Number) as Number {
        switch (stage) {
            case 0:
                _catSeed = blob(Rez.JsonData.catBin);
                return _bootNext(10);
            case 10:
                available = Catalog.load(_catSeed as ByteArray, blob(Rez.JsonData.wtBin));
                _catSeed = null;
                return _bootNext(11);
            case 11:
                available = available && Catalog.loadRoutines(blob(Rez.JsonData.rtBin));
                if (!available) {
                    Persistence.error = Persistence.ERR_SEED;
                    loaded = true;
                    return CM_UI;
                }
                return _bootNext(12);
            case 12:
                var names = resource(Rez.JsonData.rtNames);
                var preview = resource(Rez.JsonData.rtPreview);
                if (names instanceof Lang.Array && preview instanceof Lang.Array) {
                    Catalog.setRoutineNames(names as Array<String>, preview as Array<String>);
                }
                Persistence.reset();
                SessionStore.p32(SessionStore.H_GEN, 0);
                SessionStore.p32(SessionStore.H_UID, 0);
                SessionStore.initEmpty();
                ProfileStore.setGen(0);
                ProfileStore.initDefault(SeedMeta.SEED_REV, SeedMeta.BODY_KG_X10);
                return _bootNext(13);
            case 13:
                // CRC 표(프로필·schema 2)와 네이티브 해시는 첫 validate 전 독립 콜백에서 준비한다.
                Bytes.crcInit();
                Persistence.initHash();
                return _bootNext(1);
            case 1:
            case 2:
                selectProfile(read(stage == 1 ? 3 : 5), stage - 1);
                return _bootNext(stage + 1);
            case 3:
            case 4:
                selectSession(read(stage - 2), stage - 3);
                return _bootNext(stage + 1);
            case 5:
                var index = read(Persistence.L1_KEY);
                _rebuildIndex = !HistoryCodec.l1Valid(index);
                if (!_rebuildIndex) {
                    Persistence.l1 = index as ByteArray;
                }
                return _bootNext(6);
            case 6:
                var marker = read(Persistence.SEED_KEY);
                _seedNeeded = marker == null && !readFailed;
                if (_seedNeeded) {
                    _seed = blob(Rez.JsonData.histBin);
                    _seedOffset = 2;
                    return _bootNext(7);
                }
                return _bootNext(_rebuildIndex ? 20 : 90);
            case 7:
                return _seedStep();
            case 8:
                if (Persistence.write(Persistence.L1_KEY, Persistence.l1)) {
                    return _bootNext(9);
                }
                return _bootNext(90);
            case 9:
                Persistence.write(Persistence.SEED_KEY, SeedMeta.SEED_REV);
                return _bootNext(90);
        }
        if (stage >= 20 && stage < 90) {
            var dense = stage - 20;
            if (dense < Catalog.count()) {
                var ex = Catalog.exAt(dense);
                var l2 = history(ex);
                if (readFailed) {
                    return _bootNext(90);
                }
                if (l2 != null) {
                    HistoryCodec.l1Update(Persistence.l1, ex, l2);
                }
                return _bootNext(stage + 1);
            }
            if (!_seedNeeded) {
                Persistence.write(Persistence.L1_KEY, Persistence.l1);
                return _bootNext(90);
            }
            return _bootNext(8);
        }
        var slot = stage - 90;
        if (slot < SessionStore.nSlots()) {
            return _bootNext(loadNames(SessionStore.slEx(slot)) ? stage + 1 : stage);
        }
        loaded = true;
        DualAnchor.mode = ProfileStore.strategy();
        Clocks.sync();
        var changed = SessionCore.restore();
        if (SessionStore.kind() == SK_EMPTY) {
            UiState.advanceHome(SessionStore.h8(SessionStore.H_ROUTINE));
        }
        if (Persistence.pending()) {
            Scheduler.set(Scheduler.S_FLUSH, Scheduler.MIN_DELAY);
        }
        Perf.mem(1);
        return changed | CM_UI | CM_TIMERS;
    }

    function _seedStep() as Number {
        var seed = _seed as ByteArray;
        if (seed.size() < 2 || Bytes.u8(seed, 0) != 1) {
            Persistence.error = Persistence.ERR_SEED;
            _seed = null;
            return _bootNext(90);
        }
        var pos = _seedOffset;
        if (pos == seed.size()) {
            _seed = null;
            return _bootNext(20);
        }
        if (pos + 3 > seed.size()) {
            Persistence.error = Persistence.ERR_SEED;
            _seed = null;
            return _bootNext(90);
        }
        var ex = Bytes.u8(seed, pos);
        var len = Bytes.u16(seed, pos + 1);
        if (pos + 3 + len > seed.size()) {
            Persistence.error = Persistence.ERR_SEED;
            _seed = null;
            return _bootNext(90);
        }
        var existing = read(Persistence.L2_BASE + ex);
        if (readFailed) {
            _seed = null;
            return _bootNext(90);
        }
        if (existing == null) {
            var l2 = new [len]b;
            Bytes.copy(seed, pos + 3, l2, 0, len);
            if (!HistoryCodec.l2Valid(l2) || !Persistence.write(Persistence.L2_BASE + ex, l2)) {
                _seed = null;
                return _bootNext(90);
            }
        }
        _seedOffset += 3 + len;
        return _bootNext(7);
    }

    function selectSession(raw as Object?, parity as Number) as Void {
        var valid = SessionStore.validate(raw, parity);
        var future = valid == SessionStore.V_FUTURE
            || (valid == SessionStore.V_LEN && _future(raw, SessionStore.MAGIC0, SessionStore.SCHEMA));
        // 해시 없이 schema 3 을 만나면 검증할 수 없으므로 덮어쓰지 않도록 잠근다.
        if (future || readFailed || valid == SessionStore.V_NOHASH) {
            Persistence.sessionLocked = true;
            Persistence.error = future ? Persistence.ERR_FUTURE : Persistence.ERR_IO;
        } else if (valid == SessionStore.V_OK) {
            var b = raw as ByteArray;
            if (parity == 0 || Bytes.genNewer(Bytes.u32(b, SessionStore.H_GEN), SessionStore.gen())
                || !_sessionAValid) {
                SessionStore.adopt(b);
            }
        }
        if (parity == 0) {
            _sessionAValid = valid == SessionStore.V_OK;
        }
    }

    var _sessionAValid = false;
    var _profileAValid = false;

    function selectProfile(raw as Object?, parity as Number) as Void {
        var valid = ProfileStore.validate(raw, parity);
        var future = valid == SessionStore.V_FUTURE
            || (valid == SessionStore.V_LEN && _future(raw, ProfileStore.MAGIC0, ProfileStore.SCHEMA));
        if (future || readFailed) {
            Persistence.profileLocked = true;
            Persistence.error = future ? Persistence.ERR_FUTURE : Persistence.ERR_IO;
        } else if (valid == SessionStore.V_OK) {
            var b = raw as ByteArray;
            if (parity == 0 || Bytes.genNewer(Bytes.u32(b, ProfileStore.P_GEN), ProfileStore.gen())
                || !_profileAValid) {
                ProfileStore.adopt(b);
            }
        }
        if (parity == 0) {
            _profileAValid = valid == SessionStore.V_OK;
        }
    }

    // Protect recognizable newer records even when their declared layout length changed.
    function _future(raw as Object?, magic as Number, schema as Number) as Boolean {
        if (!(raw instanceof Lang.ByteArray)) { return false; }
        var b = raw as ByteArray;
        return b.size() >= 8 && Bytes.u8(b, 0) == magic && Bytes.u8(b, 1) == SessionStore.MAGIC1
            && Bytes.u8(b, 2) > schema && Bytes.u16(b, 6) == b.size();
    }

    function startPlan(r as Number) as Boolean {
        _r = r;
        return TaskQueue.push(TaskQueue.PLAN, 0);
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
            TaskQueue.push(TaskQueue.PLAN, k);
            return 0;
        }
        var data = history(ex);
        Perf.mem(2);
        if (Planner.planItem(_r, k, data) < 0 || !TaskQueue.push(TaskQueue.PLAN, k + 1)) {
            Persistence.error = Persistence.ERR_SEED;
            SessionStore.initEmpty();
            return CM_PHASE | CM_UI;
        }
        return 0;
    }
}
