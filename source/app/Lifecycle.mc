import Toybox.Lang;

module Lifecycle {
    function action(code as Number, arg as Number) as Number {
        switch (code) {
            case A_START_SESSION:
                if (!Preloader.available || Persistence.sessionLocked || SessionCore.phase() != PH_IDLE
                    || SessionStore.h8(SessionStore.H_PIN_SLOT) != NO_IDX
                    || arg < 0 || arg >= Catalog.routineCount() + 2) {
                    return CM_CONSUMED;
                }
                if (arg >= Catalog.routineCount()) {
                    Preloader.clearNames();
                    ViewModel.clearNames();
                    return CardioEngine.open(arg - Catalog.routineCount());
                }
                var uid = maxInt(3, maxInt(Clocks.ep(),
                    maxInt(SessionStore.h32(SessionStore.H_UID), ProfileStore.lastUid()) + 1));
                var m = SessionCore.beginPrep(arg, uid);
                if (!Preloader.startPlan(arg)) {
                    SessionStore.initEmpty();
                    return CM_UI | CM_PHASE;
                }
                return m;
            case A_RESUME_SESSION:
                if (arg == RESUME_DISCARD) {
                    return discard();
                }
                if (arg == RESUME_SAVE_END) {
                    SessionCore.gatePending = false;
                    return action(A_FINISH_SESSION, 0);
                }
                return SessionCore.resume(arg);
            case A_FINISH_SESSION:
                // A warmup-only session must not push skipped rounds into history.
                if (!_mainDone()) {
                    return discard();
                }
                return SessionCore.apply(code, arg);
            case A_DISCARD_SESSION:
                return discard();
        }
        return SessionCore.apply(code, arg);
    }

    function _mainDone() as Boolean {
        for (var i = SessionStore.nSets() - 1; i >= 0; i--) {
            if (SessionStore.isMain(i) && SessionStore.stStatus(i) == ST_DONE) {
                return true;
            }
        }
        return false;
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
