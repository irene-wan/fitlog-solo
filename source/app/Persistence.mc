import Toybox.Application.Storage;
import Toybox.Cryptography;
import Toybox.Lang;

module Persistence {
    const DEBOUNCE_MS = 2500;
    const MAX_DIRTY_MS = 8000;
    const L1_KEY = 4;
    const SEED_KEY = 6;
    const L2_BASE = 100;
    const ERR_NONE = 0;
    const ERR_IO = 1;
    const ERR_FULL = 2;
    const ERR_FUTURE = 3;
    const ERR_SEED = 4;

    var error = ERR_NONE;
    var sessionLocked = false;
    var profileLocked = false;
    var dirty = false;
    var uiDirty = false;          // H_UIF 만 바뀜: 단독으로는 저장하지 않고 다음 세션 저장·숨김에 동반 (W2D)
    var profileDirty = false;
    var routineUpdate as ByteArray? = null;
    var _routinePrepared = false;
    var discarding = false;
    var _pinSaved = false;
    var _pinError = ERR_NONE;
    var _passError = ERR_NONE;
    var _firstDirty = 0;
    var _finishStep = 0;
    var _indexSlot = 0;
    var l1 as ByteArray = new [0]b;
    var _checksumMs = 0;
    (:testSupport) var fakeValues as Dictionary<Number, Object>? = null;
    (:testSupport) var fakeFailKey = -1;
    (:testSupport) var fakeWrites = 0;
    var _hash as Cryptography.Hash? = null;

    // 부팅 단계 13 (Cold): 네이티브 SHA-256 1회 생성 + "abc" 벡터 자가검증 통과 시 schema 3 봉인 훅 등록.
    // 예외·미지원·벡터 불일치면 훅을 비우고 세션 쓰기를 잠근다.
    function initHash() as Boolean {
        SessionCore.hasher = null;
        try {
            var h = new Cryptography.Hash({:algorithm => Cryptography.HASH_SHA256}); // cold-ok
            h.update([0x61, 0x62, 0x63]b);
            var d = h.digest();
            if (d.size() != 32 || readU32(d, 0) != 0xBF1678BA || readU32(d, 4) != 0xEACF018F) {
                return false;
            }
            _hash = h;
            SessionCore.hasher = new Lang.Method(Persistence, :_sha);
            return true;
        } catch (e) {
            return false;
        }
    }

    // digest() 가 상태를 초기화하므로 객체 하나를 매 봉인·검증에 재사용한다.
    function _sha(b as ByteArray) as ByteArray {
        var h = _hash as Cryptography.Hash;
        h.update(b);
        return h.digest();
    }

    function reset() as Void {
        error = ERR_NONE;
        sessionLocked = false;
        profileLocked = false;
        dirty = false;
        uiDirty = false;
        profileDirty = false;
        routineUpdate = null;
        _routinePrepared = false;
        discarding = false;
        _pinSaved = false;
        _pinError = ERR_NONE;
        _finishStep = 0;
        _indexSlot = 0;
        l1 = HistoryCodec.l1Empty(SeedMeta.SEED_REV);
    }

    function busy() as Boolean {
        return discarding || SessionCore.phase() == PH_FINISHING;
    }

    // 핫패스 (확정된 입력마다): Scheduler.set 은 이미 더 이른 발화가 무장돼 있으면 due 만 옮긴다 (Timer 재무장 0회).
    function markDirty(session as Boolean, profile as Boolean, urgent as Boolean) as Void {
        var now = Scheduler.ms();
        if (!dirty && !profileDirty) {
            _firstDirty = now;
        }
        dirty = dirty || session;
        profileDirty = profileDirty || profile;
        if (session && SessionCore.buf[SessionCore.H_PIN_OWNER] != NO_IDX) {
            _pinSaved = false;
        }
        if (urgent || discarding || SessionCore.phase() == PH_FINISHING) {
            Scheduler.setEarliest(Scheduler.S_FLUSH, Scheduler.MIN_DELAY);
        } else {
            var left = MAX_DIRTY_MS - (now - _firstDirty);
            Scheduler.set(Scheduler.S_FLUSH, (left < 0) ? 0 : ((left > DEBOUNCE_MS) ? DEBOUNCE_MS : left));
        }
    }

    (:device)
    function write(key as Number, value as Object) as Boolean {
        return _write(key, value);
    }

    (:testSupport)
    function write(key as Number, value as Object) as Boolean {
        var fake = fakeValues;
        if (fake != null) {
            if (fakeFailKey == key) {
                error = ERR_FULL;
                return false;
            }
            fake[key] = value instanceof Lang.ByteArray ? Bytes.clone(value as ByteArray) : value;
            fakeWrites++;
            return true;
        }
        return _write(key, value);
    }

    function _write(key as Number, value as Object) as Boolean {
        Perf.ioBegin();
        var saved = true;
        try {
            Storage.setValue(key, value);
        } catch (e) {
            error = e instanceof Lang.StorageFullException ? ERR_FULL : ERR_IO;
            saved = false;
        }
        if (Perf.ENABLED) {
            Perf.ioEnd(true, key, value instanceof Lang.ByteArray ? (value as ByteArray).size() : 4, _checksumMs);
            _checksumMs = 0;
        }
        return saved;
    }

    function _saveSession(empty as Boolean) as Boolean {
        var store = SessionCore;
        if (sessionLocked || store.hasher == null) {
            error = sessionLocked ? ERR_FUTURE : ERR_IO;
            return false;
        }
        var session = SessionCore.buf;
        var next = readU32(session, SessionCore.H_GEN) + 1;
        var image = session;
        if (empty) {
            // Keep FINISHING live until EMPTY is durable.
            var pin = session[SessionCore.H_PIN_OWNER];
            image = new [SessionCore.LEN]b;
            store.emptyHeader(image, next, readU32(session, SessionCore.H_UID),
                discarding ? NO_IDX : session[SessionCore.H_ROUTINE],
                pin, pin == NO_IDX ? 0 : readU16(session, SessionCore.H_PIN_SEC));
        } else {
            SessionCore.checkpoint();
        }
        if (!_saveImage(image, next, false)) { return false; }
        if (empty) { store.adopt(image); }
        dirty = false;
        uiDirty = false;
        return true;
    }

    function _saveProfile() as Boolean {
        if (profileLocked) {
            // A newer profile owns keys 3/5: keep changes in RAM and never block session commits.
            profileDirty = false;
            return true;
        }
        if (!_saveImage(ProfileStore.buf, readU32(ProfileStore.buf, ProfileStore.P_GEN) + 1, true)) { return false; }
        profileDirty = false;
        if (_routinePrepared) {
            routineUpdate = null;
            _routinePrepared = false;
        }
        return true;
    }

    // Both A/B images share the generation offset. Roll it back if the write fails.
    function _saveImage(image as ByteArray, next as Number, profile as Boolean) as Boolean {
        writeU32(image, SessionCore.H_GEN, next);
        var t = Perf.ENABLED ? Scheduler.ms() : 0;
        if (profile) { ProfileStore.seal(); } else { SessionCore.sealImage(image); }
        if (Perf.ENABLED) { _checksumMs = Scheduler.ms() - t; }
        var parity = next & 1;
        if (write(profile ? 3 + parity * 2 : 1 + parity, image)) { return true; }
        writeU32(image, SessionCore.H_GEN, next - 1);
        return false;
    }

    function pending() as Boolean {
        return dirty || profileDirty || routineUpdate != null || busy()
            || (!profileLocked && SessionCore.buf[SessionCore.H_PIN_OWNER] != NO_IDX);
    }

    // One durable write per pass. Read/modify/write operates on one L2 key at a time.
    function step() as Number {
        var before = error;
        var mask = _pass();
        if (pending() && _passError != ERR_FUTURE && !((_finishStep == 3 || discarding) && FitSink.close != 0)) {
            Scheduler.set(Scheduler.S_FLUSH,
                (_passError == ERR_IO || _passError == ERR_FULL) ? DEBOUNCE_MS : Scheduler.MIN_DELAY);
        }
        if (before != error && error != ERR_NONE) { Perf.event(error, _finishStep); }
        return mask | (before != error ? CM_UI : 0);
    }

    // Retry decisions use only this pass's result; a sticky seed/future warning stays displayed.
    function _pass() as Number {
        var sticky = error;
        error = ERR_NONE;
        var mask = _step();
        _passError = error;
        if (error == ERR_NONE) {
            error = _pinError != ERR_NONE ? _pinError
                : (sticky == ERR_SEED || sticky == ERR_FUTURE ? sticky : ERR_NONE);
        }
        return mask;
    }

    function _step() as Number {
        var pin = SessionCore.buf[SessionCore.H_PIN_OWNER];
        var empty = SessionCore.buf[SessionCore.H_KIND] == SK_EMPTY;
        if (empty && pin != NO_IDX && profileLocked) {
            _pinError = ERR_FUTURE;
        }
        if (pin != NO_IDX && (!busy() || _pinError == ERR_NONE) && (!empty || !profileLocked)) {
            if (!_pinSaved && !empty) {
                _pinSaved = _saveSession(false);
                return 0;
            }
            if (profileLocked) {
                _pinError = ERR_FUTURE;
                profileDirty = false;
                return CM_UI;
            }
            var sec = readU16(SessionCore.buf, SessionCore.H_PIN_SEC);
            var uid = readU32(SessionCore.buf, SessionCore.H_UID);
            // 휴식 고정 핀 (멱등: 같은 값이면 변경 없음)
            profileDirty = (ProfileStore.validPin(sec) && ProfileStore._pin(pin, false, sec / 5, 0) != 0) || profileDirty;
            if (readU32(ProfileStore.buf, ProfileStore.P_LASTUID) != uid) {
                writeU32(ProfileStore.buf, ProfileStore.P_LASTUID, uid);
                profileDirty = true;
            }
            if (profileDirty && !_saveProfile()) {
                _pinError = error;
                return 0;
            }
            _pinError = ERR_NONE;
            SessionCore.buf[SessionCore.H_PIN_OWNER] = NO_IDX;
            writeU16(SessionCore.buf, SessionCore.H_PIN_SEC, 0);
            // EMPTY on disk can replay an already-stored value idempotently.
            dirty = !empty;
            _pinSaved = false;
            return CM_UI;
        }
        if (discarding) {
            if (FitSink.close != 0) { return 0; }
            // Persist pins before the session closes; a failing profile key does not block the discard.
            if (pin == NO_IDX && profileDirty && _saveProfile()) {
                return 0;
            }
            if (_saveSession(true)) {
                discarding = false;
                return SessionCore.discard() & ~(CM_PERSIST | CM_USER);
            }
            return 0;
        }
        if (SessionCore.phase() == PH_FINISHING) {
            // 커밋 파이프라인: 세션 저장 → L2 upsert(슬롯별) → L1 재색인 → EMPTY 봉인.
            var session = SessionCore.buf;
            if (_finishStep == 0) {
                if (_saveSession(false)) {
                    _finishStep = 1;
                }
                return 0;
            }
            var ns = session[SessionCore.H_NSLOTS];
            if (_finishStep < 3) {
                var writing = _finishStep == 1;
                var mask = readU16(session, SessionCore.H_HISTMASK);
                var s = _indexSlot;
                if (writing) {
                    s = 0;
                    while (s < ns && (mask & (1 << s)) != 0) { s++; }
                    if (s == ns) {
                        _finishStep = 2;
                        s = _indexSlot;
                        writing = false;
                    }
                }
                if (s < ns) {
                    var ex = SessionCore.slotByte(s, SessionCore.SR_EX);
                    var old = history(ex);
                    if (readFailed) { return 0; }
                    if (writing) {
                        var out = HistoryCodec.upsert(old, s, readU32(session, SessionCore.H_UID));
                        if (out == null || write(L2_BASE + ex, out)) {
                            writeU16(session, SessionCore.H_HISTMASK, mask | (1 << s));
                        }
                    } else {
                        if (old != null) { HistoryCodec.l1Update(l1, ex, old); }
                        _indexSlot++;
                    }
                    return 0;
                }
                if (write(L1_KEY, l1)) {
                    _finishStep = 3;
                }
                return 0;
            }
            if (FitSink.close != 0) { return 0; }
            SessionCore.captureRoutine();
            if (_saveSession(true)) {
                _finishStep = 0;
                _indexSlot = 0;
                SessionCore.finishedView = true;   // 커밋 파이프라인 종료 (EMPTY 저장 성공)
                return CM_PHASE | CM_UI;
            }
            return 0;
        }
        if (dirty) {
            _saveSession(false);
        } else {
            var row = routineUpdate;
            if (row != null && !_routinePrepared) {
                ProfileStore.commitRoutine(row);
                _routinePrepared = true;
                profileDirty = true;
            }
            if (profileDirty) { _saveProfile(); }
        }
        return 0;
    }

    function flushBeforeHide() as Void {
        Scheduler.clear(Scheduler.S_FLUSH);
        if (!loaded || SessionCore.phase() == PH_PREPARING) {
            return;
        }
        if (SessionCore.phase() == PH_TIMED_RUNNING || (uiDirty && SessionCore.buf[SessionCore.H_KIND] != SK_EMPTY)) {
            dirty = true;
        }
        // Complete a pending pin transaction, or checkpoint the session once.
        for (var i = 0; i < 3 && pending(); i++) {
            _pass();
            if (_passError != ERR_NONE || busy()) {
                break;
            }
        }
    }
}
