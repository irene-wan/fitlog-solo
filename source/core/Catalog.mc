// core/Catalog.mc — 카탈로그(종목 20B 레코드)·비균등 무게표·루틴 테이블 접근자.
// exId → denseIndex 255B 역인덱스(0xFF 미등록)를 로드 시 구축해 희소 ID·tombstone 에 안전하다 (docs/10 §1-2.3).
//
// catBin : [schema u8][n u8] + n × 20B
//   0 exId · 1 flags(bit0-2 기구 0..6, bit3 단위=초, bit4 tombstone) · 2 근육군 · 3 stepX10(0=프리셋)
//   4 tableId(0xFF 없음) · 5 metX10 · 6 minKgX10 u16(0xFFFF=프리셋) · 8 maxKgX10 u16(0xFFFF=프리셋)
//   10 defMin u16 · 12 defMax u16 · 14 defRest5 · 15 예약 · 16..19 swap[4](0xFF 없음)
// wtBin  : [n u8] + 표마다 [L u8] + L × kgX10 u16 (엄격 오름차순, 1 ≤ L ≤ 32, n ≤ 8)
// rtBin  : [schema u8][nR u8] + 루틴마다 [routineId u8][nItems u8] + 항목 × 9B
//   0 exId · 1 sets · 2 min u16 · 4 max u16 · 6 rest5 · 7 startKgX10 u16(0xFFFF=미설정)
import Toybox.Lang;

module Catalog {
    const CAT_SCHEMA = 1;
    const CAT_HDR = 2;
    const CAT_REC = 20;
    const C_EX = 0;
    const C_FLAGS = 1;
    const C_MUSCLE = 2;
    const C_STEP = 3;
    const C_TABLE = 4;
    const C_MET = 5;
    const C_MINKG = 6;
    const C_MAXKG = 8;
    const C_DEFMIN = 10;
    const C_DEFMAX = 12;
    const C_DEFREST5 = 14;
    const C_SWAP = 16;
    const F_EQ_MASK = 0x07;
    const F_UNIT_SEC = 0x08;
    const F_TOMBSTONE = 0x10;
    const MAX_EX = 60;
    const MAX_TABLES = 8;
    const MAX_TABLE_LEN = 32;
    const RT_SCHEMA = 1;
    const RT_ITEM = 9;
    const MAX_ROUTINES = 8;

    var _cat as ByteArray = new [0]b;
    var _n as Number = 0;
    var _rev as ByteArray = new [255]b;
    var _wt as ByteArray = new [1]b;
    var _wtOff as Array<Number> = new Array<Number>[MAX_TABLES];
    var _wtLen as Array<Number> = new Array<Number>[MAX_TABLES];
    var _nTables as Number = 0;
    var _names as Array<String> = [] as Array<String>;
    var _rt as ByteArray = new [0]b;
    var _rtOff as Array<Number> = new Array<Number>[MAX_ROUTINES];
    var _nRt as Number = 0;
    var _rtNames as Array<String> = [] as Array<String>;
    var _rtPreview as Array<String> = [] as Array<String>;
    var rev as Number = 0;   // load() 마다 증가: WeightModel 격자 캐시 무효화 (테스트 재적재 포함)

    // ---- 로드 · 검증 (Cold) ----------------------------------------------------------
    function load(cat as ByteArray, wt as ByteArray) as Boolean {
        rev++;
        _n = 0;
        _nTables = 0;
        Bytes.fill(_rev, 0, 255, NO_IDX);
        if (!_loadTables(wt)) {
            return false;
        }
        var sz = cat.size();
        if (sz < CAT_HDR || (cat[0] & 0xFF) != CAT_SCHEMA) {
            return false;
        }
        var n = cat[1] & 0xFF;
        if (n > MAX_EX || sz != CAT_HDR + n * CAT_REC) {
            return false;
        }
        for (var d = 0; d < n; d++) {
            var o = CAT_HDR + d * CAT_REC;
            var ex = cat[o + C_EX] & 0xFF;
            var fl = cat[o + C_FLAGS] & 0xFF;
            var eq = fl & F_EQ_MASK;
            var tb = cat[o + C_TABLE] & 0xFF;
            if (ex == NO_IDX || (_rev[ex] & 0xFF) != NO_IDX) {
                Bytes.fill(_rev, 0, 255, NO_IDX);
                return false;   // 255 예약 / ID 충돌
            }
            if (eq > EQ_PLATE_HEAVY || (cat[o + C_MUSCLE] & 0xFF) > 5) {
                Bytes.fill(_rev, 0, 255, NO_IDX);
                return false;
            }
            if ((eq == EQ_TIMED) != ((fl & F_UNIT_SEC) != 0)) {
                Bytes.fill(_rev, 0, 255, NO_IDX);
                return false;
            }
            if (tb != NO_IDX && tb >= _nTables) {
                Bytes.fill(_rev, 0, 255, NO_IDX);
                return false;
            }
            _rev[ex] = d;
        }
        _names = new Array<String>[n];
        _cat = cat;
        _n = n;
        return true;
    }

    function _loadTables(wt as ByteArray) as Boolean {
        var sz = wt.size();
        if (sz < 1) {
            return false;
        }
        var n = wt[0] & 0xFF;
        if (n > MAX_TABLES) {
            return false;
        }
        var o = 1;
        for (var t = 0; t < n; t++) {
            if (o >= sz) {
                return false;
            }
            var len = wt[o] & 0xFF;
            if (len < 1 || len > MAX_TABLE_LEN || o + 1 + len * 2 > sz) {
                return false;   // 빈 무게표 거부
            }
            var prev = -1;
            for (var i = 0; i < len; i++) {
                var v = Bytes.u16(wt, o + 1 + i * 2);
                if (v <= prev || v >= KG_UNSET) {
                    return false;
                }
                prev = v;
            }
            _wtOff[t] = o + 1;
            _wtLen[t] = len;
            o += 1 + len * 2;
        }
        if (o != sz) {
            return false;
        }
        _wt = wt;
        _nTables = n;
        return true;
    }

    function loadRoutines(rt as ByteArray) as Boolean {
        _nRt = 0;
        var sz = rt.size();
        if (sz < 2 || (rt[0] & 0xFF) != RT_SCHEMA) {
            return false;
        }
        var n = rt[1] & 0xFF;
        if (n > MAX_ROUTINES) {
            return false;
        }
        var o = 2;
        for (var r = 0; r < n; r++) {
            if (o + 2 > sz) {
                return false;
            }
            var cnt = rt[o + 1] & 0xFF;
            if (cnt < 1 || cnt > MAX_SLOTS || o + 2 + cnt * RT_ITEM > sz) {
                return false;
            }
            _rtOff[r] = o;
            o += 2 + cnt * RT_ITEM;
        }
        if (o != sz) {
            return false;
        }
        _rt = rt;
        _nRt = n;
        return true;
    }

    function setNameGroup(group as Number, names as Array<String>) as Void {
        var i = 0;
        for (var d = 0; d < _n && i < names.size(); d++) {
            if (muscle(exAt(d)) == group) {
                _names[d] = names[i];
                i++;
            }
        }
    }

    function setRoutineNames(names as Array<String>, previews as Array<String>) as Void {
        _rtNames = names;
        _rtPreview = previews;
    }

    // ---- 종목 질의 ---------------------------------------------------------------------
    function count() as Number {
        return _n;
    }

    function exAt(d as Number) as Number {
        return _cat[CAT_HDR + d * CAT_REC + C_EX] & 0xFF;
    }

    function dense(ex as Number) as Number {
        if (ex < 0 || ex >= 255) {
            return NO_IDX;
        }
        return _rev[ex] & 0xFF;
    }

    function exists(ex as Number) as Boolean {
        var d = dense(ex);
        if (d == NO_IDX) {
            return false;
        }
        return (_cat[CAT_HDR + d * CAT_REC + C_FLAGS] & F_TOMBSTONE) == 0;
    }

    // FR55 함수 호출 1회 ≈ 0.25ms (run3 역산): 핫 질의는 dense 를 인라인해 호출 깊이 1단으로 유지한다.
    function _o(ex as Number) as Number {
        if (ex < 0 || ex >= 255) {
            return -1;
        }
        var d = _rev[ex] & 0xFF;
        return (d == NO_IDX) ? -1 : (CAT_HDR + d * CAT_REC);
    }

    function _flags(ex as Number) as Number {
        if (ex < 0 || ex >= 255) {
            return EQ_BODYWEIGHT;
        }
        var d = _rev[ex] & 0xFF;
        return (d == NO_IDX) ? EQ_BODYWEIGHT : (_cat[CAT_HDR + d * CAT_REC + C_FLAGS] & 0xFF);
    }

    function equip(ex as Number) as Number {
        return _flags(ex) & F_EQ_MASK;
    }

    function isTimed(ex as Number) as Boolean {
        return (_flags(ex) & F_UNIT_SEC) != 0;
    }

    function isAssisted(ex as Number) as Boolean {
        return (_flags(ex) & F_EQ_MASK) == EQ_ASSISTED;
    }

    // Phase 1: 무가중 맨몸·시간 종목은 중량 조절 비활성.
    function usesWeight(ex as Number) as Boolean {
        var e = _flags(ex) & F_EQ_MASK;
        return e != EQ_TIMED && e != EQ_BODYWEIGHT;
    }

    function stepX10(ex as Number) as Number {
        var o = _o(ex);
        if (o < 0) {
            return 25;
        }
        var s = _cat[o + C_STEP] & 0xFF;
        return (s != 0) ? s : presetStep(_cat[o + C_FLAGS] & F_EQ_MASK);
    }

    function minKg(ex as Number) as Number {
        var o = _o(ex);
        if (o < 0) {
            return 0;
        }
        var v = Bytes.u16(_cat, o + C_MINKG);
        return (v == KG_UNSET) ? presetMin(_cat[o + C_FLAGS] & F_EQ_MASK) : v;
    }

    function maxKg(ex as Number) as Number {
        var o = _o(ex);
        if (o < 0) {
            return 0;
        }
        var v = Bytes.u16(_cat, o + C_MAXKG);
        return (v == KG_UNSET) ? presetMax(_cat[o + C_FLAGS] & F_EQ_MASK) : v;
    }

    function tableId(ex as Number) as Number {
        var o = _o(ex);
        return (o < 0) ? NO_IDX : (_cat[o + C_TABLE] & 0xFF);
    }

    function muscle(ex as Number) as Number {
        var o = _o(ex);
        return (o < 0) ? 0 : (_cat[o + C_MUSCLE] & 0xFF);
    }

    function defMin(ex as Number) as Number {
        var o = _o(ex);
        return (o < 0) ? 0 : Bytes.u16(_cat, o + C_DEFMIN);
    }

    function defMax(ex as Number) as Number {
        var o = _o(ex);
        return (o < 0) ? 0 : Bytes.u16(_cat, o + C_DEFMAX);
    }

    function name(ex as Number) as String {
        var d = dense(ex);
        if (d == NO_IDX || d >= _names.size()) {
            return "?";
        }
        return _names[d] == null ? "?" : _names[d];
    }

    function tblLen(t as Number) as Number {
        return _wtLen[t];
    }

    function tblKg(t as Number, i as Number) as Number {
        return Bytes.u16(_wt, _wtOff[t] + i * 2);
    }

    // ---- 기구 프리셋 (seedgen.py PRESET_STEP_X10 와 동일, docs/10 §2-1) -----------------
    // 격자 최소 단위 = SCR_WORK 무게 수정 고정 단위 (ARG_MIN_STEP).
    function presetStep(eq as Number) as Number {
        if (eq == EQ_PIN || eq == EQ_DUMBBELL) {
            return 10;
        } else if (eq == EQ_TIMED) {
            return 0;
        }
        return 25;
    }

    // 격자 바닥: 바벨 = 빈봉 20kg, 덤벨 = 1kg, 그 외 0.
    function presetMin(eq as Number) as Number {
        if (eq == EQ_BARBELL) {
            return 200;
        }
        return (eq == EQ_DUMBBELL) ? 10 : 0;
    }

    function presetMax(eq as Number) as Number {
        if (eq == EQ_BARBELL) {
            return 3000;
        } else if (eq == EQ_PIN) {
            return 2000;
        } else if (eq == EQ_DUMBBELL) {
            return 600;
        } else if (eq == EQ_ASSISTED) {
            return 1500;
        } else if (eq == EQ_PLATE_HEAVY) {
            return 5000;
        }
        return 0;
    }

    // 준비·휴식 BACK 3단 순환표 (stepIdx 0,1,2). kg×10, 시간은 초. 무게표 종목은 1→2→3칸 (WeightModel.step).
    //   barbell/assisted ±5→10→2.5 · pin ±5→10→1 · dumbbell ±1→2→5 · timed 5→10→1초 · plate_heavy ±10→5→2.5
    function cycleStep(eq as Number, idx as Number) as Number {
        if (eq == EQ_TIMED) {
            return (idx == 0) ? 5 : ((idx == 1) ? 10 : 1);
        } else if (eq == EQ_PLATE_HEAVY) {
            return (idx == 0) ? 100 : ((idx == 1) ? 50 : 25);
        } else if (eq == EQ_DUMBBELL) {
            return (idx == 0) ? 10 : ((idx == 1) ? 20 : 50);
        } else if (eq == EQ_BODYWEIGHT) {
            return 0;
        }
        return (idx == 0) ? 50 : ((idx == 1) ? 100 : ((eq == EQ_PIN) ? 10 : 25));
    }

    // ---- 루틴 질의 ---------------------------------------------------------------------
    function routineCount() as Number {
        return _nRt;
    }

    function routineId(r as Number) as Number {
        return _rt[_rtOff[r]] & 0xFF;
    }

    function routineIndexOf(rid as Number) as Number {
        for (var r = 0; r < _nRt; r++) {
            if (routineId(r) == rid) {
                return r;
            }
        }
        return -1;
    }

    function itemCount(r as Number) as Number {
        return _rt[_rtOff[r] + 1] & 0xFF;
    }

    function _io(r as Number, k as Number) as Number {
        return _rtOff[r] + 2 + k * RT_ITEM;
    }

    function itemEx(r as Number, k as Number) as Number {
        return _rt[_io(r, k)] & 0xFF;
    }

    function itemSets(r as Number, k as Number) as Number {
        return _rt[_io(r, k) + 1] & 0xFF;
    }

    function itemMin(r as Number, k as Number) as Number {
        return Bytes.u16(_rt, _io(r, k) + 2);
    }

    function itemMax(r as Number, k as Number) as Number {
        return Bytes.u16(_rt, _io(r, k) + 4);
    }

    function itemRestSec(r as Number, k as Number) as Number {
        return (_rt[_io(r, k) + 6] & 0xFF) * 5;
    }

    function itemStartKg(r as Number, k as Number) as Number {
        return Bytes.u16(_rt, _io(r, k) + 7);
    }

    function routineName(r as Number) as String {
        if (r < 0 || r >= _rtNames.size()) {
            return "?";
        }
        return _rtNames[r];
    }

    // 홈 1줄 미리보기 (seedgen 생성: "인클라인 벤치프레스 · 랫풀다운 외 4").
    function routinePreview(r as Number) as String {
        if (r < 0 || r >= _rtPreview.size()) {
            return "";
        }
        return _rtPreview[r];
    }
}
