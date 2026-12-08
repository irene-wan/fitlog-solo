// ui/ViewModel.mc — 화면 문자열·색은 변경 시점에만 계산 (docs/10 §3-4). Wireframe 은 그리기만 한다.
// v2.4 3세션: ① PREP / ③ REST 다크 쌍둥이 · ② WORK 화이트 반전. (Phase 3 실기기 폴리싱 전 와이어프레임)
import Toybox.Graphics;
import Toybox.Lang;

module ViewModel {
    // ---- 목록 · 오버레이 · 요약 레이아웃 ----------------------------------------------
    var title as String = "FITLOG v2";
    var subtitle as String = "";
    var value as String = "불러오는 중";
    var detail as String = "";
    var hint as String = "";
    var footer as String = "";
    var status as String = "";
    var rowUp as String = "";
    var rowMid as String = "";
    var rowDown as String = "";
    var list = false;
    var numeric = false;
    var color = Pal.FOCUS;

    // ---- 운동 3세션 레이아웃 (work == true) ------------------------------------------
    var work = false;
    var bg = Pal.BG;             // MainView 단일 clear 색 (WORK = 흰색)
    var fg = Pal.TEXT;
    var header as String = "";
    var headerColor = Pal.REST;
    var headerPill = false;
    var unit as String = "";
    var unitX = 0;
    var aux as String = "";      // WORK: 포커스 아닌 필드 (40 kg / 11 회)
    var line1 as String = "";    // 직전 40kg x 10회
    var line2 as String = "";    // 11회 추천 / 직전 6회 / 감량 권장
    var line2Color = Pal.GO;
    var line2Pill = false;
    var badge as String = "";    // 4시: 2.5kg / 1칸 / 5초 / 무게 / ↕회
    var badgeColor = Pal.TEXT;
    var badgePill = false;
    var stepDot = -1;            // 3점 ●○○ 위치, -1 = 숨김
    var dotsN = 0;               // 세트 도트: 본세트 수
    var dotsDone = 0;            // bit k = 본세트 k 완료/생략
    var dotsCur = -1;            // 현재 본세트 위치 (웜업이면 -1)
    var arc = 0;
    var arcColor = Pal.REST;
    var _shownSec = -1;
    // 운동 화면 구조 캐시: (phase, target) 이 같고 구조 비트가 없으면 도트·제목·직전 문구 재사용 (fit 0회).
    var _wKey = -1;
    var _titleKey = -1;
    var _title as String = "";
    var _refLine as String = "";
    // W2D 핫 프레임 캐시: 대상(phase, target) 전환 시 1회 Warm, UP/DOWN 프레임은 derive 1회 + 바뀐 숫자 문자열만 생성.
    var _wEx = 0;
    var _wTimed = false;
    var _wWeighted = false;
    var _wWarm = false;
    var _kgV = -1;               // 큰 숫자(kg) 문자열 + 단위 x
    var _kgS as String = "";
    var _kgX = 0;
    var _rV = -1;                // 큰 숫자(회)
    var _rS as String = "";
    var _rX = 0;
    var _akV = -1;               // aux "40 kg"
    var _akS as String = "";
    var _arV = -1;               // aux "11 회"
    var _arS as String = "";
    var _stK = -1;               // 단위 라벨 (ex << 2 | stepIdx)
    var _stS as String = "";
    var _l2K = -1;               // 추천 줄 (kg | 전략 << 16), 대상 전환 시 -1
    var _l2S as String = "";
    var _l2C = Pal.GO;

    function time(sec as Number) as String {
        return (sec / 60).format("%02d") + ":" + (sec % 60).format("%02d");
    }

    function num(v as Number) as String {
        return (v / 10).toString() + (v % 10 == 0 ? "" : "." + (v % 10));
    }

    function kg(v as Number) as String {
        if (v == KG_UNSET) { return "0 kg / 미설정"; }
        return num(v) + " kg";
    }

    function measurement(ex as Number, draft as Number) as String {
        return Catalog.isTimed(ex) ? time(DualAnchor.repsOf(draft)) : kg(DualAnchor.kgOf(draft));
    }

    // 화면 초 단위가 바뀔 때만 다시 그린다 (1Hz 틱 = 문자열 1회 포맷).
    function _second(p as Number) as Number {
        if (p == PH_TIMED_RUNNING) {
            return MathUtil.ceilDiv(MathUtil.iMax(0, SessionCore.tTargetMs - SessionCore.timedElapsedMs()), 1000);
        }
        if (p == PH_REST_RUNNING) {
            return MathUtil.ceilDiv(SessionCore.restRemainMs(), 1000);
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

    function refresh(mask as Number) as Boolean {
        if (!stale(mask)) { return false; }
        var p = SessionCore.phase();
        var sec = _second(p);
        _shownSec = sec;
        if ((mask & (CM_PHASE | CM_CURSOR | CM_ORDER)) != 0) { _wKey = -1; }
        if ((mask & CM_ALL) == CM_ALL) { _titleKey = -1; }   // show · 전체 갱신: 이름 캐시도 새로
        title = "FITLOG v2";
        subtitle = "";
        value = "";
        detail = "";
        hint = "";
        footer = "";
        color = Pal.FOCUS;
        list = false;
        numeric = false;
        work = false;
        bg = Pal.BG;
        fg = Pal.TEXT;
        arc = 0;
        status = _error();
        if (!Preloader.loaded || p == PH_PREPARING) {
            value = "불러오는 중";
            return true;
        }
        if (Persistence.busy()) {
            value = Persistence.discarding ? "폐기 중" : "저장 중";
            return true;
        }
        if (SessionCore.gatePending) {
            title = "이전 운동";
            _list(3, UiState.gate, 0);
        } else if (UiState.overlay() != 0) {
            _overlay(UiState.overlay());
        } else if (p == PH_IDLE) {
            if (Catalog.routineCount() > 0) {
                _list(Catalog.routineCount(), UiState.home, 1);
                detail = TextCache.fit(Catalog.routinePreview(UiState.home), Graphics.FONT_XTINY, 149);
            }
        } else if (p == PH_ALL_DONE || p == PH_FINISHED) {
            _summary(p);
        } else {
            _work(p, sec);
        }
        return true;
    }

    function _error() as String {
        switch (Persistence.error) {
            case Persistence.ERR_IO: return "저장소 오류";
            case Persistence.ERR_FULL: return "저장 공간 부족";
            case Persistence.ERR_FUTURE: return "새 버전 데이터";
            case Persistence.ERR_SEED: return "데이터 불러오기 오류";
        }
        return "";
    }

    function _list(count as Number, k as Number, kind as Number) as Void {
        list = true;
        rowUp = k > 0 ? TextCache.fit(_row(kind, k - 1), Graphics.FONT_XTINY, 61) : "";
        rowMid = TextCache.fit(_row(kind, k), Graphics.FONT_TINY, 91);
        rowDown = k + 1 < count ? TextCache.fit(_row(kind, k + 1), Graphics.FONT_XTINY, 128) : "";
        footer = "▲▼   START";
    }

    function _row(kind as Number, i as Number) as String {
        switch (kind) {
            case 0: return i == 0 ? "이어하기" : (i == 1 ? "저장 후 종료" : "폐기");
            case 1: return Catalog.routineName(i);
            case 2: return _menuLabel(UiState.menu[i]);
            case 3:
                var s = Bytes.u8(UiState.slots, i);
                return (s == UiState.pinned ? "★ " : "") + Catalog.name(SessionStore.slEx(s));
        }
        if (kind == 5) {
            return i == ANCHOR_DUAL ? "중량 + 횟수" : (i == ANCHOR_CONSERVATIVE ? "미달 횟수만" : "중량만");
        }
        return i == 0 ? "운동 종료" : "계속 운동";
    }

    function _menuLabel(code as Number) as String {
        switch (code) {
            case A_UNDO_LAST: return "방금 완료 되돌리기";
            case UiState.U_PIN: return "휴식 시간 변경";
            case A_INSERT_SET: return "웜업 1세트 추가";
            case A_END_EXERCISE: return "이 종목 건너뛰기";
            case A_PIN_WARMUP: return "이 웜업 루틴에 고정";
            case A_CANCEL_WARMUP: return "이 웜업 취소";
            case UiState.U_REORDER: return "다른 종목 선택";
        }
        return "운동 종료";
    }

    // W1 처방 1줄 공지: "빈봉 20kg x 12회".
    function _warmupLine() as String {
        var t = SessionCore.target();
        var w = SessionCore.warmupFor(t);
        var k = w & 0xFFFF;
        var bar = Catalog.equip(SessionCore.targetEx()) == EQ_BARBELL && k == 200;
        return (bar ? "빈봉 " : "") + num(k) + "kg x " + (w >> 16) + "회";
    }

    function _overlay(screen as Number) as Void {
        var k = UiState.cursor();
        if (screen == UiState.SETTINGS) {
            title = "세트 추천";
            _list(3, k, 5);
        } else if (screen == UiState.PIN) {
            title = TextCache.fit(Catalog.name(UiState.pinEx), Graphics.FONT_XTINY, 34);
            subtitle = "휴식 시간 변경";
            value = time(UiState.pinSeconds);
            numeric = true;
            color = Pal.REST;
            detail = "앞으로도 계속 적용";
            footer = "+/-15초   START";
        } else if (screen == UiState.REORDER) {
            title = "종목 전환";
            _list(UiState.slotCount, k, 3);
            var slot = Bytes.u8(UiState.slots, k);
            var set = SessionStore.firstPendingOf(slot);
            var ex = SessionStore.slEx(slot);
            var done = 0;
            for (var i = SessionStore.slFirst(slot); i < SessionStore.slFirst(slot) + SessionStore.slN(slot); i++) {
                if (SessionStore.isMain(i) && SessionStore.stStatus(i) == ST_DONE) { done++; }
            }
            detail = TextCache.fit(done.toString() + "/" + SessionStore.mainCount(slot) + "  "
                + measurement(ex, DualAnchor.derive(set)), Graphics.FONT_XTINY, 149);
        } else if (screen == UiState.CONFIRM) {
            title = "운동을 끝낼까요?";
            _list(2, k, 4);
            detail = "완료 " + SessionStore.seq() + " / 남음 " + SessionStore.countStatus(ST_PENDING);
        } else {
            title = "설정";
            _list(UiState.menuCount, k, 2);
            var code = UiState.menu[k];
            if (code == A_UNDO_LAST) {
                var t = SessionStore.setWithSeq(SessionStore.seq());
                if (t != NO_IDX) {
                    var ex2 = SessionStore.slEx(SessionStore.stSlot(t));
                    detail = Catalog.isTimed(ex2) ? time(SessionStore.stVReps(t))
                        : kg(SessionStore.stVKg(t)) + " x " + SessionStore.stVReps(t);
                }
            } else if (code == A_INSERT_SET) {
                detail = _warmupLine();
            }
        }
    }

    function _summary(p as Number) as Void {
        title = p == PH_FINISHED ? "운동 저장 완료" : "운동 완료";
        var r = Catalog.routineIndexOf(SessionCore.sumRoutine);
        subtitle = TextCache.fit(Catalog.routineName(r), Graphics.FONT_XTINY, 58);
        value = SessionCore.sumDone.toString() + "/" + SessionCore.sumPlanned;
        detail = SessionCore.sumMin.toString() + "분 / " + SessionCore.sumVolKg + " kg";
        color = Pal.GO;
        footer = p == PH_FINISHED ? "START 홈" : "START 저장";
    }

    // 큰 값 + 단위 (단위 위치는 글자 수 추정 — 측정 0, Phase 3 실기기에서 보정). 시간(단위 없음)은 x 계산 생략.
    function _big(v as String, u as String) as Void {
        value = v;
        unit = u;
        numeric = true;
        if (u.length() != 0) { unitX = _ux(v); }
    }

    function _ux(v as String) as Number {
        var dots = v.find(".") != null ? 1 : 0;
        return 96 + ((v.length() - dots) * 26 + dots * 10) / 2 + 3;
    }

    // 큰 kg / 회: 값이 바뀐 프레임에만 문자열·단위 x 를 만든다.
    function _bigKg(v as Number) as Void {
        if (v != _kgV) {
            _kgV = v;
            _kgS = num(v);
            _kgX = _ux(_kgS);
        }
        value = _kgS;
        unit = "kg";
        numeric = true;
        unitX = _kgX;
    }

    function _bigReps(v as Number) as Void {
        if (v != _rV) {
            _rV = v;
            _rS = v.toString();
            _rX = _ux(_rS);
        }
        value = _rS;
        unit = "회";
        numeric = true;
        unitX = _rX;
    }

    // 세트 도트 (본세트만). bit k = 완료/생략.
    function _dots(s as Number, t as Number) as Void {
        dotsN = 0;
        dotsDone = 0;
        dotsCur = -1;
        var f = SessionStore.slFirst(s);
        for (var i = f; i < f + SessionStore.slN(s); i++) {
            if (!SessionStore.isMain(i)) { continue; }
            if (SessionStore.stStatus(i) != ST_PENDING) { dotsDone |= 1 << dotsN; }
            if (i == t) { dotsCur = dotsN; }
            dotsN++;
        }
    }

    // 비균등 무게표 종목만 칸 이동, 균등 격자(덤벨·바벨·핀·플레이트)는 kg 단위 (탭 C 계약).
    // FR55 kor 폰트에 ± 글리프가 없다 → "5kg" / "2.5kg" / "1칸" / "5초" (ASCII + 한글만).
    function _stepLabel(ex as Number, idx as Number) as String {
        var eq = Catalog.equip(ex);
        if (eq == EQ_TIMED) { return Catalog.cycleStep(eq, idx).toString() + "초"; }
        if (Catalog.tableId(ex) != NO_IDX) { return (idx + 1).toString() + "칸"; }
        return num(Catalog.cycleStep(eq, idx)) + "kg";
    }

    function _step(ex as Number, idx as Number) as String {
        var k = (ex << 2) | idx;
        if (k != _stK) {
            _stK = k;
            _stS = _stepLabel(ex, idx);
        }
        stepDot = idx;
        return _stS;
    }

    // 핫 프레임 (UP/DOWN 마다 1회): derive 1회 + 버퍼 직접 읽기. 대상 구조(종목·도트·제목·직전 기록)는 전환 시 1회.
    function _work(p as Number, sec as Number) as Void {
        var t = SessionCore.target();
        if (t == NO_IDX) { return; }
        work = true;
        var b = SessionStore.buf;
        var rest = p >= PH_REST_RUNNING && p <= PH_REST_OVERTIME_SLEEP;
        var key = (p << 8) | t;
        if (key != _wKey) {
            _wKey = key;
            _l2K = -1;
            var s = b[SessionStore.SET_OFF + t * SessionStore.SET_REC] & 0xFF;
            var ex0 = b[SessionStore.SLOT_OFF + s * SessionStore.SLOT_REC] & 0xFF;
            _wEx = ex0;
            _wTimed = Catalog.isTimed(ex0);
            _wWeighted = Catalog.usesWeight(ex0);
            _wWarm = !SessionStore.isMain(t);
            _dots(s, t);
            var next = rest && s != SessionStore.restOwner() ? 1 : 0;
            if ((ex0 << 1 | next) != _titleKey) {
                _titleKey = ex0 << 1 | next;
                _title = TextCache.fit((next != 0 ? "다음 ▶ " : "") + Catalog.name(ex0), Graphics.FONT_XTINY, 34);
            }
            _refLine = _wWarm ? "" : _ref(t, ex0, _wTimed);
        }
        var ex = _wEx;
        var timed = _wTimed;
        var weighted = _wWeighted;
        var warm = _wWarm;
        var d = DualAnchor.derive(t);
        var reps = (d >> 16) & 0xFFF;
        var dkg = d & 0xFFFF;
        var uif = b[SessionStore.H_UIF] & 0xFF;
        title = _title;
        header = "";
        headerColor = Pal.REST;
        headerPill = true;
        unit = "";
        aux = "";
        line1 = "";
        line2 = "";
        line2Color = Pal.GO;
        line2Pill = false;
        badge = "";
        badgeColor = Pal.TEXT;
        badgePill = false;
        stepDot = -1;
        arcColor = Pal.REST;
        color = Pal.FOCUS;

        if (p == PH_IN_SET) {
            // ② 기록: 화이트 반전 + 「기록」, UP/DOWN = 횟수(기본) 또는 무게(최소 단위 고정).
            bg = Pal.TEXT;
            fg = Pal.BG;
            header = warm ? "웜업 기록" : "기록";
            headerColor = Pal.BG;
            headerPill = false;
            if ((uif & UIF_WEIGHT) != 0) {
                _bigKg(dkg);
                color = Pal.ARC;
                if (reps != _arV) {
                    _arV = reps;
                    _arS = reps.toString() + " 회";
                }
                aux = _arS;
                badge = "↕회";
                badgeColor = Pal.REST;
                badgePill = true;
            } else {
                _bigReps(reps);
                color = Pal.BG;
                if (weighted) {
                    if (dkg != _akV) {
                        _akV = dkg;
                        _akS = kg(dkg);
                    }
                    aux = _akS;
                    badge = "무게";
                }
                badgeColor = Pal.BG;
            }
            line2Pill = true;
        } else if (p == PH_PREP || rest) {
            // ① 준비 · ③ 휴식 다크 쌍둥이. 휴식 상단 = 타이머.
            if (p == PH_REST_RUNNING) {
                header = time(sec);
                headerPill = false;
                var total = (b[SessionStore.H_REST5] & 0xFF) * 5;
                arc = sec > 0 ? MathUtil.iMax(1, 360 * sec / MathUtil.iMax(sec, total)) : 0;
            } else if (rest) {
                header = p == PH_REST_OVERTIME_SLEEP ? "+15:00+" : "+" + time(sec);
                arc = 360;
                arcColor = Pal.GO;
            } else {
                header = warm ? "웜업" : (weighted ? "중량 선택" : (timed ? "시간 선택" : "횟수 선택"));
                headerColor = warm ? Pal.WARM : Pal.REST;
            }
            if (timed) {
                _big(time(reps), "");
            } else if (weighted) {
                if (dkg == KG_UNSET) {
                    value = "미설정";
                } else {
                    _bigKg(dkg);
                }
            } else {
                _bigReps(reps);
            }
            if (timed || weighted) {
                badge = _step(ex, (uif & UIF_STEP_MASK) >> UIF_STEP_SHIFT);
            }
        } else {
            // 시간 운동 4상태
            numeric = true;
            if (p == PH_TIMED_PREP) {
                header = "시간 선택";
                _big(time(reps), "");
                badge = _step(ex, (uif & UIF_STEP_MASK) >> UIF_STEP_SHIFT);
            } else if (p == PH_TIMED_RUNNING) {
                headerPill = false;
                header = "진행";
                _big(time(sec), "");
                arc = MathUtil.iMax(1, 360 * sec / MathUtil.iMax(1, reps));
                arcColor = Pal.FOCUS;
            } else {
                header = p == PH_TIMED_DONE ? "완료" : "일시정지";
                headerColor = p == PH_TIMED_DONE ? Pal.GO : Pal.REST;
                _big(time(SessionCore.timedRecordSec()), "");
                line1 = "목표 " + time(reps);
                badge = "5초";
            }
            return;
        }
        line1 = _refLine;
        if (!timed) {
            // 추천은 대상 구조(_wKey) 안에서 중량·전략으로만 바뀐다 → 기록 횟수 UP/DOWN 프레임은 derive·문자열 0회.
            var k = dkg | (DualAnchor.mode << 16);
            if (k != _l2K) {
                _l2K = k;
                var manualReps = (b[SessionStore.SET_OFF + t * SessionStore.SET_REC + 1] & SF_MANUAL_REPS) != 0;
                _line2(t, manualReps ? DualAnchor.recommend(t) : d, warm);
                _l2S = line2;
                _l2C = line2Color;
            }
            line2 = _l2S;
            line2Color = _l2C;
        }
    }

    // 직전 기록 1줄: (phase, target) 이 바뀔 때만. 「직전 132.5kg x 12회」 최장 ≈ y=128 XTINY 폭 이내라 fit 없음.
    function _ref(t as Number, ex as Number, timed as Boolean) as String {
        var r = DualAnchor.ref(t);
        if (DualAnchor.hintOf(r) == DualAnchor.REF_PLAN) { return ""; }
        var rr = DualAnchor.repsOf(r);
        return timed ? "직전 " + rr + "초"
            : (Catalog.usesWeight(ex) ? "직전 " + num(DualAnchor.kgOf(r)) + "kg x " + rr + "회" : "직전 " + rr + "회");
    }

    // 추천 1줄: 「11회 추천」(Epley 노랑 · 기본 초록) 또는 빨강 「직전 6회 / 감량 권장」. 짧은 고정 형식 → fit 없음.
    // d = DualAnchor.recommend (수동 횟수 무시). (kg, 전략) 이 같으면 _work 가 캐시를 재사용한다.
    function _line2(t as Number, d as Number, warm as Boolean) as Void {
        var reps = DualAnchor.repsOf(d);
        if (warm) {
            line2 = reps.toString() + "회 추천";
            return;
        }
        var h = DualAnchor.hintOf(d);
        if (h != HINT_NONE) {
            var p = SessionStore.slLastDone(SessionStore.stSlot(t));
            line2 = "직전 " + SessionStore.stVReps(p) + "회 / " + (h == HINT_MORE_ASSIST ? "보조 증가 권장" : "감량 권장");
            line2Color = Pal.DANGER;
        } else {
            line2 = reps.toString() + "회 추천";
            line2Color = DualAnchor.isEpley(d) ? Pal.REST : Pal.GO;
        }
    }
}
