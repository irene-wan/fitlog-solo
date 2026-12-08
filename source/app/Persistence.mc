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
    var discarding = false;
    var _pinSaved = false;
    var _passError = ERR_NONE;
    var _firstDirty = 0;
    var _finishStep = 0;
    var _indexSlot = 0;
    var l1 as ByteArray = new [0]b;
    var _checksumMs = 0;
    var fakeValues as Dictionary<Number, Object>? = null;
    var fakeFailKey = -1;
    var fakeWrites = 0;
    var _hash as Cryptography.Hash? = null;

    // 부팅 단계 13 (Cold): 네이티브 SHA-256 1회 생성 + "abc" 벡터 자가검증 통과 시 schema 3 봉인 훅 등록.
    // 예외·미지원·벡터 불일치면 훅을 비워 schema 2 CRC-16 으로 폴백한다.
    function initHash() as Boolean {
        SessionStore.hasher = null;
        try {
            var h = new Cryptography.Hash({:algorithm => Cryptography.HASH_SHA256}); // cold-ok
            h.update([0x61, 0x62, 0x63]b);
            var d = h.digest();
            if (d.size() != 32 || Bytes.u32(d, 0) != 0xBF1678BA || Bytes.u32(d, 4) != 0xEACF018F) {
                return false;
            }
            _hash = h;
            SessionStore.hasher = new Lang.Method(Persistence, :_sha);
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
        discarding = false;
        _pinSaved = false;
        _finishStep = 0;
        _indexSlot = 0;
        l1 = HistoryCodec.l1Empty(SeedMeta.SEED_REV);
    }

    function busy() as Boolean {
        return discarding || SessionCore.phase() == PH_FINISHING;
    }

    // 핫패스 (확정된 입력마다): Scheduler.set 은 이미 더 이른 발화가 무장돼 있으면 due 만 옮긴다 (Timer 재무장 0회).
    function markDirty(session as Boolean, profile as Boolean, urgent as Boolean) as Void {
        var now = Clocks.ms();
        if (!dirty && !profileDirty) {
            _firstDirty = now;
        }
        dirty = dirty || session;
        profileDirty = profileDirty || profile;
        if (session && (SessionStore.buf[SessionStore.H_PIN_SLOT] & 0xFF) != NO_IDX) {
            _pinSaved = false;
        }
        if (urgent || discarding || SessionCore.phase() == PH_FINISHING) {
            Scheduler.setEarliest(Scheduler.S_FLUSH, Scheduler.MIN_DELAY);
        } else {
            var left = MAX_DIRTY_MS - (now - _firstDirty);
            Scheduler.set(Scheduler.S_FLUSH, (left < 0) ? 0 : ((left > DEBOUNCE_MS) ? DEBOUNCE_MS : left));
        }
    }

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
        Perf.ioBegin();
        try {
            Storage.setValue(key, value);
        } catch (e instanceof Lang.StorageFullException) {
            error = ERR_FULL;
            return false;
        } catch (e) {
            error = ERR_IO;
            return false;
        } finally {
            Perf.ioEnd(true, key, value instanceof Lang.ByteArray ? (value as ByteArray).size() : 4, _checksumMs);
            _checksumMs = 0;
        }
        return true;
    }

    function _saveSession(empty as Boolean) as Boolean {
        if (sessionLocked) {
            error = ERR_FUTURE;
            return false;
        }
        var next = SessionStore.gen() + 1;
        if (empty) {
            // Keep the FINISHING image live until the EMPTY image is durable.
            var image = new [SessionStore.LEN]b;
            image[0] = SessionStore.MAGIC0;
            image[1] = SessionStore.MAGIC1;
            image[SessionStore.H_CURSLOT] = NO_IDX;
            image[SessionStore.H_CURSET] = NO_IDX;
            image[SessionStore.H_RESTOWNER] = NO_IDX;
            image[SessionStore.H_SWITCHED] = NO_IDX;
            image[SessionStore.H_PIN_SLOT] = NO_IDX;
            image[SessionStore.H_ROUTINE] = discarding ? NO_IDX : SessionStore.h8(SessionStore.H_ROUTINE);
            Bytes.put32(image, SessionStore.H_GEN, next);
            Bytes.put32(image, SessionStore.H_UID, SessionStore.h32(SessionStore.H_UID));
            var t = Clocks.ms();
            var sealed = SessionStore.sealImage(image);
            _checksumMs = Clocks.ms() - t;
            if (!write(1 + (next & 1), sealed)) {
                return false;
            }
            SessionStore.adopt(sealed);
        } else {
            SessionCore.checkpoint();
            SessionStore.p32(SessionStore.H_GEN, next);
            var t2 = Clocks.ms();
            // schema 3 이면 활성 버퍼 자체 (복사 0회), 폴백이면 schema 2 본문.
            var out = SessionStore.sealImage(SessionStore.buf);
            _checksumMs = Clocks.ms() - t2;
            if (!write(1 + (next & 1), out)) {
                // RAM 의 태그는 다음 봉인이 다시 쓴다: 실패 콜백에서 봉인을 두 번 돌리지 않는다.
                SessionStore.p32(SessionStore.H_GEN, next - 1);
                return false;
            }
        }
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
        var next = ProfileStore.gen() + 1;
        ProfileStore.setGen(next);
        var t = Clocks.ms();
        ProfileStore.seal();
        _checksumMs = Clocks.ms() - t;
        if (!write((next & 1) == 0 ? 3 : 5, ProfileStore.buf)) {
            ProfileStore.setGen(next - 1);
            return false;
        }
        profileDirty = false;
        return true;
    }

    function pending() as Boolean {
        return dirty || profileDirty || busy() || (SessionStore.kind() != SK_EMPTY && SessionStore.h8(SessionStore.H_PIN_SLOT) != NO_IDX);
    }

    // One durable write per pass. Read/modify/write operates on one L2 key at a time.
    function step() as Number {
        var before = error;
        var mask = _pass();
        if (pending() && _passError != ERR_FUTURE) {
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
        if (error == ERR_NONE && (sticky == ERR_SEED || sticky == ERR_FUTURE)) {
            error = sticky;
        }
        return mask;
    }

    function _step() as Number {
        var pin = SessionStore.kind() == SK_EMPTY ? NO_IDX : SessionStore.h8(SessionStore.H_PIN_SLOT);
        if (pin != NO_IDX) {
            if (!_pinSaved) {
                _pinSaved = _saveSession(false);
                return 0;
            }
            var ex = SessionStore.slEx(pin);
            var sec = SessionStore.h16(SessionStore.H_PIN_SEC);
            if (ProfileStore.setPin(ex, sec)) {
                profileDirty = true;
            }
            var uid = SessionStore.h32(SessionStore.H_UID);
            if (ProfileStore.lastUid() != uid) {
                ProfileStore.setLastUid(uid);
                profileDirty = true;
            }
            if (profileDirty && !_saveProfile() && !busy()) {
                return 0;
            }
            // On an exit request a failing profile key resolves the intent; profileDirty retries it later.
            SessionStore.p8(SessionStore.H_PIN_SLOT, NO_IDX);
            SessionStore.p16(SessionStore.H_PIN_SEC, 0);
            dirty = true;
            _pinSaved = false;
            return CM_UI;
        }
        if (discarding) {
            // Persist pins before the session closes; a failing profile key does not block the discard.
            if (profileDirty && _saveProfile()) {
                return 0;
            }
            if (_saveSession(true)) {
                discarding = false;
                return SessionCore.discard() & ~(CM_PERSIST | CM_USER);
            }
            return 0;
        }
        if (SessionCore.phase() == PH_FINISHING) {
            return _finishPass();
        }
        if (dirty) {
            _saveSession(false);
        } else if (profileDirty) {
            _saveProfile();
        }
        return 0;
    }

    function _finishPass() as Number {
        if (_finishStep == 0) {
            if (_saveSession(false)) {
                _finishStep = 1;
            }
            return 0;
        }
        var ns = SessionStore.nSlots();
        if (_finishStep == 1) {
            var mask = SessionStore.h16(SessionStore.H_HISTMASK);
            for (var s = 0; s < ns; s++) {
                var bit = 1 << s;
                if ((mask & bit) == 0) {
                    var ex = SessionStore.slEx(s);
                    var rec = HistoryCodec.buildRecord(s, SessionStore.h32(SessionStore.H_UID));
                    var old = Preloader.history(ex);
                    if (!Preloader.readFailed && (rec == null
                        || write(L2_BASE + ex, HistoryCodec.upsert(old, rec)))) {
                        SessionStore.p16(SessionStore.H_HISTMASK, mask | bit);
                    }
                    return 0;
                }
            }
            _finishStep = 2;
        }
        if (_finishStep == 2) {
            if (_indexSlot < ns) {
                var ex2 = SessionStore.slEx(_indexSlot);
                var l2 = Preloader.history(ex2);
                if (!Preloader.readFailed) {
                    if (l2 != null) {
                        HistoryCodec.l1Update(l1, ex2, l2);
                    }
                    _indexSlot++;
                }
                return 0;
            }
            if (write(L1_KEY, l1)) {
                _finishStep = 3;
            }
            return 0;
        }
        if (_saveSession(true)) {
            _finishStep = 0;
            _indexSlot = 0;
            return SessionCore.committed();
        }
        return 0;
    }

    function flushBeforeHide() as Void {
        Scheduler.clear(Scheduler.S_FLUSH);
        if (!Preloader.loaded || SessionCore.phase() == PH_PREPARING) {
            return;
        }
        if (SessionCore.phase() == PH_TIMED_RUNNING || (uiDirty && SessionStore.kind() != SK_EMPTY)) {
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
