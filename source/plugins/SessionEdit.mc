import Toybox.Lang;

module SessionEdit {
    const SWAP = 6;
    const GROUP = 7;
    const ADD = 8;
    const COUNT = 9;
    const LOAD_SWAP = 0;
    const LOAD_GROUP = 1;
    const APPLY_SWAP = 256;
    const APPLY_ADD = 512;
    const CHANGED = CM_PHASE | CM_CURSOR | CM_ORDER | CM_DRAFT | CM_TIMERS | CM_PERSIST | CM_USER;

    var choices as ByteArray = new [15]b;
    var count = 0;
    var group = 0;
    var candidate as ByteArray? = null;
    var groups as Array<String> = ["가슴", "등", "하체", "어깨", "팔", "코어"];

    function hasChoice(ex as Number) as Boolean {
        for (var i = 0; i < count; i++) { if (choices[i] == ex) { return true; } }
        return false;
    }

    function step(job as Number) as Number {
        var store = SessionStore;
        if (job == LOAD_GROUP || job == LOAD_SWAP) {
            count = 0;
            if (job == LOAD_GROUP) {
                for (var i = 0; i < Catalog.count(); i++) {
                    var ex = Catalog.exAt(i);
                    if (Catalog.muscle(ex) == group && Catalog.exists(ex)) { choices[count] = ex; count++; }
                }
                if (count > 0) {
                    Preloader.groupNames(group, -1, true);
                    UiState.push(ADD);
                }
            } else {
                var old = SessionCore.targetEx();
                if (old == NO_IDX) { return CM_UI; }
                var mask = 0;
                for (var j = 0; j < 4; j++) {
                    var ex2 = Catalog.swapAt(old, j);
                    if (Catalog.exists(ex2) && ex2 != old) {
                        choices[count] = ex2;
                        count++;
                        mask |= 1 << Catalog.muscle(ex2);
                    }
                }
                for (var g = 0; g < 6; g++) {
                    if ((mask & (1 << g)) != 0) { Preloader.groupNames(g, -1, true); }
                }
                if (count > 0) { UiState.push(SWAP); }
            }
            return CM_UI;
        }

        var id = job & 0xFF;
        var target = store.slotOf(id);
        var h = target < 0 ? Preloader.history(id) : null;
        if (target < 0 && Preloader.readFailed) { return CM_UI; }
        var m = change(id, job < APPLY_ADD, h);
        if ((m & CM_PERSIST) != 0) {
            UiState.depth = 0;
            Catalog.pruneNames();
            ViewModel.clearNames();
        }
        return CM_UI | m;
    }

    function orderedGroup(index as Number) as Number {
        var mask = 0;
        var r = Catalog.routineIndexOf(SessionStore.h8(SessionStore.H_ROUTINE));
        for (var i = 0; r >= 0 && i < Catalog.itemCount(r); i++) {
            mask |= 1 << Catalog.muscle(Catalog.itemEx(r, i));
        }
        for (var pass = 1; pass >= 0; pass--) {
            for (var g = 0; g < 6; g++) {
                if (((mask >> g) & 1) == pass) {
                    if (index == 0) { return g; }
                    index--;
                }
            }
        }
        return 0;
    }

    function _append(s as Number, n as Number) as Void {
        var store = SessionStore;
        var base = store.slFirst(s) + store.slN(s);
        var prev = base - 1;
        while (prev >= store.slFirst(s) && !store.isMain(prev)) { prev--; }
        var kg = prev >= store.slFirst(s) ? store.stPKg(prev) : (Catalog.usesWeight(store.slEx(s)) ? KG_UNSET : 0);
        var reps = prev >= store.slFirst(s) ? store.stPReps(prev) : store.slMin(s);
        for (var i = 0; i < n; i++) { store.insertSet(s, base + i, KIND_MAIN, kg, reps); }
    }

    function change(ex as Number, swap as Boolean, history as ByteArray?) as Number {
        var store = SessionStore;
        var p = SessionCore.phase();
        var old = store.curSlot();
        var dst = store.slotOf(ex);
        var n = 1;
        var removed = 0;
        var reuse = false;
        var first = 0;
        var end = 0;
        if (swap) {
            if (dst == old || SessionCore.target() == NO_IDX) { return CM_CONSUMED; }
            first = store.slFirst(old);
            end = first + store.slN(old);
            n = 0;
            for (var i = first; i < end; i++) {
                if (store.stStatus(i) == ST_PENDING) {
                    removed++;
                    if (store.isMain(i)) { n++; }
                }
            }
            reuse = removed == end - first;
        }
        if (!Catalog.exists(ex) || n < 1 || store.nSets() - removed + n > MAX_SETS
            || (dst >= 0 ? store.mainCount(dst) + n > MAX_MAIN_PER_SLOT : !reuse && store.nSlots() == MAX_SLOTS)) {
            return CM_CONSUMED;
        }
        // Preserve completed sets, their indices within each kind, and the rest owner.
        if (swap) {
            for (var j = end - 1; j >= first; j--) {
                if (store.stStatus(j) == ST_PENDING) { store.eraseUnrecorded(j, old); }
            }
            if (reuse && dst >= 0) {
                store.eraseSlot(old);
                dst = store.slotOf(ex);
            }
        }
        if (dst >= 0) {
            _append(dst, n);
            var flags = store._so(dst) + SessionStore.SR_FLAGS;
            store.p8(flags, store.h8(flags) & ~SLF_EXCLUDED);
        } else {
            dst = Planner.configure(reuse ? old : -1, ex, -1, -1);
            Planner.fill(dst, n, KG_UNSET, history);
        }
        if (swap) {
            if (!reuse) {
                // Place the substitute immediately after the retained, completed slot.
                for (var k = 0; k + 1 < store.nSlots(); k++) {
                    if (store.orderAt(k) == old) { store.moveBefore(dst, store.orderAt(k + 1)); break; }
                }
            }
            _target(store.firstPendingOf(dst), p);
        } else if (p == PH_ALL_DONE) {
            _target(store.firstPendingOf(dst), p);
        }
        store.setSflag(SFL_MODIFIED | SFL_ROUTINE_EDIT, true);
        return CHANGED;
    }

    function adjust(dir as Number) as Number {
        var store = SessionStore;
        var s = store.curSlot();
        var t = SessionCore.target();
        var p = SessionCore.phase();
        if (dir > 0) {
            if (store.nSets() >= MAX_SETS || store.mainCount(s) >= MAX_MAIN_PER_SLOT) { return CM_CONSUMED; }
            _append(s, 1);
        } else {
            var f = store.slFirst(s);
            var i = f + store.slN(s) - 1;
            while (i >= f && !store.isMain(i)) { i--; }
            if (i < f || store.stStatus(i) == ST_DONE) { return CM_CONSUMED; }
            var removeWarmup = store.slN(s) == 2 && store.mainCount(s) == 1
                && store.stStatus(i == f ? f + 1 : f) == ST_PENDING;
            if (store.nSlots() == 1 && (store.slN(s) == 1 || removeWarmup)) { return Lifecycle.discard(); }
            store.eraseUnrecorded(i, s);
            if (removeWarmup) { store.eraseUnrecorded(f, s); }
            if (store.slN(s) == 0) { store.eraseSlot(s); }
            if (i == t || removeWarmup) {
                _target(store.nextTarget(), p);
                UiState.depth = 0;
            }
        }
        if (p == PH_ALL_DONE) { _target(store.nextTarget(), p); UiState.depth = 0; }
        store.setSflag(SFL_MODIFIED | SFL_ROUTINE_EDIT, true);
        return CHANGED;
    }

    function _target(i as Number, p as Number) as Void {
        var store = SessionStore;
        if (i != NO_IDX && SessionCore.isRest(p)) {
            store.selectSet(i);
        } else {
            SessionCore._toPrep(i);
        }
    }

    // Take the routine snapshot before the durable EMPTY image replaces the workout.
    function capture() as Void {
        var store = SessionStore;
        if (!store.hasSflag(SFL_ROUTINE_EDIT) || candidate != null) { return; }
        var n = store.nSlots();
        var row = new [2 + n * 3]b;
        row[0] = store.h8(SessionStore.H_ROUTINE);
        var count = 0;
        for (var i = 0; i < n; i++) {
            var s = store.orderAt(i);
            var main = store.mainCount(s);
            if ((store.h8(store._so(s) + SessionStore.SR_FLAGS) & SLF_EXCLUDED) != 0) {
                main = 0;
                var end = store.slFirst(s) + store.slN(s);
                for (var j = store.slFirst(s); j < end; j++) {
                    if (store.isMain(j) && store.stStatus(j) == ST_DONE) { main++; }
                }
            }
            if (main > 0) {
                var o = 2 + count * 3;
                row[o] = store.slEx(s);
                row[o + 1] = main;
                row[o + 2] = store.slRestSec(s) / 5;
                count++;
            }
        }
        row[1] = count;
        if (count > 0) { candidate = count == n ? row : row.slice(0, 2 + count * 3); }
    }

    function commit() as Number {
        var row = candidate;
        if (row == null || Persistence.profileLocked) { return CM_CONSUMED; }
        ProfileStore.commitRoutine(row);
        candidate = null;
        return CM_PROFILE | CM_UI;
    }
}
