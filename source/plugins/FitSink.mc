// Use the session's completion sequence as the eligible FIFO. Only the newest
// completion can be delayed, and at most one committed Undo can be queued.
import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.FitContributor;
import Toybox.Lang;

module FitSink {
    const FIT_COMMIT_DELAY_MS = 10000;
    const FIT_MIN_GAP_MS = 1500;
    const SAVED = 0x40;  // Set flags: addLap succeeded in this or a previous part.
    const FINISH = 1;
    const DISCARD = 2;
    var next = 0;        // 0 means no recording is requested.
    var close = 0;
    var due = 0;
    var waiting = false;
    var tomb = 0;
    var last = 0;
    var written = false;
    var opened = false;

    var _s as ActivityRecording.Session? = null;
    var _fields as Array<FitContributor.Field>? = null;

    function request() as Void {
        if (next == 0) {
            next = SessionStore.seq() + 1;
            wake(0);
        }
    }

    function wake(ms as Number) as Void {
        Scheduler.setEarliest(Scheduler.S_FIT, ms);
    }

    function key(i as Number) as Number {
        var s = SessionStore;
        var slot = s.stSlot(i);
        var kind = s.stKind(i);
        var ordinal = 1;
        for (var j = s.slFirst(slot); j < i; j++) {
            if (s.stKind(j) == kind) { ordinal++; }
        }
        return (s.slEx(slot) << 8) | (kind << 6) | ordinal;
    }

    function event(e as Number) as Void {
        if (next == 0) { return; }
        var s = SessionStore;
        if (e == EV_SET_DONE) {
            due = Clocks.ms() + FIT_COMMIT_DELAY_MS;
            waiting = true;
        } else if (e == EV_SET_UNDONE) {
            var i = s.curSet();
            if ((s.stFlags(i) & SAVED) != 0) {
                tomb = key(i);
                s.stSetFlags(i, s.stFlags(i) & ~SAVED);
                next = s.seq() + 1;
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
        if (next == 0) { return; }
        if (close == DISCARD || (stopping && !opened)) {
            end(false);
            return;
        }
        if (!opened) {
            opened = startPart(SessionStore.h32(SessionStore.H_START));
            if (!opened) { end(false); return; }
        }
        var now = Clocks.ms();
        var seq = SessionStore.seq();
        if ((tomb != 0 || next <= seq) && delay(now, seq) <= 0) {
            var store = SessionStore;
            var undo = tomb != 0;
            var i = undo ? NO_IDX : store.setWithSeq(next);
            var raw = undo ? tomb : key(i);
            var kg = undo || !Catalog.usesWeight(raw >> 8) ? KG_UNSET : store.stVKg(i);
            if (!lap(raw, kg, undo ? 0xFFFF : store.stVReps(i))) { end(true); return; }
            last = Clocks.ms();
            written = true;
            if (undo) { tomb = 0; }
            else {
                store.stSetFlags(i, store.stFlags(i) | SAVED);
                Persistence.uiDirty = true;
                next++;
            }
        }
        if (!stopping && (tomb != 0 || next <= seq)) { wake(delay(Clocks.ms(), seq)); }
        else if (close == FINISH || stopping) { end(true); }
    }

    function end(save as Boolean) as Void {
        if (close != 0) { Scheduler.setEarliest(Scheduler.S_FLUSH, Scheduler.MIN_DELAY); }
        closePart(save);
        opened = false;
        next = 0;
        close = 0;
        written = false;
        waiting = false;
        tomb = 0;
    }

    (:device)
    function startPart(epoch as Number) as Boolean {
        try {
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
            _fields = fields;
            fields[4].setData(epoch);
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
    function closePart(save as Boolean) as Void {
        var s = _s;
        if (s != null) {
            try {
                if (s.isRecording()) { s.stop(); }
                if (save) { s.save(); } else { s.discard(); }
            } catch (e) {}
        }
        _s = null;
        _fields = null;
    }

    (:testSupport) var fake as Method? = null;

    (:testSupport)
    function startPart(epoch as Number) as Boolean {
        var callback = fake;
        if (callback != null) { callback.invoke(0, epoch, 0); }
        return true;
    }

    (:testSupport)
    function lap(raw as Number, kg as Number, amount as Number) as Boolean {
        var callback = fake;
        return callback == null || callback.invoke(raw, kg, amount) as Boolean;
    }

    (:testSupport)
    function closePart(save as Boolean) as Void {
        var callback = fake;
        if (callback != null && opened) { callback.invoke(-1, save ? 1 : 0, 0); }
    }
}
