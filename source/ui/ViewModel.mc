// ui/mc — 화면 문자열·색은 변경 시점에만 계산 (docs/10 §3-4). Wireframe 은 그리기만 한다.
// docs/15 v3 무충돌 레이아웃: 활성 6밴드(B0~B7) 템플릿 + 목록 6텍스트(L1~L6) 템플릿 2종으로 10개 화면군을 채운다.
// ① PREP / ③ REST 다크 쌍둥이 · ② WORK 화이트 반전. 글리프는 ASCII + 한글만 (FR55 16B/18B.cft 검증분).
import Toybox.Graphics;
import Toybox.Lang;

module ViewModel {
    // ---- 공통 ---------------------------------------------------------------------------
    var list = false;            // true = 목록 템플릿 (L1~L6), false = 활성 템플릿 (B0~B7)
    var bg = PAL_BG;             // MainView 단일 clear 색 (WORK = 흰색)
    var title as String = "FITLOG v2";   // 활성 B2 · 목록 L1
    var hr as String = "";       // 고심박 「HR 172」 (HrSource.hrAlert 일 때만)

    // ---- 활성 템플릿 (docs/15 §1-3 B0~B7) ------------------------------------------------
    // 필 스타일: 상위 8비트는 폭(px), 하위 24비트는 RGB. 폭 0 = 채움 없는 글자.
    const PILL_WIDTH_SHIFT = 24;
    const PILL_COLOR_MASK = 0xFFFFFF;
    const PILL_WIDTH_88 = 88 << PILL_WIDTH_SHIFT;
    const LINE2_WARNING = (142 << PILL_WIDTH_SHIFT) | PAL_DANGER;
    var arc = 0;                 // B0 외곽 3px: 0 없음, >= 360 풀 링
    var arcColor = PAL_REST;
    var header as String = "";   // B1 (cy=27)
    var headerPill = PILL_WIDTH_88 | PAL_REST;
    var titleColor = PAL_TEXT;   // B2 (y=41) · L1
    var line1 as String = "";    // B5 (y=121) 직전 40kg x 10회
    var line1Color = PAL_TEXT;
    var value as String = "불러오는 중";   // B4 (cy=92)
    var color = PAL_FOCUS;       // B4 색 · 목록 L3 색
    var numeric = false;         // B4 FONT_NUMBER_MEDIUM, 아니면 FONT_TINY (미설정 등)
    var unit as String = "";     // B4 단위 (splitX + 3, y=95)
    var unitX = 104;             // splitX: 숫자 RIGHT 경계 (_bigKey 에 캐시)
    var line2 as String = "";    // B6 (cy=153) 11회 추천 / 직전 6회 / 감량 권장
    var line2Pill = PAL_GO;
    var badge as String = "";    // B7 (cy=178) BACK 필: 2.5kg / 1칸 / 40kg / 11회 복귀
    var badgePill = PAL_REST;

    // ---- 목록 템플릿 (docs/15 §1-3 L1~L6) ------------------------------------------------
    var rows as Array<String> = new Array<String>[3];   // L2 · L3(선택, TINY) · L5
    var divColor = PAL_ARC;      // L-Div
    var detail as String = "";   // L4 (L-Bar · L3 색 = color)
    var detailColor = PAL_REST;
    var footer as String = "";   // L6

    // Persistence.ERR_* (0 NONE · 1 IO · 2 FULL · 3 FUTURE · 4 SEED) → 경고 문구.
    const ERRORS = ["", "저장소 오류", "저장 공간 부족", "새 버전 데이터", "데이터 불러오기 오류"];
    var _shownSec = -1;
    // 운동 화면 구조 캐시: (phase, target) 이 같으면 제목·진행·직전 문구 재사용 (fit 0회).
    var _wKey = -1;
    var _wEx = 0;
    var _wTimed = false;
    var _wWeighted = false;
    var _wWarm = false;
    var _wNext = false;          // 휴식 중 다음 종목으로 전환 (B2 초록 「다음> 」)
    var _name as String = "";    // 종목명 원문 (고심박 B2 접두어 합성용)
    var _prog as String = "";    // 「2/4」 · 웜업 「W1」
    var _title as String = "";   // B2 (fit 완료)
    var _head as String = "";    // B1 「중량 2/4」 / 「기록 2/4」 / 「시간 1/2」
    var _minL as String = "";    // 무게 수정 최소 단위 「2.5kg」 / 「1칸」
    var _minS as String = "";    // 「무게 2.5kg」
    var _refLine as String = "";
    // W2D 핫 프레임 캐시: UP/DOWN 프레임은 derive 1회 + 바뀐 숫자 문자열만 생성.
    var _bigKey = -1;
    var _bigText as String = "";
    var _auxKey = -1;            // WORK B7: 무게 「40kg」 / 「11회 복귀」
    var _auxText as String = "";
    var _stK = -1;               // 단위 라벨 (ex << 2 | stepIdx)
    var _stS as String = "";
    var _l2K = -1;               // 추천 줄 (kg | 전략 << 16), 대상 전환 시 -1
    var _l2S as String = "";
    var _l2Pill = PAL_GO;

    function clearNames() as Void {
        _wKey = -1;
        TextCache.clear();
    }

    function time(sec as Number) as String {
        return (sec / 60).format("%02d") + ":" + (sec % 60).format("%02d");
    }

    function num(v as Number) as String {
        return (v / 10).toString() + (v % 10 == 0 ? "" : "." + (v % 10));
    }

    function kg(v as Number) as String {
        return v == KG_UNSET ? "미설정" : num(v) + "kg";
    }

    // 화면 초 단위가 바뀔 때만 다시 그린다 (1Hz 틱 = 문자열 1회 포맷).
    function _second(p as Number) as Number {
        if (CardioEngine.state != 0) { return CardioEngine.seconds(); }
        if (p == PH_TIMED_RUNNING) {
            return ceilDiv(maxInt(0, SessionCore.tTargetMs - SessionCore.timedElapsedMs()), 1000);
        }
        if (p == PH_REST_RUNNING) {
            return ceilDiv(SessionCore.restRemainMs(), 1000);
        }
        if (p == PH_REST_OVERTIME) {
            return SessionCore.overtimeMs() / 1000;
        }
        return -1;
    }

    // 다시 그릴 필요가 있는가 (초가 그대로인 1Hz 틱은 아님).
    function stale(mask as Number) as Boolean {
        var m = mask & CM_VISIBLE;
        return m != 0 && (m != CM_TIMER || _second(SessionCore.phase()) != _shownSec);
    }

    // 화면 1프레임의 모든 문자열·색 (분기마다 해당 화면 본문을 직접 채운다: 호출 깊이 1).
    function refresh(mask as Number) as Boolean {
        if (!stale(mask)) { return false; }
        if ((mask & (CM_HR | CM_PHASE)) != 0) {
            hr = HrSource.hrAlert ? "HR " + HrSource.hrBpm : "";
        }
        var p = SessionCore.phase();
        var sec = _second(p);
        _shownSec = sec;
        if ((mask & (CM_PHASE | CM_CURSOR | CM_ORDER)) != 0) { _wKey = -1; }
        var X = Graphics.FONT_XTINY;
        list = false;
        bg = PAL_BG;
        title = "FITLOG v2";
        titleColor = PAL_TEXT;
        // 활성 밴드 값은 로컬로 조합하고 프레임 끝에서 한 번씩 게시한다.
        var arc = 0;
        var arcColor = PAL_REST;
        var header = "";
        var headerPill = PILL_WIDTH_88 | PAL_REST;
        var line1 = "";
        var line1Color = PAL_TEXT;
        value = "";
        color = PAL_FOCUS;
        numeric = true;
        unit = "";
        var line2 = "";
        var line2Pill = PAL_GO;
        var badge = "";
        var badgePill = PAL_REST;
        detail = "";
        var e = Persistence.error;
        var status = e == Persistence.ERR_NONE && FitSink.fitWarn ? "FIT 기록 오류" : ERRORS[e];
        var screen = overlay();
        if (!Persistence.loaded || p == PH_PREPARING || (screen != 0 && Scheduler._job == Scheduler.EDIT)) {
            value = "불러오는 중";
            numeric = false;
        } else if (Persistence.busy()) {
            value = Persistence.discarding ? "폐기 중" : "저장 중";
            numeric = false;
        } else if (CardioEngine.state != 0) {
            // 화면군 9: 인터벌 러닝 · 인클라인 워킹 (설정 = 값 편집 템플릿).
            var c = CardioEngine;
            var walking = c.mode == 1;
            var stage = c.state;
            var name = c.label(c.mode);
            header = name;
            if (stage == CardioEngine.SETUP) {
                badge = "UP/DN  START";
                if (walking) { value = time(c.run); title = "목표 시간"; }
                else if (c.preset == 3 && c.field == 0) { numeric = false; value = "직접 설정"; }
                else if (c.field == 3) { title = "라운드"; value = c.rounds.toString(); }
                else if (c.field > 0) {
                    title = c.field == 1 ? "질주 시간" : "회복 시간";
                    value = time(c.field == 1 ? c.run : c.rest);
                } else {
                    value = time(c.run);
                    title = "질주 / 회복 " + time(c.rest);
                    line1 = c.rounds.toString() + " 라운드";
                }
            } else if (stage == CardioEngine.SUMMARY) {
                header = "운동 완료";
                headerPill = PILL_WIDTH_88 | PAL_GO;
                title = name;
                value = time(c.elapsedSec());
                color = PAL_GO;
                badge = "START 홈";
                badgePill = PILL_WIDTH_88 | PAL_GO;
            } else {
                var paused = stage == CardioEngine.PAUSED;
                var sprint = !walking && !c.recovery;
                var tone = paused ? PAL_REST : (walking ? PAL_FOCUS : (sprint ? PAL_DANGER : PAL_GO));
                arc = maxInt(1, 360 * sec / maxInt(1, c.recovery ? c.rest : c.run));
                arcColor = tone;
                headerPill = PILL_WIDTH_88 | tone;
                header = paused ? "일시정지" : (walking ? "인클라인"
                    : (sprint ? "질주 " : "회복 ") + c.round + "/" + c.rounds);
                value = time(sec);
                color = walking && !paused ? PAL_TEXT : tone;
                title = walking ? "목표 " + time(c.run) : name;
                line1 = "누적 " + time(c.elapsedSec());
                // 심박: UP/DOWN 표시 토글 (질주·인클라인 빨강 · 회복 초록 · 숨김 청록).
                line2 = c.showHr ? "HR " + HrSource.hrBpm + " bpm" : "심박 숨김 (UP/DN)";
                line2Pill = c.showHr ? (c.recovery ? PAL_GO : PAL_DANGER) : PAL_FOCUS;
                badge = "START 정지";
                if (paused) {
                    line2 = "START 재개";
                    line2Pill = PAL_GO;
                    badge = "BACK 종료";
                    badgePill = (84 << PILL_WIDTH_SHIFT) | PAL_DANGER;
                }
            }
        } else if (SessionCore.gatePending) {
            _list(RESUME_ROWS, gate);
            var seq = SessionCore.buf[SessionCore.H_SEQ];
            detail = gate == 2 ? "기록 삭제 (복구 불가)" : "완료 " + seq + (gate == 0 ? "세트 이어하기" : "세트 저장");
        } else if (screen == PIN || screen == COUNT) {
            // 화면군 7B/7C 값 편집기.
            badge = "UP/DN  START";
            if (screen == COUNT) {
                header = "세트 수";
                value = SessionCore.countMain(SessionCore.buf[SessionCore.H_CURSLOT], -1).toString();
            } else {
                header = "휴식 시간";
                title = TextCache.fit(Catalog.name(pinEx), X, 148, pinEx);
                value = time(pinSeconds);
                line1 = "즉시 차감 / 영구 고정";
                line1Color = PAL_GO;
                badge = "15초  START";
            }
        } else if (screen != 0) {
            var session = SessionCore.buf;
            var store = SessionCore;
            var k = cursor();
            _list(screen, k);
            if (screen == REORDER) {
                if (k < slotCount) {
                    var slot = slots[k];
                    var ex = store.slotByte(slot, SessionCore.SR_EX);
                    var d = DualAnchor.derive(store.firstPendingOf(slot), false);
                    detail = TextCache.fit(store.countMain(slot, ST_DONE).toString() + "/" + store.countMain(slot, -1) + "  "
                        + (Catalog.isTimed(ex) ? time(DualAnchor.repsOf(d)) : kg(DualAnchor.kgOf(d))),
                        X, 158, 1536 + ex);
                }
            } else if (screen == CONFIRM) {
                detail = "완료 " + session[SessionCore.H_SEQ] + " / 남음 " + store._countFlags(0, session[SessionCore.H_NSETS], SET_ST_MASK, ST_PENDING);
            } else if (screen == MENU) {
                var code = menu[k];
                if (code == A_UNDO_LAST) {
                    var t = store.setWithSeq(session[SessionCore.H_SEQ]);
                    if (t != NO_IDX) {
                        var reps = store.setWord(t, SessionCore.SE_VREPS);
                        detail = (Catalog.isTimed(store.slotByte(store.setByte(t, SessionCore.SE_SLOT), SessionCore.SR_EX)) ? time(reps)
                            : kg(store.setWord(t, SessionCore.SE_VKG)) + " x " + reps + "회") + " 취소";
                    }
                } else if (code == A_INSERT_SET) {
                    // W1 처방 1줄 공지: "빈봉 20kg x 12회".
                    var w = store.warmupFor(store.target());
                    var wk = w & 0xFFFF;
                    detail = (Catalog.equip(store.targetEx()) == EQ_BARBELL && wk == 200 ? "빈봉 " : "")
                        + num(wk) + "kg x " + (w >> 16) + "회";
                }
            }
        } else if (p == PH_IDLE) {
            if (Catalog.routineCount() > 0) {
                _list(HOME_ROWS, home);
                detail = TextCache.fit(Catalog.routinePreview(home), X, 158, 256 + home);
            }
        } else if (p == PH_ALL_DONE || p == PH_FINISHED) {
            // 화면군 10: 요약 (arc 0, Rect <= 2). 루틴 변경 시 START = 업데이트 / BACK = 홈.
            var saved = p == PH_FINISHED;
            var r = Catalog.routineIndexOf(SessionCore.sumRoutine);
            header = "운동 완료";
            headerPill = PILL_WIDTH_88 | PAL_GO;
            title = TextCache.fit(Catalog.routineName(r), X, 148, r + 1);
            value = SessionCore.sumDone.toString() + "/" + SessionCore.sumPlanned;
            line1 = SessionCore.sumMin.toString() + "분 / " + SessionCore.sumVolKg + " kg";
            if (saved && SessionCore.routineCandidate != null && !Persistence.profileLocked) {
                line2 = "START 루틴 업데이트";
                line2Pill = (148 << PILL_WIDTH_SHIFT) | PAL_GO;
                badge = "BACK 홈으로";
                badgePill = PAL_TEXT;
            } else {
                if (saved) {
                    line2 = "FIT 저장 완료";
                    line2Pill = PAL_REST;
                }
                badge = saved ? "START 홈" : "START 저장";
                badgePill = PILL_WIDTH_88 | PAL_GO;
            }
        } else {
            // 핫 프레임 (UP/DOWN 마다 1회): derive 1회 + 버퍼 직접 읽기. 대상 구조(종목·진행·제목·직전 기록)는 전환 시 1회.
            var t = SessionCore.target();
            if (t != NO_IDX) {
                var b = SessionCore.buf;
                var rest = p >= PH_REST_RUNNING && p <= PH_REST_OVERTIME_SLEEP;
                var key = (p << 8) | t;
                if (key != _wKey) {
                    _wKey = key;
                    _l2K = -1;
                    var s = b[SessionCore.H_CURSLOT];
                    var ex0 = b[SessionCore.SLOT_OFF + s * SessionCore.SLOT_REC];
                    var timed0 = Catalog.isTimed(ex0);
                    var weighted0 = Catalog.usesWeight(ex0);
                    var warm0 = !SessionCore.isMain(t);
                    _wEx = ex0;
                    _wTimed = timed0;
                    _wWeighted = weighted0;
                    _wWarm = warm0;
                    // 세트 진행을 헤더/제목 문자열로 (1~20세트 무관 O(1) 드로우): 본세트 「2/4」 = 미완료 앞 위치,
                    // 웜업 「W1」 = 슬롯 앞 삽입 순서 (insertSet 은 슬롯 첫 자리에 넣는다).
                    var nd = SessionCore.countMain(s, -1);
                    var prog = warm0 ? "W" + (t - SessionCore.slotByte(s, SessionCore.SR_FIRST) + 1)
                        : (nd - SessionCore.countMain(s, ST_PENDING) + 1).toString() + "/" + nd;
                    var name = Catalog.name(ex0);
                    var next = rest && s != b[SessionCore.H_RESTOWNER];
                    _prog = prog;
                    _name = name;
                    _wNext = next;
                    _title = TextCache.fit(rest ? (next ? "다음> " + name : prog + " " + name) : name, X, 142, ex0);
                    _head = p == PH_IN_SET ? (warm0 ? "웜업 기록" : "기록 " + prog)
                        : (warm0 ? prog + " 웜업" : (timed0 ? (p == PH_TIMED_RUNNING ? "진행 " : (p == PH_TIMED_DONE ? "완료 " : "시간 "))
                            : (weighted0 ? "중량 " : "횟수 ")) + prog);
                    _minL = _stepLabel(ex0, -1);
                    _minS = "무게 " + _minL;
                    // 직전 기록 1줄 (웜업 생략). 「직전 132.5kg x 12회」 136px < B5 170px 라 fit 없음.
                    var r = warm0 ? 0 : DualAnchor.ref(t);
                    var rr = DualAnchor.repsOf(r);
                    _refLine = warm0 || DualAnchor.hintOf(r) == DualAnchor.REF_PLAN ? ""
                        : (timed0 ? "직전 " + rr + "초"
                        : (weighted0 ? "직전 " + num(DualAnchor.kgOf(r)) + "kg x " + rr + "회" : "직전 " + rr + "회"));
                }
                var ex = _wEx;
                var timed = _wTimed;
                var weighted = _wWeighted;
                var warm = _wWarm;
                var d = DualAnchor.derive(t, false);
                var reps = (d >> 16) & 0xFFF;
                var dkg = d & 0xFFFF;
                var uif = b[SessionCore.H_UIF];
                var recording = p == PH_IN_SET;
                var editingWeight = recording && (uif & UIF_WEIGHT) != 0;
                title = _title;
                header = _head;
                // 미설정 중량: 직전 줄 생략 (한글 XTINY <= 4, docs/15 3C).
                line1 = weighted && dkg == KG_UNSET ? "" : _refLine;

                if (recording) {
                    // ② 기록: 화이트 반전. 흰 배경 위 노랑·청록·초록·자홍 직접 글자 금지 → 채움 필 + 검정 글자.
                    bg = PAL_TEXT;
                    titleColor = PAL_BG;
                    line1Color = PAL_BG;
                    _bigNumber(editingWeight ? dkg : reps, editingWeight);
                    color = editingWeight ? PAL_ARC : PAL_BG;
                    // 외곽 링: 횟수 초록 / 무게 수정 파랑 / 웜업 자홍. 상단 필은 같은 색 (횟수 모드만 검정 「기록 2/4」).
                    var ring = warm ? PAL_WARM : (editingWeight ? PAL_ARC : PAL_GO);
                    arc = 360;
                    arcColor = ring;
                    headerPill = PILL_WIDTH_88 | (ring == PAL_GO ? PAL_BG : ring);
                    if (editingWeight && !warm) { header = _minS; }
                    if (weighted || editingWeight) {
                        // 하단 BACK 필: 횟수 모드 = 현재 무게 (파랑) / 무게 수정 = 「11회 복귀」 (노랑).
                        var key2 = editingWeight ? reps | 0x10000 : dkg;
                        if (key2 != _auxKey) {
                            _auxKey = key2;
                            _auxText = editingWeight ? reps.toString() + "회 복귀" : kg(dkg);
                        }
                        badge = _auxText;
                        badgePill = (84 << PILL_WIDTH_SHIFT) | (editingWeight ? PAL_REST : PAL_ARC);
                    }
                } else if (p == PH_PREP || p == PH_TIMED_PREP || rest) {
                    // ① 준비 · ③ 휴식 다크 쌍둥이. 휴식 B1 = 타이머 / 초과·절전 필, B2 = 「2/4 종목」.
                    if (p == PH_REST_RUNNING) {
                        header = time(sec);
                        headerPill = PAL_REST;
                        var total = b[SessionCore.H_REST5] * 5;
                        arc = sec > 0 ? maxInt(1, 360 * sec / maxInt(sec, total)) : 0;
                    } else if (rest) {
                        var sleep = p == PH_REST_OVERTIME_SLEEP;
                        header = sleep ? "+15:00+" : "+" + time(sec);
                        headerPill = PILL_WIDTH_88 | (sleep ? PAL_GO : (sec >= 180 ? PAL_DANGER : PAL_REST));
                        arc = 360;
                        arcColor = PAL_GO;
                    } else {
                        headerPill = PILL_WIDTH_88 | (warm ? PAL_WARM : PAL_REST);
                    }
                    if (_wNext) { titleColor = PAL_GO; }
                    color = warm ? PAL_WARM : PAL_FOCUS;
                    if (timed) {
                        value = time(reps);
                        if (p == PH_TIMED_PREP) { line2 = "START 시작"; }
                    } else {
                        _bigNumber(weighted ? dkg : reps, weighted);
                    }
                    if (timed || weighted) {
                        // 하단 BACK 단위 필: 단계 색 BLUE(0) → CYAN(1) → YELLOW(2).
                        var idx = (uif & UIF_STEP_MASK) >> UIF_STEP_SHIFT;
                        var sk = (ex << 2) | idx;
                        if (sk != _stK) {
                            _stK = sk;
                            _stS = _stepLabel(ex, idx);
                        }
                        badge = _stS;
                        badgePill = (64 << PILL_WIDTH_SHIFT) | (idx == 0 ? PAL_ARC : (idx == 1 ? PAL_FOCUS : PAL_REST));
                    }
                } else {
                    // 시간 운동 진행 · 일시정지 · 완료 (일시정지·완료 UP/DOWN = 5초 보정).
                    var run = p == PH_TIMED_RUNNING;
                    var fin = p == PH_TIMED_DONE;
                    var left = run ? sec : maxInt(0, reps - SessionCore.timedRecordSec());
                    var tone = run ? PAL_FOCUS : (fin ? PAL_GO : PAL_REST);
                    value = time(run ? sec : SessionCore.timedRecordSec());
                    color = run ? PAL_TEXT : tone;
                    headerPill = PILL_WIDTH_88 | tone;
                    arcColor = tone;
                    arc = fin ? 360 : maxInt(1, 360 * left / maxInt(1, reps));
                    line1 = "목표 " + time(reps);
                    line2 = run ? "START 일시정지" : (fin ? "START 다음" : "START 재개");
                    if (run) {
                        line1Color = PAL_FOCUS;
                        line2Pill = PAL_REST;
                    } else if (fin) {
                        line2Pill = (100 << PILL_WIDTH_SHIFT) | PAL_GO;
                    } else {
                        header = "일시정지";
                        badge = "BACK 완료";
                        badgePill = (84 << PILL_WIDTH_SHIFT) | PAL_REST;
                    }
                }
                if (!timed) {
                    // 추천은 대상 구조(_wKey) 안에서 중량·전략으로만 바뀐다 → 기록 횟수 UP/DOWN 프레임은 derive·문자열 0회.
                    // 「11회 추천」(Epley 노랑 · 기본 초록 · 웜업 자홍) 또는 빨강 필 「직전 6회 / 감량 권장」 (수동 횟수 무시 derive).
                    var k = dkg | (DualAnchor.mode << 16);
                    if (k != _l2K) {
                        _l2K = k;
                        var d2 = (b[SessionCore.SET_OFF + t * SessionCore.SET_REC + 1] & SF_MANUAL_REPS) != 0 ? DualAnchor.derive(t, true) : d;
                        var h = warm ? HINT_NONE : DualAnchor.hintOf(d2);
                        if (h != HINT_NONE) {
                            var last = SessionCore.slotByte(SessionCore.setByte(t, SessionCore.SE_SLOT), SessionCore.SR_LASTDONE);
                            _l2S = "직전 " + SessionCore.setWord(last, SessionCore.SE_VREPS) + "회 / " + (h == HINT_MORE_ASSIST ? "보조 증가 권장" : "감량 권장");
                            _l2Pill = LINE2_WARNING;
                        } else {
                            _l2S = DualAnchor.repsOf(d2).toString() + "회 추천";
                            _l2Pill = (recording ? 100 << PILL_WIDTH_SHIFT : 0)
                                | (warm ? PAL_WARM : (DualAnchor.isEpley(d2) ? PAL_REST : PAL_GO));
                        }
                    }
                    line2 = _l2S;
                    line2Pill = _l2Pill;
                }
                // 고심박 (>= 165): B1 = 빨강 필 「HR 172」 (XTINY), 밀려난 B1 정보(휴식 타이머 / 기록 진행 / 최소 단위)는
                // B2 앞에 합성 → drawText 총량 불변·충돌 0.
                if (hr.length() != 0) {
                    title = TextCache.fit((editingWeight ? _minL : (recording ? _prog : header)) + " " + _name, X, 142, ex);
                    header = hr;
                    headerPill = (68 << PILL_WIDTH_SHIFT) | PAL_DANGER;
                    if (recording) { arcColor = PAL_DANGER; }
                    if (rest) { titleColor = PAL_REST; }
                }
            }
        }
        // 저장소·FIT 오류는 경고 슬롯을 덮는다 (활성 B6 빨강 필 / 목록 L4 빨강): drawText 총량 불변.
        if (status.length() != 0) {
            if (list) {
                detail = status;
                detailColor = PAL_DANGER;
            } else {
                line2 = status;
                line2Pill = LINE2_WARNING;
            }
        }
        ViewModel.arc = arc;
        ViewModel.arcColor = arcColor;
        ViewModel.header = header;
        ViewModel.headerPill = headerPill;
        ViewModel.line1 = line1;
        ViewModel.line1Color = line1Color;
        ViewModel.line2 = line2;
        ViewModel.line2Pill = line2Pill;
        ViewModel.badge = badge;
        ViewModel.badgePill = badgePill;
        return true;
    }

    // List screen IDs (overlay IDs are shared with the cursor handler).
    const HOME_ROWS = 10;
    const RESUME_ROWS = 11;

    // 6텍스트 목록 (가운데 = 커서). 헤더·구분선·강조 바 색으로 깊이를 구분한다 (docs/15 화면군 1·2·7·8).
    function _list(screen as Number, k as Number) as Void {
        list = true;
        var tone = screen == REORDER || screen == RESUME_ROWS ? PAL_REST : (screen == SWAP ? PAL_WARM
            : (screen == GROUP || screen == ADD ? PAL_GO : (screen == CONFIRM ? PAL_DANGER : PAL_FOCUS)));
        title = screen == MENU ? "설정" : (screen == REORDER ? "종목 전환" : (screen == CONFIRM ? "운동 종료"
            : (screen == SETTINGS ? "세트 추천" : (screen == SWAP ? "운동 대체" : (screen == GROUP ? "부위 1/2"
            : (screen == ADD ? _groupName(Catalog.group) + " 2/2" : (screen == HOME_ROWS ? "FITLOG v2" : "이전 운동")))))));
        titleColor = tone;
        divColor = tone == PAL_FOCUS ? PAL_ARC : tone;
        // 선택 강조 바 + L3: 게이트 이어하기 초록 / 저장 노랑 / 폐기 빨강, 종료 확인·설정 「운동 종료」 빨강.
        color = screen == RESUME_ROWS ? (k == 0 ? PAL_GO : (k == 1 ? PAL_REST : PAL_DANGER))
            : (screen == CONFIRM ? (k == 0 ? PAL_DANGER : PAL_GO) : (screen == MENU && menu[k] == U_END ? PAL_DANGER : tone));
        detailColor = screen == RESUME_ROWS && k == 2 ? PAL_DANGER : PAL_REST;
        var count = rowCount(screen);
        for (var i = 0; i < 3; i++) {
            var j = k + i - 1;
            var label = "";
            if (j >= 0 && j < count) {
                if (screen == RESUME_ROWS) {
                    label = j == 0 ? "이어하기" : (j == 1 ? "저장 후 종료" : "폐기");
                } else if (screen == HOME_ROWS) {
                    var n = Catalog.routineCount();
                    label = j < n ? Catalog.routineName(j) : CardioEngine.label(j - n);
                } else if (screen == MENU) {
                    label = _menuLabel(menu[j]);
                } else if (screen == GROUP) {
                    label = _groupName(Catalog.orderedGroup(j));
                } else if (screen == SWAP || screen == ADD) {
                    label = Catalog.name(Catalog.choices[j]);
                } else if (screen == REORDER) {
                    if (j >= slotCount) {
                        label = j == slotCount && SessionCore.target() != NO_IDX ? "현재 운동 대체" : "다른 종목 추가";
                    } else {
                        var s = slots[j];
                        label = (s == pinned ? "* " : "") + Catalog.name(SessionCore.slotByte(s, SessionCore.SR_EX));
                    }
                } else if (screen == SETTINGS) {
                    label = j == ANCHOR_DUAL ? "중량 + 횟수" : (j == ANCHOR_CONSERVATIVE ? "미달 횟수만" : "중량만");
                } else {
                    label = j == 0 ? "운동 종료" : "계속 운동";
                }
                label = TextCache.fit(label, i == 1 ? Graphics.FONT_TINY : Graphics.FONT_XTINY,
                    i == 1 ? 158 : 150, (screen << 8) | j);
            }
            rows[i] = label;
        }
        footer = (k + 1).toString() + "/" + count + "  START";
    }

    function _groupName(g as Number) as String {
        return g == 0 ? "가슴" : (g == 1 ? "등" : (g == 2 ? "하체" : (g == 3 ? "어깨" : (g == 4 ? "팔" : "코어"))));
    }

    function _menuLabel(code as Number) as String {
        if (code == A_UNDO_LAST) { return "방금 완료 되돌리기"; }
        if (code == U_PIN) { return "휴식 시간 변경"; }
        if (code == A_INSERT_SET) { return "웜업 1세트 추가"; }
        if (code == A_END_EXERCISE) { return "이 종목 건너뛰기"; }
        if (code == A_PIN_WARMUP) { return "이 웜업 루틴에 고정"; }
        if (code == A_CANCEL_WARMUP) { return "이 웜업 취소"; }
        if (code == U_REORDER) { return "다른 종목 선택"; }
        if (code == U_COUNT) { return "세트 수 변경"; }
        return "운동 종료";
    }

    // Weight and reps share the primary value cache. Focus changes only on BACK.
    // splitX (docs/15 §1-2, O(1) 정수식·측정 0): 숫자는 splitX 에 RIGHT, 단위는 splitX + 3 에 LEFT → 3px 간격 보장.
    // ROBOTO_44 숫자 35px · 「.」 18px, 단위 kg 17px · 회 14px. 158px(「300.5」) 이상은 174 로 고정.
    function _bigNumber(v as Number, weight as Boolean) as Void {
        if (v == KG_UNSET) {
            value = "미설정";
            numeric = false;
            return;
        }
        var key = weight ? v : v | 0x10000;
        if (key != _bigKey) {
            _bigKey = key;
            var text = weight ? num(v) : v.toString();
            var dots = text.find(".") != null ? 1 : 0;
            var nw = (text.length() - dots) * 35 + dots * 18;
            _bigText = text;
            unitX = nw >= 145 ? 174 : 104 + (nw - (weight ? 17 : 14) - 3) / 2;
        }
        value = _bigText;
        unit = weight ? "kg" : "회";
    }

    // 비균등 무게표 종목만 칸 이동, 균등 격자(덤벨·바벨·핀·플레이트)는 kg 단위 (탭 C 계약).
    // FR55 kor 폰트에 ± 글리프가 없다 → "5kg" / "2.5kg" / "1칸" / "5초" (ASCII + 한글만). idx < 0 = 최소 단위.
    function _stepLabel(ex as Number, idx as Number) as String {
        var eq = Catalog.equip(ex);
        if (eq == EQ_TIMED) { return Catalog.cycleStep(eq, idx).toString() + "초"; }
        if (Catalog.fieldByte(ex, Catalog.C_TABLE, NO_IDX) != NO_IDX) { return (idx < 0 ? 1 : idx + 1).toString() + "칸"; }
        return num(idx < 0 ? Catalog.presetStep(eq) : Catalog.cycleStep(eq, idx)) + "kg";
    }
}
