import Toybox.Lang;
import Toybox.Test;

module SessionCoreTest {
    (:test, :suiteF)
    function dispatcherHomeToWorkout(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.fakeStorage();
        Dispatcher.frameDrawn();
        Persistence.loaded = true;
        Persistence.available = true;
        SessionCore.restore();
        // 목록은 DOWN = 다음(+1) · UP = 이전(-1). 숫자(무게·횟수·PIN)는 UP = +1.
        if (ViewModel.argument(ViewModel.U_HOME_MOVE, ViewModel.DOWN) != 1 || ViewModel.argument(ViewModel.U_HOME_MOVE, ViewModel.UP) != -1
            || !ViewModel.refresh(CM_ALL) || !Dispatcher.key(ViewModel.START) || SessionCore.phase() != PH_PREPARING) { return false; }
        for (var i = 0; i < 12; i++) {
            Dispatcher.key(ViewModel.START);
        }
        // Allow one name-load pass and one history pass per item, then the ready pass.
        var planPasses = 2 * Catalog.itemCount(ViewModel.home) + 1;
        for (var j = 0; j < planPasses && SessionCore.phase() == PH_PREPARING; j++) {
            if (!Scheduler.fireNext()) { break; }
        }
        if (SessionCore.phase() != PH_PREP) {
            logger.debug("Routine preparation ended in phase " + SessionCore.phase());
            return false;
        }
        // HOME → START → PREPARING → PH_PREP(①) → START → IN_SET(②) → START → REST(③) → START → IN_SET
        if (SessionCore.buf[SessionCore.H_SEQ] != 0 || Persistence.fakeWrites != 0 || !ViewModel.refresh(CM_ALL)) { return false; }
        Dispatcher.key(ViewModel.MENU_KEY);   // 설정 목록 (≥3개): DOWN 0 → 1, UP 1 → 0
        Dispatcher.key(ViewModel.DOWN);
        var down = ViewModel.cursor();
        Dispatcher.key(ViewModel.UP);
        if (down != 1 || ViewModel.cursor() != 0 || ViewModel.menuCount < 3) { return false; }
        Dispatcher.key(ViewModel.BACK);
        Dispatcher.key(ViewModel.START);
        if (SessionCore.phase() != PH_IN_SET || Persistence.fakeWrites != 0 || !ViewModel.refresh(CM_ALL)) { return false; }
        Dispatcher.key(ViewModel.START);
        if (SessionCore.phase() != PH_REST_RUNNING || Persistence.fakeWrites != 0 || !ViewModel.refresh(CM_ALL)) { return false; }
        ViewModel.openPin();   // PIN 은 숫자: UP +15초, DOWN -15초
        var sec = ViewModel.pinSeconds;
        Dispatcher.key(ViewModel.UP);
        var up = ViewModel.pinSeconds;
        Dispatcher.key(ViewModel.DOWN);
        if (up != sec + PIN_STEP_SEC || ViewModel.pinSeconds != sec) { return false; }
        Dispatcher.key(ViewModel.BACK);
        Dispatcher.key(ViewModel.START);
        if (SessionCore.phase() != PH_IN_SET || SessionCore.undoEligible() || Persistence.fakeWrites != 0) { return false; }
        // The first flush must produce a valid SHA-256-sealed A/B image.
        Dispatcher.onSlot(Scheduler.S_FLUSH);
        var g = readU32(SessionCore.buf, SessionCore.H_GEN) & 1;
        if (Persistence.fakeWrites != 1 || SessionCore.validate(Persistence.read(1 + g), g) != SessionCore.V_OK
            || !ViewModel.refresh(CM_ALL)) { return false; }
        Fixture.at(1800000);   // 이어하기 게이트 (3개 목록)
        SessionCore.restore();
        Dispatcher.key(ViewModel.DOWN);
        var gate = ViewModel.gate;
        Dispatcher.key(ViewModel.UP);
        return SessionCore.gatePending && gate == 1 && ViewModel.gate == 0 && ViewModel.refresh(CM_ALL);
    }

    (:test, :suiteE)
    function firstSetAndPreparation(logger as Test.Logger) as Boolean {
        Fixture.reset();
        SessionCore.beginPrep(0, Fixture.EPOCH);
        Fixture.slot(Fixture.BAR, 900, 8, 2);
        for (var i = 0; i < 20; i++) {
            if (ViewModel.current(ViewModel.START) != A_NONE || SessionCore.dispatch(A_COMPLETE_SET, 0) != CM_CONSUMED) {
                return false;
            }
        }
        Fixture.ready();
        // ① PREP: START = 기록 진입, BACK = 단위 순환, UP/DOWN = 무게, COMPLETE 직접 불가
        if (SessionCore.phase() != PH_PREP || SessionCore.buf[SessionCore.H_CURSET] != 0 || SessionCore.buf[SessionCore.H_SEQ] != 0
            || ViewModel.current(ViewModel.START) != A_ENTER_SET || ViewModel.current(ViewModel.BACK) != ViewModel.U_STEP
            || ViewModel.current(ViewModel.UP) != A_ADJ_WEIGHT || ViewModel.current(ViewModel.HOLD_BACK) != ViewModel.U_REORDER
            || SessionCore.dispatch(A_COMPLETE_SET, 0) != CM_CONSUMED || SessionCore.needsTick()) { return false; }
        SessionCore.dispatch(A_ENTER_SET, 0);
        if (SessionCore.phase() != PH_IN_SET || ViewModel.current(ViewModel.START) != A_COMPLETE_SET
            || ViewModel.current(ViewModel.BACK) != ViewModel.U_FIELD || ViewModel.current(ViewModel.UP) != A_ADJ_REPS) { return false; }
        Fixture.start(Fixture.TIMED, 0, 60, 1);
        return SessionCore.phase() == PH_TIMED_PREP && ViewModel.current(ViewModel.START) == A_TIMED_START
            && ViewModel.current(ViewModel.BACK) == ViewModel.U_STEP && ViewModel.current(ViewModel.UP) == A_ADJ_REPS;
    }

    // 0초 → REST_OVERTIME(+여유 진동, 1Hz) → +900초 → REST_OVERTIME_SLEEP(0Hz). 버튼 의미 불변.
    (:test, :suiteD)
    function restOvertimeAndSleep(logger as Test.Logger) as Boolean {
        Fixture.reset();
        SessionCore.beginPrep(0, Fixture.EPOCH);
        Fixture.slot(Fixture.BAR, 900, 8, 1);
        Fixture.slot(Fixture.TIMED, 0, 60, 2);
        Fixture.ready();
        Fixture.doSet();
        if (ViewModel.current(ViewModel.BACK) != ViewModel.U_STEP || ViewModel.current(ViewModel.UP) != A_ADJ_REPS
            || SessionCore.restRemainMs() != 150000 || SessionCore.buf[SessionCore.H_REST5] != 30) { return false; }
        SessionCore.evN = 0;
        Fixture.at(149999);
        if (SessionCore.normalize() != 0 || !SessionCore.needsTick() || SessionCore.msToNextTick() != 1) { return false; }
        Fixture.at(150000);
        SessionCore.normalize();
        if (SessionCore.phase() != PH_REST_OVERTIME || SessionCore.evN != 1 || SessionCore.ev[0] != EV_REST_DUE
            || !SessionCore.needsTick() || SessionCore.overtimeMs() != 0 || SessionCore.msToNextTick() != 1000) { return false; }
        Fixture.at(150400);
        if (SessionCore.overtimeMs() != 400 || SessionCore.msToNextTick() != 600
            || ViewModel.current(ViewModel.START) != A_ENTER_SET || ViewModel.current(ViewModel.BACK) != ViewModel.U_STEP) { return false; }
        Fixture.at(1049999);
        if (SessionCore.normalize() != 0 || SessionCore.phase() != PH_REST_OVERTIME) { return false; }
        Fixture.at(1050000);
        SessionCore.normalize();
        if (SessionCore.phase() != PH_REST_OVERTIME_SLEEP || SessionCore.evN != 1 || SessionCore.needsTick()
            || SessionCore.overtimeMs() != OVERTIME_SLEEP_MS) { return false; }
        // 꺼진 동안 지난 deadline: 진동 없이 OVERTIME(+100초) / SLEEP(+1000초) 로 복원
        SessionCore.dispatch(A_UNDO_LAST, 0);
        SessionCore.evN = 0;
        Fixture.at(2000000);
        SessionCore.dispatch(A_COMPLETE_SET, 0);
        SessionCore.checkpoint();
        Fixture.at(2250000);
        SessionCore.restore();
        if (SessionCore.phase() != PH_REST_OVERTIME || SessionCore.overtimeMs() != 100000) { return false; }
        Fixture.at(3150000);
        SessionCore.restore();
        if (SessionCore.phase() != PH_REST_OVERTIME_SLEEP || SessionCore.evN != 1) { return false; }
        SessionCore.dispatch(A_ENTER_SET, 0);
        return SessionCore.phase() == PH_TIMED_PREP && !SessionCore.undoEligible();
    }

    // REST_PIN: 실제 경과 기준 즉시 차감/초과 재계산 (docs/10 §2-4), 무진동.
    (:test, :suiteD)
    function restPinElapsed(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 8, 3);
        Fixture.doSet();
        SessionCore.evN = 0;
        Fixture.at(30000);
        SessionCore.dispatch(A_REST_PIN, 90);   // 경과 30 → 남은 60
        if (SessionCore.phase() != PH_REST_RUNNING || SessionCore.restRemainMs() != 60000
            || SessionCore.buf[SessionCore.H_REST5] != 18 || SessionCore.slRestSec(0) != 90
            || SessionCore.buf[SessionCore.H_PIN_OWNER] != Fixture.BAR || readU16(SessionCore.buf, SessionCore.H_PIN_SEC) != 90) { return false; }
        Fixture.at(70000);
        SessionCore.dispatch(A_REST_PIN, 60);   // 경과 70 ≥ 60 → +10 초과
        if (SessionCore.phase() != PH_REST_OVERTIME || SessionCore.overtimeMs() != 10000 || SessionCore.evN != 0) { return false; }
        Fixture.at(80000);
        SessionCore.dispatch(A_REST_PIN, 120);  // 경과 80 → 남은 40 (카운트다운 복귀 = 남은 진동 취소 이벤트만)
        if (SessionCore.phase() != PH_REST_RUNNING || SessionCore.restRemainMs() != 40000
            || SessionCore.evN != 1 || SessionCore.ev[0] != EV_ENTER_SET) { return false; }
        SessionCore.evN = 0;
        Fixture.at(1020000);                   // 늦게 깨어남: 이미 +900 → 바로 SLEEP, 진동 없음
        SessionCore.normalize();
        if (SessionCore.phase() != PH_REST_OVERTIME_SLEEP || SessionCore.evN != 0) { return false; }
        SessionCore.dispatch(A_REST_PIN, 300);  // 경과 1020 → +720 초과
        if (SessionCore.phase() != PH_REST_OVERTIME || SessionCore.overtimeMs() != 720000) { return false; }
        SessionCore.checkpoint();
        SessionCore.seal();
        Fixture.at(1021500);
        SessionCore.restore();
        return SessionCore.validate(SessionCore.buf, 0) == SessionCore.V_OK
            && SessionCore.phase() == PH_REST_OVERTIME && SessionCore.overtimeMs() == 721500;
    }

    (:test, :suiteD)
    function timedEarlyAndCorrection(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.TIMED, 0, 300, 2);
        ViewModel.action(ViewModel.U_STEP, 0);
        if (ViewModel.argument(A_ADJ_REPS, ViewModel.UP) != 10) { return false; }
        ViewModel.action(ViewModel.U_STEP, 0);
        if (ViewModel.argument(A_ADJ_REPS, ViewModel.DOWN) != -1) { return false; }
        SessionCore.dispatch(A_TIMED_START, 0);
        Fixture.at(32000);
        if (ViewModel.current(ViewModel.BACK) != A_NONE || ViewModel.current(ViewModel.MENU_KEY) != ViewModel.U_PAUSE_MENU) { return false; }
        SessionCore.dispatch(A_TIMED_PAUSE, 0);
        Fixture.at(62000);
        if (SessionCore.timedRecordSec() != 32 || ViewModel.current(ViewModel.BACK) != A_TIMED_FINISH
            || ViewModel.argument(A_ADJ_REPS, ViewModel.UP) != TIMED_FIX_SEC) { return false; }
        SessionCore.dispatch(A_TIMED_FINISH, 0);
        if (SessionCore.setWord(0, SessionCore.SE_VREPS) != 32 || SessionCore.phase() != PH_REST_RUNNING) { return false; }
        SessionCore.dispatch(A_ENTER_SET, 0);
        // 실기기에서는 Dispatcher 가 입력마다 ev 를 비운다 (4칸 버퍼). 같은 경계를 재현해 뒤의 EV_TIMED_DONE 이
        // 넘침으로 버려지지 않게 하고, 새 시간 세트 시작이 진입 신호(FIT 지연 LAP 해제) 1건만 내는지 확인한다.
        SessionCore.evN = 0;
        SessionCore.dispatch(A_TIMED_START, 0);
        if (SessionCore.evN != 1 || SessionCore.ev[0] != EV_ENTER_SET) { return false; }
        Fixture.at(72000);
        SessionCore.dispatch(A_TIMED_PAUSE, 0);
        SessionCore.dispatch(A_ADJ_REPS, 5);
        Fixture.at(100000);
        SessionCore.dispatch(A_TIMED_START, 0);
        Fixture.at(389999);
        if (SessionCore.normalize() != 0) { return false; }
        Fixture.at(390000);
        SessionCore.normalize();
        if (SessionCore.phase() != PH_TIMED_DONE || SessionCore.timedRecordSec() != 305 || SessionCore.ev[SessionCore.evN - 1] != EV_TIMED_DONE
            || SessionCore.needsTick() || ViewModel.current(ViewModel.BACK) != A_NONE) { return false; }
        SessionCore.dispatch(A_ADJ_REPS, -5);
        SessionCore.dispatch(A_ADJ_REPS, 5);
        SessionCore.evN = 0;
        SessionCore.dispatch(A_COMPLETE_SET, 0);
        // 마지막 세트 수동 완료 → ALL_DONE, 진동 이벤트 없음
        if (SessionCore.setWord(1, SessionCore.SE_VREPS) != 305 || SessionCore.phase() != PH_ALL_DONE || SessionCore.evN != 1
            || SessionCore.ev[0] != EV_SET_DONE) { return false; }
        SessionCore.dispatch(A_UNDO_LAST, 0);
        return SessionCore.phase() == PH_TIMED_DONE && SessionCore.timedRecordSec() == 305;
    }

    (:test, :suiteE)
    function gatesAndUndoBoost(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 8, 1);
        Fixture.doSet();
        Fixture.at(10000);
        if (!SessionCore.undoBoosted()) { return false; }
        Fixture.at(10001);
        if (SessionCore.undoBoosted() || !SessionCore.undoEligible()) { return false; }
        Fixture.at(1799000);
        SessionCore.restore();
        if (SessionCore.gatePending) { return false; }
        Fixture.at(1800000);
        SessionCore.restore();
        if (!SessionCore.gatePending) { return false; }
        Scheduler.useFake(1000, Fixture.EPOCH - 1);
        Scheduler.sync();
        SessionCore.restore();
        return SessionCore.gatePending && SessionCore.undoEligible();
    }

    (:test, :suiteE)
    function reorderPinAndRestOwner(logger as Test.Logger) as Boolean {
        Fixture.reset();
        SessionCore.beginPrep(0, Fixture.EPOCH);
        Fixture.slot(Fixture.BAR, 900, 8, 2);
        Fixture.slot(Fixture.DB, 150, 8, 2);
        Fixture.ready();
        Fixture.doSet();
        Fixture.at(5000);
        ViewModel.openPin();
        if (ViewModel.pinSlot != 0 || ViewModel.pinEx != Fixture.BAR) { return false; }
        SessionCore.dispatch(A_MOVE_NEXT, 1);
        if (SessionCore.buf[SessionCore.H_CURSLOT] != 1 || SessionCore.buf[SessionCore.H_RESTOWNER] != 0 || SessionCore.restRemainMs() != 145000) {
            return false;
        }
        SessionCore.dispatch(A_REST_PIN, (ViewModel.pinSlot << 16) | 180);
        ViewModel.depth = 0;
        if (!ViewModel.openReorder() || ViewModel.pinned != 0 || ViewModel.slots[0] != 0) { return false; }
        SessionCore.dispatch(A_MOVE_NEXT, 0);
        return SessionCore.buf[SessionCore.H_CURSLOT] == 0 && SessionCore.buf[SessionCore.H_RESTOWNER] == 0 && SessionCore.restRemainMs() == 175000
            && SessionCore.buf[SessionCore.H_SWITCHED] == 1 && SessionCore.slRestSec(1) == 150;
    }

    (:test, :suiteA)
    function capacityAndInsertion(logger as Test.Logger) as Boolean {
        Fixture.reset();
        SessionCore.beginPrep(0, Fixture.EPOCH);
        for (var s = 0; s < 16; s++) {
            Fixture.slot(Fixture.BAR, 900, 8, s < 2 ? 20 : 1);
        }
        var before = Bytes.clone(SessionCore.buf);
        // insert → remove 바이트 왕복 동일 (Set + SetPrevReps memmove), 완료 세트·범위 밖 제거 거절
        SessionCore.stSetPrevReps(21, 9);
        SessionCore.stSetPrevKg(21, 500);
        var mid = Bytes.clone(SessionCore.buf);
        if (SessionCore.insertSet(1, 21, KIND_WARMUP, 550, 8) != 21 || SessionCore.stPrevReps(22) != 9
            || SessionCore.stPrevKg(22) != 500 || SessionCore.stPrevKg(21) != KG_UNSET
            || SessionCore.stPrevReps(21) != PREV_NONE || !SessionCore.removeSet(21) || !Fixture.equal(mid, SessionCore.buf)
            || SessionCore.removeSet(54) || SessionCore.removeSet(-1)) { return false; }
        SessionCore.stSetPrevReps(21, PREV_NONE);
        SessionCore.stSetPrevKg(21, KG_UNSET);
        SessionCore.stSetStatus(0, ST_DONE);
        if (SessionCore.removeSet(0)) { return false; }
        SessionCore.stSetStatus(0, ST_PENDING);
        if (SessionCore.addSlot(Fixture.DB, 8, 12, 30, 0, 0) != -1
            || SessionCore.insertSet(0, 0, KIND_MAIN, 900, 8) != -1 || !Fixture.equal(before, SessionCore.buf)) {
            return false;
        }
        var a = SessionCore.setByte(0, SessionCore.SE_UID);
        var b = SessionCore.setByte(20, SessionCore.SE_UID);
        if (SessionCore.insertSet(0, 0, KIND_WARMUP, 550, 8) != 0
            || SessionCore.insertSet(1, 25, KIND_WARMUP, 550, 8) != 25
            || SessionCore.insertSet(15, 56, KIND_WARMUP, 550, 8) != 56
            || SessionCore.appendSet(15, KIND_DROP, 550, 8) != 57
            || SessionCore.appendSet(15, KIND_DROP, 550, 8) != 58
            || SessionCore.appendSet(15, KIND_DROP, 550, 8) != 59
            || SessionCore.appendSet(15, KIND_DROP, 550, 8) != -1) {
            return false;
        }
        // 감사 P0: 활성 60개에서 W1 A/B 교대 취소·재추가 → UID 61..255, 포화 시 미사용 최소 양수(55).
        // 앱이 발급한 UID 는 부팅 검증(uid ≥ 1 · 중복 없음)을 항상 통과해야 한다.
        for (var k = 0; k < 200; k++) {
            var at = (k % 2) * 25;
            if (!SessionCore.removeSet(at) || SessionCore.insertSet(at / 25, at, KIND_WARMUP, 550, 8) != at) {
                return false;
            }
        }
        SessionCore.slSetRest5(0, 255);
        SessionCore.slSetRest5(0, 256);
        Fixture.ready();
        SessionCore.seal();
        return SessionCore.setByte(1, SessionCore.SE_UID) == a && SessionCore.setByte(21, SessionCore.SE_UID) == b && SessionCore.slRestSec(0) == 1275
            && SessionCore.setByte(0, SessionCore.SE_UID) == 63 && SessionCore.setByte(25, SessionCore.SE_UID) == 64
            && SessionCore.buf[SessionCore.H_NSETS] == 60 && SessionCore.validate(SessionCore.buf, 0) == SessionCore.V_OK;
    }

    (:test, :suiteD)
    function timedResumeExcludesDowntime(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.TIMED, 0, 300, 1);
        SessionCore.dispatch(A_TIMED_START, 0);
        Fixture.at(32000);
        SessionCore.checkpoint();
        SessionCore.seal();
        if (SessionCore.validate(SessionCore.buf, 0) != SessionCore.V_OK) { return false; }
        Fixture.at(90000);
        SessionCore.restore();
        if (SessionCore.phase() != PH_TIMED_PAUSED || SessionCore.timedRecordSec() != 32) { return false; }
        SessionCore.dispatch(A_ADJ_REPS, 5);
        SessionCore.dispatch(A_TIMED_START, 0);
        Fixture.at(91000);
        return SessionCore.timedElapsedMs() == 33000 && SessionCore.timedRecordSec() == 38;
    }

    // 이 종목 건너뛰기 + 2원화 설정 메뉴 (중복 0%) + HOLD BACK 미지원 폴백 「다른 종목 선택」.
    (:test, :suiteE)
    function endExerciseAndFallbackMenu(logger as Test.Logger) as Boolean {
        Fixture.reset();
        SessionCore.beginPrep(0, Fixture.EPOCH);
        Fixture.slot(Fixture.BAR, 900, 8, 2);
        Fixture.slot(Fixture.DB, 150, 8, 2);
        Fixture.ready();
        // HOLD START 삭제 (START 즉시 반응): 종료는 HOLD UP 설정 → 운동 종료. U_END 는 비파괴 종료 확인만 연다.
        if (ViewModel.current(ViewModel.HOLD_START) != A_NONE || ViewModel.action(ViewModel.U_END, 0) != CM_UI
            || ViewModel.overlay() != ViewModel.CONFIRM || Persistence.discarding) { return false; }
        ViewModel.depth = 0;
        ViewModel.openMenu();
        if (ViewModel.menuCount != 5 || ViewModel.menu[0] != A_INSERT_SET || ViewModel.menu[1] != A_END_EXERCISE
            || ViewModel.menu[2] != ViewModel.U_COUNT || ViewModel.menu[3] != ViewModel.U_END || ViewModel.menu[4] != ViewModel.U_REORDER
            || !ViewModel._menuLabel(ViewModel.menu[4]).equals("다른 종목 선택")) { return false; }
        ViewModel.depth = 0;
        InputAdapter.enabled = true;   // HOLD BACK 검증 통과 시 폴백 숨김
        ViewModel.openMenu();
        if (ViewModel.menuCount != 4 || ViewModel.menu[3] != ViewModel.U_END) { return false; }
        ViewModel.depth = 0;
        InputAdapter.enabled = false;
        SessionCore.dispatch(A_END_EXERCISE, 0);
        if (SessionCore.phase() != PH_PREP || SessionCore.buf[SessionCore.H_CURSLOT] != 1 || SessionCore.stStatus(0) != ST_SKIPPED
            || SessionCore.stStatus(1) != ST_SKIPPED || !SessionCore.hasSflag(SFL_MODIFIED)) { return false; }
        Fixture.doSet();
        ViewModel.openMenu();   // 휴식: 10초 내 되돌리기 부스팅 → 휴식 시간 변경 → 운동 종료 (후보 없음: 폴백 없음)
        if (ViewModel.menuCount != 5 || ViewModel.menu[0] != A_UNDO_LAST || ViewModel.menu[1] != ViewModel.U_PIN
            || ViewModel.menu[2] != ViewModel.U_COUNT || ViewModel.menu[3] != ViewModel.U_END) { return false; }
        ViewModel.depth = 0;
        Fixture.at(11000);
        ViewModel.openMenu();
        if (ViewModel.menu[0] != ViewModel.U_PIN || ViewModel.menu[1] != A_UNDO_LAST) { return false; }
        ViewModel.depth = 0;
        SessionCore.dispatch(A_ENTER_SET, 0);
        SessionCore.dispatch(A_END_EXERCISE, 0);
        return SessionCore.phase() == PH_ALL_DONE && SessionCore.sumDone == 1 && SessionCore.sumPlanned == 4
            && SessionCore.dispatch(A_END_EXERCISE, 0) == CM_CONSUMED;
    }

    // 휴식 종료 3회 (160 ON / 550 주기), 시간 완료 2회 (180 / 550), 세트 저장·세션 종료 무진동.
    (:test, :suiteF)
    function vibrationAndSilentLastSet(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        Fixture.doSet();
        Dispatcher.drainEvents();
        if (Feedback.remaining() != 0 || Scheduler.isActive(Scheduler.S_VIBE)) { return false; }
        Fixture.at(150000);
        SessionCore.normalize();
        Dispatcher.drainEvents();
        if (Feedback.remaining() != 2 || Feedback.onMs() != 160 || Feedback.periodMs() != 550
            || Scheduler.dueOf(Scheduler.S_VIBE) != 150550) { return false; }
        // 감사 P1: 첫 진동 직후 150→180초 연장 → 카운트다운 복귀, 이전 만료의 남은 진동 취소.
        var m = SessionCore.dispatch(A_REST_PIN, 180);
        Dispatcher.drainEvents();
        if ((m & CM_EVENTS) == 0 || SessionCore.restRemainMs() != 30000 || Feedback.remaining() != 0
            || Scheduler.isActive(Scheduler.S_VIBE)) { return false; }
        // 감사 P1: RTC 무효 재부팅 복원 휴식은 경과 불명 → 300초로 고정해도 SLEEP(0Hz) 유지, 설정값만 저장.
        SessionCore.checkpoint();
        Scheduler.useFake(150000, 1000);
        Scheduler.sync();
        SessionCore.restore();
        SessionCore.dispatch(A_REST_PIN, 300);
        if (SessionCore.phase() != PH_REST_OVERTIME_SLEEP || SessionCore.slRestSec(0) != 300) { return false; }
        for (var i = 0; i < 4; i++) {
            Feedback.pulse();
        }
        if (Feedback.remaining() != 0) { return false; }
        Feedback.event(EV_REST_DUE);
        SessionCore.dispatch(A_ENTER_SET, 0);   // 진입 → 남은 진동 취소
        Dispatcher.drainEvents();
        if (Feedback.remaining() != 0 || Scheduler.isActive(Scheduler.S_VIBE)) { return false; }
        SessionCore.dispatch(A_COMPLETE_SET, 0);
        Dispatcher.drainEvents();
        if (SessionCore.phase() != PH_ALL_DONE || Feedback.remaining() != 0 || Scheduler.isActive(Scheduler.S_VIBE)) {
            return false;
        }
        Feedback.event(EV_TIMED_DONE);
        if (Feedback.remaining() != 1 || Feedback.onMs() != 180 || Feedback.periodMs() != 550
            || Scheduler.dueOf(Scheduler.S_VIBE) != 150550) { return false; }
        Feedback.event(EV_SET_DONE); // Saving a timed set cancels its queued reminder tap.
        if (Feedback.remaining() != 0 || Scheduler.isActive(Scheduler.S_VIBE)) { return false; }
        Feedback.event(EV_TIMED_DONE);
        SessionCore.dispatch(A_FINISH_SESSION, 0);
        Dispatcher.drainEvents();
        return SessionCore.phase() == PH_FINISHING && Feedback.remaining() == 0 && !Scheduler.isActive(Scheduler.S_VIBE);
    }

    // 화면 1프레임 (Dispatcher 와 같은 경로) → "큰 숫자|추천 줄". 다르면 실제 값을 남긴다.
    (:suiteF)
    function _see(logger as Test.Logger, want as String) as Boolean {
        Dispatcher.prepareFrame();
        Dispatcher.frameDrawn();
        var got = ViewModel.value + "|" + ViewModel.line2;
        if (!got.equals(want)) {
            logger.debug("frame " + got + " != " + want);
            return false;
        }
        return true;
    }

    // W2E 실기기 버그: SCR_WORK 에서 횟수를 UP/DOWN 하면 「N회 추천」이 같이 따라 바뀌었다.
    // 추천 줄은 세트의 추천(수동 횟수 무시)에 고정되고, 기록 화면 무게 수정(BACK → UP)에서만 Epley 로 다시 계산된다.
    // 누름 미리보기·원복, 미달 감량 힌트, 웜업도 같은 규칙.
    (:test, :suiteF)
    function workRepsKeepRecommendation(logger as Test.Logger) as Boolean {
        Fixture.reset();
        Fixture.start(Fixture.BAR, 400, 10, 3);
        Fixture.prev(0, 400, 10);
        Persistence.loaded = true;
        Dispatcher.visible = true;
        Dispatcher._framePending = false;
        Dispatcher._render(CM_ALL);
        Dispatcher.key(ViewModel.START);
        Dispatcher.key(ViewModel.UP);
        Dispatcher.key(ViewModel.UP);
        if (!_see(logger, "12|10회 추천")) { return false; }
        Dispatcher.press(ViewModel.UP);   // onKeyPressed 미리보기 → 원복
        if (!_see(logger, "13|10회 추천")) { return false; }
        Dispatcher.rollback();
        if (!_see(logger, "12|10회 추천")) { return false; }
        // 무게 수정 40 → 42.5kg: 직전 40×10 기준 Epley 8회. 기록 횟수 12회는 그대로.
        Dispatcher.key(ViewModel.BACK);
        Dispatcher.key(ViewModel.UP);
        if (!_see(logger, "42.5|8회 추천") || !ViewModel.badge.equals("12회 복귀")) { return false; }
        Dispatcher.key(ViewModel.BACK);
        if (!_see(logger, "12|8회 추천")) { return false; }
        // 42.5×12 완료 → 다음 세트 과부하 11회 추천, 기록 중 DOWN 에도 고정.
        Dispatcher.key(ViewModel.START);
        if (!_see(logger, "42.5|11회 추천")) { return false; }
        Dispatcher.key(ViewModel.START);
        for (var i = 0; i < 7; i++) {
            Dispatcher.key(ViewModel.DOWN);
        }
        if (!_see(logger, "4|11회 추천")) { return false; }
        // 42.5×4 미달 → 마지막 세트 빨강 힌트, 기록 중 UP 에도 힌트 유지.
        Dispatcher.key(ViewModel.START);
        Dispatcher.key(ViewModel.START);
        Dispatcher.key(ViewModel.UP);
        if (!_see(logger, "5|직전 4회 / 감량 권장")) { return false; }
        // 웜업 W1 (빈봉 처방 10회 추천): 기록 중 UP 에도 고정.
        Fixture.reset();
        Fixture.start(Fixture.BAR, 900, 8, 2);
        SessionCore.dispatch(A_INSERT_SET, KIND_WARMUP);
        Persistence.loaded = true;
        Dispatcher.visible = true;
        Dispatcher._framePending = false;
        Dispatcher._render(CM_ALL);
        Dispatcher.key(ViewModel.START);
        Dispatcher.key(ViewModel.UP);
        var ok = _see(logger, "11|10회 추천");
        Dispatcher.visible = false;
        return ok;
    }
}
