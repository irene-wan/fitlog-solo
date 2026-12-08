// ui/mc — 화면 문자열·색은 변경 시점에만 계산 (docs/10 §3-4). Wireframe 은 그리기만 한다.
// v2.4 3세션: ① PREP / ③ REST 다크 쌍둥이 · ② WORK 화이트 반전. (Phase 3 실기기 폴리싱 전 와이어프레임)
import Toybox.Graphics;
import Toybox.Lang;

module ViewModel {
    // ---- 목록 · 오버레이 · 요약 레이아웃 ----------------------------------------------
    var title as String = "FITLOG v2";
    var subtitle as String = "";
    var value as String = "불러오는 중";
    var detail as String = "";
    var footer as String = "";
    var status as String = "";
    var hr as String = "";
    var rows as Array<String> = new Array<String>[3];
    var list = false;
    var numeric = false;
    var color = PAL_FOCUS;

    // ---- 운동 3세션 레이아웃 (work == true) ------------------------------------------
    var work = false;
    var bg = PAL_BG;             // MainView 단일 clear 색 (WORK = 흰색)
    var fg = PAL_TEXT;
    var header as String = "";
    var headerColor = PAL_REST;
    var headerPill = false;
    var unit as String = "";
    var unitX = 0;
    var aux as String = "";      // WORK: 포커스 아닌 필드 (40 kg / 11 회)
    var line1 as String = "";    // 직전 40kg x 10회
    var line2 as String = "";    // 11회 추천 / 직전 6회 / 감량 권장
    var line2Color = PAL_GO;
    var line2Pill = false;
    var badge as String = "";    // 4시: 2.5kg / 1칸 / 5초 / 무게 / ↕회
    var badgeColor = PAL_TEXT;
    var badgePill = false;
    var stepDot = -1;            // 3점 ●○○ 위치, -1 = 숨김
    var dotsN = 0;               // 세트 도트: 본세트 수
    var dotsDone = 0;            // bit k = 본세트 k 완료/생략
    var dotsCur = -1;            // 현재 본세트 위치 (웜업이면 -1)
    var arc = 0;
    var arcColor = PAL_REST;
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
    var _bigKey = -1;
    var _bigText as String = "";
    var _bigX = 0;
    var _auxKey = -1;
    var _auxText as String = "";
    var _stK = -1;               // 단위 라벨 (ex << 2 | stepIdx)
    var _stS as String = "";
    var _l2K = -1;               // 추천 줄 (kg | 전략 << 16), 대상 전환 시 -1
    var _l2S as String = "";
    var _l2C = PAL_GO;

    function clearNames() as Void {
        _titleKey = -1;
        _title = "";
        TextCache.clear();
    }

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
            hr = HrSource.hrAlert ? HrSource.hrBpm.toString() + " bpm" : "";
        }
        if (mask == CM_HR && CardioEngine.state == 0) { return true; }
        var p = SessionCore.phase();
        var sec = _second(p);
        _shownSec = sec;
        if ((mask & (CM_PHASE | CM_CURSOR | CM_ORDER)) != 0) { _wKey = -1; }
        if ((mask & CM_ALL) == CM_ALL) { _titleKey = -1; }   // show · 전체 갱신: 이름 캐시도 새로
        title = "FITLOG v2";
        subtitle = "";
        value = "";
        detail = "";
        footer = "";
        color = PAL_FOCUS;
        list = false;
        numeric = false;
        work = false;
        bg = PAL_BG;
        fg = PAL_TEXT;
        arc = 0;
        var e = Persistence.error;
        status = e == Persistence.ERR_NONE ? (FitSink.fitWarn ? "FIT 기록 오류" : "")
            : (e == Persistence.ERR_IO ? "저장소 오류" : (e == Persistence.ERR_FULL ? "저장 공간 부족"
            : (e == Persistence.ERR_FUTURE ? "새 버전 데이터" : "데이터 불러오기 오류")));
        var screen = overlay();
        if (!Persistence.loaded || p == PH_PREPARING) {
            value = "불러오는 중";
        } else if (Persistence.busy()) {
            value = Persistence.discarding ? "폐기 중" : "저장 중";
        } else if (CardioEngine.state != 0) {
            var c = CardioEngine;
            var walking = c.mode == 1;
            var stage = c.state;
            title = c.label(c.mode);
            numeric = true;
            if (stage == CardioEngine.SETUP) {
                footer = "UP/DOWN   START";
                if (walking) { value = time(c.run); subtitle = "목표 시간"; }
                else if (c.preset == 3 && c.field == 0) { numeric = false; value = "직접 설정"; }
                else if (c.field == 3) { subtitle = "라운드"; value = c.rounds.toString(); }
                else if (c.field > 0) {
                    subtitle = c.field == 1 ? "질주 시간" : "회복 시간";
                    value = time(c.field == 1 ? c.run : c.rest);
                } else {
                    value = time(c.run);
                    subtitle = "질주 / 회복 " + time(c.rest);
                    detail = c.rounds.toString() + " 라운드";
                }
            } else if (stage == CardioEngine.SUMMARY) {
                subtitle = "운동 완료";
                value = time(c.elapsedSec());
                footer = "START 홈";
            } else {
                value = time(sec);
                var paused = stage == CardioEngine.PAUSED;
                subtitle = paused ? "일시정지" : (walking ? "남은 시간" : (c.recovery ? "회복" : "질주"));
                detail = walking ? time(c.elapsedSec()) + " 경과" : c.round.toString() + "/" + c.rounds;
                if (c.visibleHr() && HrSource.hrBpm > 0) { detail += "  " + HrSource.hrBpm + " bpm"; }
                footer = paused ? "START 계속 / BACK 종료" : "START 일시정지";
            }
        } else if (SessionCore.gatePending) {
            _list(RESUME_ROWS, gate);
        } else if (screen != 0 && Scheduler._job == Scheduler.EDIT) {
            value = "불러오는 중";
        } else if (screen == PIN || screen == COUNT) {
            numeric = true;
            if (screen == COUNT) {
                title = "세트 수 변경";
                value = SessionCore.countMain(SessionCore.buf[SessionCore.H_CURSLOT], -1).toString();
                footer = "+/-1   START";
            } else {
                title = TextCache.fit(Catalog.name(pinEx), Graphics.FONT_XTINY, 34, pinEx);
                subtitle = "휴식 시간 변경";
                value = time(pinSeconds);
                color = PAL_REST;
                detail = "앞으로도 계속 적용";
                footer = "+/-15초   START";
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
                        Graphics.FONT_XTINY, 149, 1536 + ex);
                }
            } else if (screen == CONFIRM) {
                detail = "완료 " + session[SessionCore.H_SEQ] + " / 남음 " + store._countFlags(0, session[SessionCore.H_NSETS], SET_ST_MASK, ST_PENDING);
            } else if (screen == MENU) {
                var code = menu[k];
                if (code == A_UNDO_LAST) {
                    var t = store.setWithSeq(session[SessionCore.H_SEQ]);
                    if (t != NO_IDX) {
                        var reps = store.setWord(t, SessionCore.SE_VREPS);
                        detail = Catalog.isTimed(store.slotByte(store.setByte(t, SessionCore.SE_SLOT), SessionCore.SR_EX)) ? time(reps)
                            : kg(store.setWord(t, SessionCore.SE_VKG)) + " x " + reps;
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
                detail = TextCache.fit(Catalog.routinePreview(home), Graphics.FONT_XTINY, 149, 256 + home);
            }
        } else if (p == PH_ALL_DONE || p == PH_FINISHED) {
            var saved = p == PH_FINISHED;
            title = saved ? "운동 저장 완료" : "운동 완료";
            var r = Catalog.routineIndexOf(SessionCore.sumRoutine);
            var edited = saved && SessionCore.routineCandidate != null && !Persistence.profileLocked;
            subtitle = TextCache.fit(Catalog.routineName(r), Graphics.FONT_XTINY, 58, r + 1);
            value = SessionCore.sumDone.toString() + "/" + SessionCore.sumPlanned;
            detail = edited ? "기본 루틴 업데이트" : SessionCore.sumMin.toString() + "분 / " + SessionCore.sumVolKg + " kg";
            footer = edited ? "START / BACK 홈" : (saved ? "START 홈" : "START 저장");
            color = PAL_GO;
        } else {
        // 핫 프레임 (UP/DOWN 마다 1회): derive 1회 + 버퍼 직접 읽기. 대상 구조(종목·도트·제목·직전 기록)는 전환 시 1회.
            var t = SessionCore.target();
            if (t == NO_IDX) { return true; }
            work = true;
            var b = SessionCore.buf;
            var rest = p >= PH_REST_RUNNING && p <= PH_REST_OVERTIME_SLEEP;
            var key = (p << 8) | t;
            if (key != _wKey) {
                _wKey = key;
                _l2K = -1;
                var s = b[SessionCore.H_CURSLOT];
                var ex0 = b[SessionCore.SLOT_OFF + s * SessionCore.SLOT_REC];
                var timed0 = Catalog.isTimed(ex0);
                _wEx = ex0;
                _wTimed = timed0;
                _wWeighted = Catalog.usesWeight(ex0);
                _wWarm = !SessionCore.isMain(t);
                // 세트 도트 (본세트만). bit k = 완료/생략.
                var nd = 0;
                var doneBits = 0;
                var cur = -1;
                var f = SessionCore.slotByte(s, SessionCore.SR_FIRST);
                var end = f + SessionCore.slotByte(s, SessionCore.SR_NSETS);
                for (var i = f; i < end; i++) {
                    if (!SessionCore.isMain(i)) { continue; }
                    if (SessionCore.stStatus(i) != ST_PENDING) { doneBits |= 1 << nd; }
                    if (i == t) { cur = nd; }
                    nd++;
                }
                dotsN = nd;
                dotsDone = doneBits;
                dotsCur = cur;
                var next = rest && s != b[SessionCore.H_RESTOWNER] ? 1 : 0;
                if ((ex0 << 1 | next) != _titleKey) {
                    _titleKey = ex0 << 1 | next;
                    _title = TextCache.fit((next != 0 ? "다음 ▶ " : "") + Catalog.name(ex0), Graphics.FONT_XTINY, 34, ex0);
                }
                // 직전 기록 1줄. 「직전 132.5kg x 12회」 최장 ≈ y=128 XTINY 폭 이내라 fit 없음.
                var r = _wWarm ? 0 : DualAnchor.ref(t);
                var rr = DualAnchor.repsOf(r);
                _refLine = DualAnchor.hintOf(r) == DualAnchor.REF_PLAN ? ""
                    : (timed0 ? "직전 " + rr + "초"
                    : (_wWeighted ? "직전 " + num(DualAnchor.kgOf(r)) + "kg x " + rr + "회" : "직전 " + rr + "회"));
            }
            var ex = _wEx;
            var timed = _wTimed;
            var weighted = _wWeighted;
            var warm = _wWarm;
            var d = DualAnchor.derive(t, false);
            var reps = (d >> 16) & 0xFFF;
            var dkg = d & 0xFFFF;
            var uif = b[SessionCore.H_UIF];
            title = _title;
            numeric = true;
            var recording = p == PH_IN_SET;
            headerColor = recording ? PAL_BG : PAL_REST;
            headerPill = !recording && p != PH_REST_RUNNING && p != PH_TIMED_RUNNING;
            unit = "";
            aux = "";
            line1 = "";
            line2 = "";
            line2Pill = recording;
            badge = "";
            badgeColor = recording ? PAL_BG : PAL_TEXT;
            badgePill = false;
            stepDot = -1;
            arcColor = PAL_REST;

            if (recording) {
                // ② 기록: 화이트 반전 + 「기록」, UP/DOWN = 횟수(기본) 또는 무게(최소 단위 고정).
                bg = PAL_TEXT;
                fg = PAL_BG;
                header = warm ? "웜업 기록" : "기록";
                var editingWeight = (uif & UIF_WEIGHT) != 0;
                _bigNumber(editingWeight ? dkg : reps, editingWeight);
                color = editingWeight ? PAL_ARC : PAL_BG;
                if (editingWeight || weighted) {
                    var key2 = editingWeight ? reps | 0x10000 : dkg;
                    if (key2 != _auxKey) {
                        _auxKey = key2;
                        _auxText = editingWeight ? reps.toString() + " 회" : kg(dkg);
                    }
                    aux = _auxText;
                    badge = editingWeight ? "↕회" : "무게";
                    if (editingWeight) {
                        badgeColor = PAL_REST;
                        badgePill = true;
                    }
                }
            } else if (p == PH_PREP || p == PH_TIMED_PREP || rest) {
                // ① 준비 · ③ 휴식 다크 쌍둥이. 휴식 상단 = 타이머.
                if (p == PH_REST_RUNNING) {
                    header = time(sec);
                    var total = b[SessionCore.H_REST5] * 5;
                    arc = sec > 0 ? maxInt(1, 360 * sec / maxInt(sec, total)) : 0;
                } else if (rest) {
                    header = p == PH_REST_OVERTIME_SLEEP ? "+15:00+" : "+" + time(sec);
                    arc = 360;
                    arcColor = PAL_GO;
                } else {
                    header = warm ? "웜업" : (weighted ? "중량 선택" : (timed ? "시간 선택" : "횟수 선택"));
                    headerColor = warm ? PAL_WARM : PAL_REST;
                }
                if (timed) {
                    value = time(reps);
                } else {
                    _bigNumber(weighted ? dkg : reps, weighted);
                }
                if (timed || weighted) {
                    var idx = (uif & UIF_STEP_MASK) >> UIF_STEP_SHIFT;
                    var sk = (ex << 2) | idx;
                    if (sk != _stK) {
                        _stK = sk;
                        _stS = _stepLabel(ex, idx);
                    }
                    stepDot = idx;
                    badge = _stS;
                }
            } else {
                // 시간 운동 4상태
                if (p == PH_TIMED_RUNNING) {
                    header = "진행";
                    value = time(sec);
                    arc = maxInt(1, 360 * sec / maxInt(1, reps));
                    arcColor = PAL_FOCUS;
                } else {
                    header = p == PH_TIMED_DONE ? "완료" : "일시정지";
                    headerColor = p == PH_TIMED_DONE ? PAL_GO : PAL_REST;
                    value = time(SessionCore.timedRecordSec());
                    line1 = "목표 " + time(reps);
                    badge = "5초";
                }
                return true;
            }
            if (p != PH_TIMED_PREP) { line1 = _refLine; }
            if (!timed) {
                // 추천은 대상 구조(_wKey) 안에서 중량·전략으로만 바뀐다 → 기록 횟수 UP/DOWN 프레임은 derive·문자열 0회.
                // 「11회 추천」(Epley 노랑 · 기본 초록) 또는 빨강 「직전 6회 / 감량 권장」 (수동 횟수 무시 derive).
                var k = dkg | (DualAnchor.mode << 16);
                if (k != _l2K) {
                    _l2K = k;
                    var d2 = (b[SessionCore.SET_OFF + t * SessionCore.SET_REC + 1] & SF_MANUAL_REPS) != 0 ? DualAnchor.derive(t, true) : d;
                    var h = warm ? HINT_NONE : DualAnchor.hintOf(d2);
                    if (h != HINT_NONE) {
                        var last = SessionCore.slotByte(SessionCore.setByte(t, SessionCore.SE_SLOT), SessionCore.SR_LASTDONE);
                        _l2S = "직전 " + SessionCore.setWord(last, SessionCore.SE_VREPS) + "회 / " + (h == HINT_MORE_ASSIST ? "보조 증가 권장" : "감량 권장");
                        _l2C = PAL_DANGER;
                    } else {
                        _l2S = DualAnchor.repsOf(d2).toString() + "회 추천";
                        _l2C = !warm && DualAnchor.isEpley(d2) ? PAL_REST : PAL_GO;
                    }
                }
                line2 = _l2S;
                line2Color = _l2C;
            }
        }
        return true;
    }

    // List screen IDs (overlay IDs are shared with the cursor handler).
    const HOME_ROWS = 10;
    const RESUME_ROWS = 11;

    // 3줄 목록 (가운데 = 커서). 행 문구는 화면 ID 로 고른다.
    function _list(screen as Number, k as Number) as Void {
        title = screen == MENU ? "설정" : (screen == REORDER ? "종목 전환" : (screen == CONFIRM ? "운동을 끝낼까요?"
            : (screen == SETTINGS ? "세트 추천" : (screen == SWAP ? "현재 운동 대체" : (screen == GROUP ? "운동 부위 선택"
            : (screen == ADD ? "다른 종목 추가" : (screen == HOME_ROWS ? "FITLOG v2" : "이전 운동")))))));
        list = true;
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
                    var g = Catalog.orderedGroup(j);
                    label = g == 0 ? "가슴" : (g == 1 ? "등" : (g == 2 ? "하체" : (g == 3 ? "어깨" : (g == 4 ? "팔" : "코어"))));
                } else if (screen == SWAP || screen == ADD) {
                    label = Catalog.name(Catalog.choices[j]);
                } else if (screen == REORDER) {
                    if (j >= slotCount) {
                        label = j == slotCount && SessionCore.target() != NO_IDX ? "현재 운동 대체" : "다른 종목 추가";
                    } else {
                        var s = slots[j];
                        label = (s == pinned ? "★ " : "") + Catalog.name(SessionCore.slotByte(s, SessionCore.SR_EX));
                    }
                } else if (screen == SETTINGS) {
                    label = j == ANCHOR_DUAL ? "중량 + 횟수" : (j == ANCHOR_CONSERVATIVE ? "미달 횟수만" : "중량만");
                } else {
                    label = j == 0 ? "운동 종료" : "계속 운동";
                }
                label = TextCache.fit(label, i == 1 ? Graphics.FONT_TINY : Graphics.FONT_XTINY,
                    i == 0 ? 61 : (i == 1 ? 91 : 128), (screen << 8) | j);
            }
            rows[i] = label;
        }
        footer = "▲▼   START";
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
    // 단위 위치는 글자 수 추정 (측정 0, Phase 3 실기기에서 보정).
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
            _bigText = text;
            _bigX = 96 + ((text.length() - dots) * 26 + dots * 10) / 2 + 3;
        }
        value = _bigText;
        unit = weight ? "kg" : "회";
        unitX = _bigX;
    }

    // 비균등 무게표 종목만 칸 이동, 균등 격자(덤벨·바벨·핀·플레이트)는 kg 단위 (탭 C 계약).
    // FR55 kor 폰트에 ± 글리프가 없다 → "5kg" / "2.5kg" / "1칸" / "5초" (ASCII + 한글만).
    function _stepLabel(ex as Number, idx as Number) as String {
        var eq = Catalog.equip(ex);
        if (eq == EQ_TIMED) { return Catalog.cycleStep(eq, idx).toString() + "초"; }
        if (Catalog.fieldByte(ex, Catalog.C_TABLE, NO_IDX) != NO_IDX) { return (idx + 1).toString() + "칸"; }
        return num(Catalog.cycleStep(eq, idx)) + "kg";
    }
}
