import Toybox.Lang;

module Lifecycle {
    function action(code as Number, arg as Number) as Number {
        if (code == A_START_SESSION) { return _start(arg); }
        if (code == A_RESUME_SESSION) {
            if (arg == RESUME_DISCARD) { return discard(); }
            if (arg != RESUME_SAVE_END) { return SessionCore.resume(arg); }
            SessionCore.gatePending = false;
            code = A_FINISH_SESSION;
            arg = 0;
        }
        // A warmup-only session must not push skipped rounds into history.
        if (code == A_DISCARD_SESSION || (code == A_FINISH_SESSION && SessionStore.countMain(NO_IDX, ST_DONE) == 0)) {
            return discard();
        }
        return SessionCore.apply(code, arg);
    }

    function _start(arg as Number) as Number {
        var store = SessionStore;
        var n = Catalog.routineCount();
        if (!Preloader.available || Persistence.sessionLocked || SessionCore.phase() != PH_IDLE
            || store.h8(SessionStore.H_PIN_SLOT) != NO_IDX || arg < 0 || arg >= n + 2) {
            return CM_CONSUMED;
        }
        if (arg >= n) {
            Preloader.clearNames();
            ViewModel.clearNames();
            return CardioEngine.open(arg - n);
        }
        var uid = maxInt(3, maxInt(Clocks.ep(),
            maxInt(store.h32(SessionStore.H_UID), ProfileStore.lastUid()) + 1));
        var changed = SessionCore.beginPrep(arg, uid);
        if (Preloader.startPlan(arg)) { return changed; }
        store.initEmpty();
        return CM_UI | CM_PHASE;
    }

    function discard() as Number {
        if (SessionStore.kind() == SK_EMPTY) {
            return CM_CONSUMED;
        }
        TaskQueue.clear();
        Persistence.discarding = true;
        SessionCore.gatePending = false;
        SessionCore._emit(EV_LEAVE);
        return CM_PHASE | CM_TIMERS | CM_EVENTS | CM_PERSIST | CM_USER;
    }
}
