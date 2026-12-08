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
    var _nameIds as Array<ResourceId> = [
        Rez.JsonData.names0, Rez.JsonData.names1, Rez.JsonData.names2,
        Rez.JsonData.names3, Rez.JsonData.names4, Rez.JsonData.names5
    ];
    var _seed as ByteArray? = null;
    var _catSeed as ByteArray? = null;
    var _seedOffset = 2;
    var _seedNeeded = false;
    var _rebuildIndex = false;

    (:device)
    function read(key as Number) as Object? {
        return _read(key);
    }

    (:testSupport) var fakeReadFailKey = -1;

    (:testSupport)
    function read(key as Number) as Object? {
        readFailed = false;
        var fake = Persistence.fakeValues;
        if (fake != null) {
            if (key == fakeReadFailKey) {
                readFailed = true;
                Persistence.error = Persistence.ERR_IO;
                return null;
            }
            return fake.get(key);
        }
        return _read(key);
    }

    function _read(key as Number) as Object? {
        readFailed = false;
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
            if (b.size() > 0 && b[0] > HistoryCodec.L2_SCHEMA) {
                readFailed = true;
                Persistence.error = Persistence.ERR_FUTURE;
            }
        }
        if (raw != null && !readFailed) {
            readFailed = true;
            Persistence.error = Persistence.ERR_IO;
        }
        return null;
    }

    function clearNames() as Void {
        _loadedGroups = 0;
        Catalog.clearNames();
    }

    function loadNames(ex as Number) as Boolean {
        var group = Catalog.muscle(ex);
        var bit = 1 << group;
        if ((_loadedGroups & bit) != 0) {
            return true;
        }
        groupNames(group, loaded ? _r : -1, false);
        _loadedGroups |= bit;
        return false; // Loading the next L2 gets its own pass.
    }

    function groupNames(group as Number, routine as Number, active as Boolean) as Void {
        var names = resource(_nameIds[group]);
        if (names instanceof Lang.Array) { Catalog.setNameGroup(group, names as Array<String>, routine, active); }
    }

    function boot() as Void {
        loaded = false;
        available = false;
        _loadedGroups = 0;
        _seed = null;
        _seedOffset = 2;
        _catSeed = null;
        TaskQueue.push(TaskQueue.BOOT, 0);
    }

    function _bootNext(stage as Number) as Number {
        TaskQueue.push(TaskQueue.BOOT, stage);
        return 0;
    }

    const B_CANDIDATE = 5;
    const B_SEED = 11;
    const B_REBUILD = 20;
    const B_NAMES = 90;

    function bootStep(stage as Number) as Number {
        switch (stage) {
            case 0:
                _catSeed = blob(Rez.JsonData.catBin);
                break;
            case 1:
                available = Catalog.load(_catSeed as ByteArray, blob(Rez.JsonData.wtBin));
                _catSeed = null;
                break;
            case 2:
                available = available && Catalog.loadRoutines(blob(Rez.JsonData.rtBin));
                if (!available) {
                    Persistence.error = Persistence.ERR_SEED;
                    loaded = true;
                    return CM_UI;
                }
                break;
            case 3:
                _initState();
                break;
            case 4:
                Bytes.crcInit();
                if (!Persistence.initHash()) {
                    Persistence.sessionLocked = true;
                    Persistence.error = Persistence.ERR_IO;
                }
                break;
            case 5: case 6: case 7: case 8:
                var i = stage - B_CANDIDATE;
                var profile = i < 2;
                var parity = i & 1;
                _select(read(profile ? 3 + parity * 2 : 1 + parity), parity, profile);
                break;
            case 9:
                var index = read(Persistence.L1_KEY);
                _rebuildIndex = !HistoryCodec.l1Valid(index);
                if (!_rebuildIndex) { Persistence.l1 = index as ByteArray; }
                break;
            case 10:
                _seedNeeded = read(Persistence.SEED_KEY) == null && !readFailed;
                if (!_seedNeeded) { return _bootNext(_rebuildIndex ? B_REBUILD : B_NAMES); }
                _seed = blob(Rez.JsonData.histBin);
                _seedOffset = 2;
                break;
            case B_SEED:
                return _seedStep();
            case 12:
                Persistence.write(Persistence.SEED_KEY, SeedMeta.SEED_REV);
                return _bootNext(B_NAMES);
            default:
                return stage < B_NAMES ? _rebuildStep(stage) : _restoreStep(stage);
        }
        return _bootNext(stage + 1);
    }

    function _initState() as Void {
        var names = resource(Rez.JsonData.rtNames);
        var preview = resource(Rez.JsonData.rtPreview);
        if (names instanceof Lang.Array && preview instanceof Lang.Array) {
            Catalog.setRoutineNames(names as Array<String>, preview as Array<String>);
        }
        Persistence.reset();
        var store = SessionStore;
        store.p32(SessionStore.H_GEN, 0);
        store.p32(SessionStore.H_UID, 0);
        store.p16(SessionStore.H_PIN_SEC, 0);
        store.initEmpty();
        ProfileStore.setGen(0);
        ProfileStore.initDefault(SeedMeta.SEED_REV, SeedMeta.BODY_KG_X10);
    }

    function _rebuildStep(stage as Number) as Number {
        var dense = stage - B_REBUILD;
        if (dense >= Catalog.count()) {
            return _bootNext(Persistence.write(Persistence.L1_KEY, Persistence.l1) && _seedNeeded ? 12 : B_NAMES);
        }
        var ex = Catalog.exAt(dense);
        var l2 = history(ex);
        if (readFailed) { return _bootNext(B_NAMES); }
        if (l2 != null) { HistoryCodec.l1Update(Persistence.l1, ex, l2); }
        return _bootNext(stage + 1);
    }

    function _restoreStep(stage as Number) as Number {
        var slot = stage - B_NAMES;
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
        var pos = _seedOffset;
        var end = seed.size();
        var validHead = end >= 2 && seed[0] == 1;
        if (pos == end && validHead) {
            _seed = null;
            return _bootNext(B_REBUILD);
        }
        if (pos + 3 <= end && validHead) {
            var ex = seed[pos];
            var next = pos + 3 + readU16(seed, pos + 1);
            if (next <= end) {
                var key = Persistence.L2_BASE + ex;
                var existing = read(key);
                if (!readFailed && (existing != null || _writeSeed(key, seed.slice(pos + 3, next)))) {
                    _seedOffset = next;
                    return _bootNext(B_SEED);
                }
            }
        }
        _seed = null;
        if (Persistence.error == Persistence.ERR_NONE) { Persistence.error = Persistence.ERR_SEED; }
        return _bootNext(B_NAMES);
    }

    function _writeSeed(key as Number, l2 as ByteArray) as Boolean {
        return HistoryCodec.l2Valid(l2) && Persistence.write(key, l2);
    }

    var _aValid = false;

    function _select(raw as Object?, parity as Number, profile as Boolean) as Void {
        var v = profile ? ProfileStore.validate(raw, parity) : SessionStore.validate(raw, parity);
        var future = v == SessionStore.V_FUTURE || (v == SessionStore.V_LEN
            && _future(raw, profile ? ProfileStore.MAGIC0 : SessionStore.MAGIC0,
                profile ? ProfileStore.SCHEMA : SessionStore.SCHEMA));
        if (future || readFailed || v == SessionStore.V_NOHASH) {
            if (profile) { Persistence.profileLocked = true; } else { Persistence.sessionLocked = true; }
            Persistence.error = future ? Persistence.ERR_FUTURE : Persistence.ERR_IO;
        } else if (v == SessionStore.V_OK) {
            var b = raw as ByteArray;
            var gen = profile ? ProfileStore.gen() : SessionStore.gen();
            if (parity == 0 || !_aValid || Bytes.genNewer(readU32(b, SessionStore.H_GEN), gen)) {
                if (profile) { ProfileStore.adopt(b); } else { SessionStore.adopt(b); }
            }
        }
        if (parity == 0) { _aValid = v == SessionStore.V_OK; }
    }

    // Protect recognizable newer records even when their declared layout length changed.
    function _future(raw as Object?, magic as Number, schema as Number) as Boolean {
        if (!(raw instanceof Lang.ByteArray)) { return false; }
        var b = raw as ByteArray;
        return b.size() >= 8 && b[0] == magic && b[1] == SessionStore.MAGIC1
            && b[2] > schema && readU16(b, 6) == b.size();
    }

    function startPlan(r as Number) as Boolean {
        _r = r;
        clearNames();
        // A new START is the retry after a transient history read fault.
        if (!Persistence.profileLocked && (Persistence.error == Persistence.ERR_IO || Persistence.error == Persistence.ERR_FUTURE)) {
            Persistence.error = Persistence.ERR_NONE;
        }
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
        var failed = readFailed;
        if (failed || Planner.planItem(_r, k, data) < 0 || !TaskQueue.push(TaskQueue.PLAN, k + 1)) {
            if (!failed) { Persistence.error = Persistence.ERR_SEED; }
            SessionStore.initEmpty();
            return CM_PHASE | CM_UI;
        }
        return 0;
    }
}
