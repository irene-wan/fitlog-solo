// Use the session's completion sequence as the eligible FIFO. Only the newest
// completion can be delayed, and at most one committed Undo can be queued.
import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Application.Properties;
import Toybox.FitContributor;
import Toybox.Lang;

module FitSink {
    const FIT_COMMIT_DELAY_MS = 10000;
    const FIT_MIN_GAP_MS = 1500;
    const RETRY_MS = 2500;
    const SAVED = 0x40;  // Set flags: addLap succeeded in this or a previous part.
    const FINISH = 1;
    const DISCARD = 2;
    var enabled = false; // Native recording can trigger FR55 system alerts.
    var next = 0;        // 0 means no recording is requested.
    var close = 0;
    var due = 0;
    var waiting = false;
    var tomb = 0;
    var last = 0;
    var written = false;
    var opened = false;
    var fitWarn = false;
    var _releasePending = false;

    var _s as ActivityRecording.Session? = null;
    var _fields as Array<FitContributor.Field>? = null;

    function loadSetting() as Void {
        enabled = Properties.getValue("fitRecording") == true;
    }

    function request() as Void {
        if (enabled && next == 0) {
            fitWarn = false;
            next = SessionCore.buf[SessionCore.H_SEQ] + 1;
            wake(0);
        }
    }

    function wake(ms as Number) as Void {
        Scheduler.setEarliest(Scheduler.S_FIT, ms);
    }

    function key(i as Number) as Number {
        var s = SessionCore;
        var slot = s.setByte(i, SessionCore.SE_SLOT);
        var kind = s.stKind(i);
        var ordinal = 1;
        for (var j = s.slotByte(slot, SessionCore.SR_FIRST); j < i; j++) {
            if (s.stKind(j) == kind) { ordinal++; }
        }
        return (s.slotByte(slot, SessionCore.SR_EX) << 8) | (kind << 6) | ordinal;
    }

    function event(e as Number) as Void {
        var session = SessionCore.buf;
        if (next == 0) { return; }
        var s = SessionCore;
        if (e == EV_SET_DONE) {
            due = Scheduler.ms() + FIT_COMMIT_DELAY_MS;
            waiting = true;
        } else if (e == EV_SET_UNDONE) {
            var i = session[SessionCore.H_CURSET];
            if ((s.setByte(i, SessionCore.SE_FLAGS) & SAVED) != 0) {
                tomb = key(i);
                session[s.setOffset(i) + SessionCore.SE_FLAGS] = s.setByte(i, SessionCore.SE_FLAGS) & ~SAVED;
                next = session[SessionCore.H_SEQ] + 1;
            }
            waiting = false;
        } else if (e == EV_LEAVE) {
            close = Persistence.discarding ? DISCARD : FINISH;
            waiting = false;
        } else if (e == EV_ENTER_SET) {
            waiting = false;
        } else { return; }
        wake(0);
    }

    function delay(now as Number, seq as Number) as Number {
        var wait = waiting && tomb == 0 && next == seq ? due - now : 0;
        return written ? maxInt(wait, FIT_MIN_GAP_MS - (now - last)) : wait;
    }

    function run(stopping as Boolean) as Void {
        var session = SessionCore.buf;
        if (next == 0) { return; }
        if (close == DISCARD || (stopping && !opened)) {
            end(false);
            return;
        }
        if (!opened) {
            if (_releasePending) { _releasePending = !closePart(false); }
            if (!_releasePending) { opened = startPart(readU32(session, SessionCore.H_START)); }
        }
        if (!opened) {
            retry(stopping);
            return;
        }
        var now = Scheduler.ms();
        var seq = session[SessionCore.H_SEQ];
        if ((tomb != 0 || next <= seq) && delay(now, seq) <= 0) {
            var store = SessionCore;
            var undo = tomb != 0;
            var i = undo ? NO_IDX : store.setWithSeq(next);
            var raw = undo ? tomb : key(i);
            var kg = undo || !Catalog.usesWeight(raw >> 8) ? KG_UNSET : store.setWord(i, SessionCore.SE_VKG);
            if (!lap(raw, kg, undo ? 0xFFFF : store.setWord(i, SessionCore.SE_VREPS))) {
                retry(stopping);
                return;
            }
            last = Scheduler.ms();
            written = true;
            if (undo) { tomb = 0; }
            else {
                session[store.setOffset(i) + SessionCore.SE_FLAGS] = store.setByte(i, SessionCore.SE_FLAGS) | SAVED;
                Persistence.uiDirty = true;
                next++;
            }
        }
        if (!stopping && (tomb != 0 || next <= seq)) { wake(delay(Scheduler.ms(), seq)); }
        else if (close == FINISH || stopping) { end(true); }
    }

    function retry(stopping as Boolean) as Void {
        fitWarn = true;
        if (stopping) { _closeNative(opened); }
        else { Scheduler.set(Scheduler.S_FIT, RETRY_MS); }
    }

    function end(save as Boolean) as Void {
        if (close != 0) { Scheduler.setEarliest(Scheduler.S_FLUSH, Scheduler.MIN_DELAY); }
        _closeNative(save);
        next = 0;
        close = 0;
        written = false;
        waiting = false;
        tomb = 0;
    }

    function _closeNative(save as Boolean) as Void {
        if (!closePart(save)) {
            fitWarn = true;
            // A failed save may leave a native session behind. Try to release
            // it and guard the handle until a later discard succeeds.
            _releasePending = !save || !closePart(false);
        } else {
            _releasePending = false;
        }
        opened = false;
    }

    (:device)
    function startPart(epoch as Number) as Boolean {
        try {
            if (_fields != null && _s != null) {
                var active = _s as ActivityRecording.Session;
                return active.isRecording() || active.start();
            }
            if (_s != null && !closePart(false)) { return false; }
            var s = ActivityRecording.createSession({
                :name => "FITLOG", :sport => Activity.SPORT_TRAINING, // cold-ok
                :subSport => Activity.SUB_SPORT_STRENGTH_TRAINING // cold-ok
            });
            _s = s;
            var fields = [
                field(s, "ex_id", 0, FitContributor.DATA_TYPE_UINT16, "id"),
                field(s, "set_num", 1, FitContributor.DATA_TYPE_UINT8, "code"),
                field(s, "weight_x10", 2, FitContributor.DATA_TYPE_UINT16, "0.1 kg"),
                field(s, "reps_or_sec", 3, FitContributor.DATA_TYPE_UINT16, "rep/s"),
                field(s, "sess_id", 4, FitContributor.DATA_TYPE_UINT32, "s")
            ];
            fields[4].setData(epoch);
            _fields = fields;
            return s.start();
        } catch (e) { return false; }
    }

    (:device)
    function field(s as ActivityRecording.Session, name as String, id as Number, type as FitContributor.DataType,
        units as String) as FitContributor.Field {
        return s.createField(name, id, type, {
            :mesgType => id == 4 ? FitContributor.MESG_TYPE_SESSION : FitContributor.MESG_TYPE_LAP, // cold-ok
            :count => 1, :units => units // cold-ok
        });
    }

    (:device)
    function lap(raw as Number, kg as Number, amount as Number) as Boolean {
        try {
            var f = _fields as Array<FitContributor.Field>;
            f[0].setData(raw >> 8);
            f[1].setData(raw & 0xFF);
            f[2].setData(kg);
            f[3].setData(amount);
            return (_s as ActivityRecording.Session).addLap();
        } catch (e) { return false; }
    }

    (:device)
    function closePart(save as Boolean) as Boolean {
        var s = _s;
        if (s != null) {
            var stopped = false;
            try {
                stopped = !s.isRecording() || s.stop();
            } catch (e) {}
            if (!stopped) {
                if (save) { return false; }
                fitWarn = true;
            }
            try {
                if (!(save ? s.save() : s.discard())) { return false; }
            } catch (e) { return false; }
        }
        _s = null;
        _fields = null;
        return true;
    }

    (:testSupport) var fake as Method? = null;
    (:testSupport) var fakeFault as Method? = null;

    (:testSupport)
    function startPart(epoch as Number) as Boolean {
        if (!_allow(0)) { return false; }
        var callback = fake;
        if (callback != null) { callback.invoke(0, epoch, 0); }
        return true;
    }

    (:testSupport)
    function lap(raw as Number, kg as Number, amount as Number) as Boolean {
        try {
            var callback = fake;
            return _allow(1) && (callback == null || callback.invoke(raw, kg, amount) as Boolean);
        } catch (e) { return false; }
    }

    (:testSupport)
    function closePart(save as Boolean) as Boolean {
        if (!_allow(save ? 2 : 3)) { return false; }
        var callback = fake;
        if (callback != null && opened) { callback.invoke(-1, save ? 1 : 0, 0); }
        return true;
    }

    (:testSupport)
    function _allow(operation as Number) as Boolean {
        try {
            var fault = fakeFault;
            return fault == null || fault.invoke(operation) as Boolean;
        } catch (e) { return false; }
    }
}
