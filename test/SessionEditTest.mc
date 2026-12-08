import Toybox.Lang;
import Toybox.Test;

module SessionEditTest {
    (:test, :suiteD)
    function editSwapAndCommit(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 400, 8, 3);
        Fixture.doSet();
        var raw = FitSink.key(0);
        if ((SessionEdit.change(Fixture.DB, true, null) & CM_PERSIST) == 0 || SessionStore.nSlots() != 2
            || SessionStore.mainCount(0) != 1 || SessionStore.mainCount(1) != 2
            || SessionStore.stStatus(0) != ST_DONE || FitSink.key(0) != raw
            || SessionCore.targetEx() != Fixture.DB || SessionStore.restOwner() != 0) { return false; }
        SessionEdit.capture();
        if (SessionEdit.commit() != (CM_PROFILE | CM_UI)) { return false; }
        ProfileStore.seal();
        var copy = Bytes.clone(ProfileStore.buf);
        ProfileStore.initDefault(SeedMeta.SEED_REV, SeedMeta.BODY_KG_X10);
        if (ProfileStore.validate(copy, 0) != SessionStore.V_OK) { return false; }
        ProfileStore.adopt(copy);
        SessionCore.beginPrep(0, Fixture.EPOCH + 1);
        return Catalog.itemCount(0) == 2 && Catalog.itemEx(0, 1) == Fixture.DB
            && Planner.planItem(0, 0, null) == 0 && Planner.planItem(0, 1, null) == 1
            && SessionStore.mainCount(1) == 2 && SessionStore.stPReps(1) == 8;
    }

    (:test, :suiteD)
    function editMergeAndCaps(logger as Test.Logger) as Boolean {
        Fixture.reset();
        SessionCore.beginPrep(0, Fixture.EPOCH);
        Fixture.slot(Fixture.BAR, 400, 8, 2);
        Fixture.slot(Fixture.DB, 200, 8, 17);
        Fixture.ready();
        if ((SessionEdit.change(Fixture.DB, true, null) & CM_PERSIST) == 0
            || SessionStore.nSlots() != 1 || SessionStore.nSets() != 19 || SessionStore.stSlot(0) != 0) { return false; }
        SessionEdit.change(Fixture.DB, false, null);
        if (SessionStore.nSets() != 20 || SessionEdit.adjust(1) != CM_CONSUMED) { return false; }
        SessionEdit.adjust(-1);
        SessionStore.seal();
        return SessionStore.mainCount(0) == 19 && SessionStore.validate(SessionStore.buf, 0) == SessionStore.V_OK;
    }
}
