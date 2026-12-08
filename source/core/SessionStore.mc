// core/SessionStore.mc — 단일 세션 버퍼 (docs/10 §3.1, docs/11 P0 세트별 직전 쌍, docs/12 §3).
// 본문 1,232B = 64B 헤더 + slotOrder[16] + Slot[16×12B] + Set[60×12B] + SetPrevKg[60×2B] + SetPrevReps[60×2B].
// schema 3 = 본문 + 8B 태그(SHA-256 앞 8B, H_CRC=0·태그 0 으로 정규화한 1,240B 전체의 해시) — 버퍼를 그대로 저장.
// schema 2 = CRC-16을 포함한 본문 1,232B. 이전 레코드 읽기 전용.
// prev 영역은 세션 시작 시 L2 에서 1회 채움(운동 중 I/O 0).
//
// Slot 12B : 0 exId · 1 flags(bit0-1 배지, bit2 히스토리 기반) · 2 firstSet · 3 nSets · 4 rest5
//            5 lastDoneSet(0xFF) · 6 minReps u16 · 8 maxReps u16 · 10 badgeDelta s16
// Set  12B : 0 slot · 1 flags(bit0-1 상태, bit2-3 종류, bit4 manualKg, bit5 manualReps) · 2 seq
//            3 setUid(세션 내 안정 ID, 1..255 단조 발급 · 포화 시 미사용 최소 양수) · 4 planKg u16 · 6 planReps u16 · 8 valKg u16 · 10 valReps u16
// SetPrevKg u16  : 직전 세션 동일 세트 실제 중량 (KG_UNSET = 없음)
// SetPrevReps u16: 직전 세션 동일 세트 실제 횟수/초 (PREV_NONE = 없음). 두 배열은 같은 세트의 쌍이며
//                  Set 배열과 같은 인덱스로 함께 이동한다.
import Toybox.Lang;

module SessionStore {
    const LEN = 1240;
    const LEN_CRC = 1232;
    const TAG_OFF = 1232;
    const SCHEMA = 3;
    const SCHEMA_CRC = 2;
    const MAGIC0 = 0x46;   // 'F'
    const MAGIC1 = 0x32;   // '2'

    const H_MAGIC0 = 0;
    const H_MAGIC1 = 1;
    const H_SCHEMA = 2;
    const H_KIND = 3;
    const H_CRC = 4;
    const H_LEN = 6;
    const H_GEN = 8;
    const H_SEEDREV = 12;
    const H_ROUTINE = 14;
    const H_PHASE = 15;
    const H_START = 16;
    const H_DUE = 20;
    const H_CURSLOT = 24;
    const H_CURSET = 25;
    const H_SEQ = 26;
    const H_RESTOWNER = 27;
    const H_NSLOTS = 28;
    const H_NSETS = 29;
    const H_HISTMASK = 30;
    const H_LASTMUT = 32;
    const H_LASTDONE_EP = 36;
    const H_UID = 40;
    const H_TEL = 44;
    const H_TREM = 48;
    const H_SWITCHED = 52;
    const H_UIF = 53;
    const H_REST5 = 54;      // restTotal5: 현재 휴식 원래 목표 ÷ 5초 (55 예약)
    const H_DUESUB = 56;
    const H_TCORR = 58;
    const H_SFLAGS = 60;
    const H_PIN_SLOT = 61;
    const H_PIN_SEC = 62;

    const ORDER_OFF = 64;
    const SLOT_OFF = 80;
    const SLOT_REC = 12;
    const SET_OFF = 272;
    const SET_REC = 12;
    const PREVKG_OFF = 992;
    const PREVREPS_OFF = 1112;

    const SR_EX = 0;
    const SR_FLAGS = 1;
    const SR_FIRST = 2;
    const SR_NSETS = 3;
    const SR_REST5 = 4;
    const SR_LASTDONE = 5;
    const SR_MIN = 6;
    const SR_MAX = 8;
    const SR_BADGE = 10;

    const SE_SLOT = 0;
    const SE_FLAGS = 1;
    const SE_SEQ = 2;
    const SE_UID = 3;
    const SE_PKG = 4;
    const SE_PREPS = 6;
    const SE_VKG = 8;
    const SE_VREPS = 10;

    // 검증 결과 (docs/10 §1-3.1 순서)
    const V_OK = 0;
    const V_TYPE = 1;
    const V_LEN = 2;
    const V_MAGIC = 3;
    const V_FUTURE = 4;
    const V_CRC = 5;
    const V_PARITY = 6;
    const V_BOUNDS = 7;
    const V_NOHASH = 8;   // schema 3 인데 해시 훅이 없다: 검증 불가 → 호출자가 잠근다

    var buf as ByteArray = new [LEN]b;
    // 앱 경계(Persistence)가 등록하는 (ByteArray) → digest 훅. null 이면 schema 3 을 읽거나 쓸 수 없다.
    var hasher as Method? = null;

    // ---- 헤더 접근 ---------------------------------------------------------------------
    function h8(o as Number) as Number {
        return buf[o];
    }

    function h16(o as Number) as Number {
        return readU16(buf, o);
    }

    function h32(o as Number) as Number {
        return readU32(buf, o);
    }

    function p8(o as Number, v as Number) as Void {
        buf[o] = v & 0xFF;
    }

    function p16(o as Number, v as Number) as Void {
        writeU16(buf, o, v);
    }

    function p32(o as Number, v as Number) as Void {
        writeU32(buf, o, v);
    }

    function kind() as Number {
        return buf[H_KIND];
    }

    function phase() as Number {
        return buf[H_PHASE];
    }

    function setPhase(p as Number) as Void {
        buf[H_PHASE] = p;
    }

    function gen() as Number {
        return readU32(buf, H_GEN);
    }

    function nSlots() as Number {
        return buf[H_NSLOTS];
    }

    function nSets() as Number {
        return buf[H_NSETS];
    }

    function curSlot() as Number {
        return buf[H_CURSLOT];
    }

    function curSet() as Number {
        return buf[H_CURSET];
    }

    function seq() as Number {
        return buf[H_SEQ];
    }

    function restOwner() as Number {
        return buf[H_RESTOWNER];
    }

    function setSflag(f as Number, on as Boolean) as Void {
        var v = buf[H_SFLAGS];
        buf[H_SFLAGS] = on ? (v | f) : (v & ~f);
    }

    function hasSflag(f as Number) as Boolean {
        return (buf[H_SFLAGS] & f) != 0;
    }

    function orderAt(k as Number) as Number {
        return buf[ORDER_OFF + k];
    }

    // ---- Slot 접근 ---------------------------------------------------------------------
    function _so(s as Number) as Number {
        return SLOT_OFF + s * SLOT_REC;
    }

    function slEx(s as Number) as Number {
        return buf[_so(s) + SR_EX];
    }

    function slotOf(ex as Number) as Number {
        for (var s = 0; s < nSlots(); s++) { if (slEx(s) == ex) { return s; } }
        return -1;
    }

    function slFirst(s as Number) as Number {
        return buf[_so(s) + SR_FIRST];
    }

    function slN(s as Number) as Number {
        return buf[_so(s) + SR_NSETS];
    }

    function slotEnd(s as Number) as Number {
        var o = _so(s);
        return buf[o + SR_FIRST] + buf[o + SR_NSETS];
    }

    function lastMain(s as Number) as Number {
        var first = slFirst(s);
        for (var i = slotEnd(s) - 1; i >= first; i--) {
            if (isMain(i)) { return i; }
        }
        return NO_IDX;
    }

    function slRestSec(s as Number) as Number {
        return buf[_so(s) + SR_REST5] * 5;
    }

    function slSetRest5(s as Number, r5 as Number) as Void {
        buf[_so(s) + SR_REST5] = clampInt(r5, 0, 255);
    }

    function slLastDone(s as Number) as Number {
        return buf[_so(s) + SR_LASTDONE];
    }

    function slMin(s as Number) as Number {
        return readU16(buf, _so(s) + SR_MIN);
    }

    function slMax(s as Number) as Number {
        return readU16(buf, _so(s) + SR_MAX);
    }

    (:testSupport)
    function stPrevKg(i as Number) as Number {
        return readU16(buf, PREVKG_OFF + i * 2);
    }

    (:testSupport)
    function stSetPrevKg(i as Number, kg as Number) as Void {
        writeU16(buf, PREVKG_OFF + i * 2, kg);
    }

    (:testSupport)
    function stPrevReps(i as Number) as Number {
        return readU16(buf, PREVREPS_OFF + i * 2);
    }

    (:testSupport)
    function stSetPrevReps(i as Number, v as Number) as Void {
        writeU16(buf, PREVREPS_OFF + i * 2, v);
    }

    function stSetPrevious(i as Number, kg as Number, reps as Number) as Void {
        var offset = i * 2;
        writeU16(buf, PREVKG_OFF + offset, kg);
        writeU16(buf, PREVREPS_OFF + offset, reps);
    }

    // ---- Set 접근 ----------------------------------------------------------------------
    function _eo(i as Number) as Number {
        return SET_OFF + i * SET_REC;
    }

    function selectSet(i as Number) as Void {
        buf[H_CURSET] = i;
        if (i != NO_IDX) { buf[H_CURSLOT] = stSlot(i); }
    }

    function stSlot(i as Number) as Number {
        return buf[_eo(i) + SE_SLOT];
    }

    function stFlags(i as Number) as Number {
        return buf[_eo(i) + SE_FLAGS];
    }

    function stSetFlags(i as Number, f as Number) as Void {
        buf[_eo(i) + SE_FLAGS] = f;
    }

    function stStatus(i as Number) as Number {
        return buf[_eo(i) + SE_FLAGS] & SET_ST_MASK;
    }

    function stSetStatus(i as Number, st as Number) as Void {
        var o = _eo(i) + SE_FLAGS;
        buf[o] = (buf[o] & ~SET_ST_MASK & 0xFF) | st;
    }

    function stKind(i as Number) as Number {
        return (buf[_eo(i) + SE_FLAGS] & SET_KIND_MASK) >> SET_KIND_SHIFT;
    }

    function stSeq(i as Number) as Number {
        return buf[_eo(i) + SE_SEQ];
    }

    function stSetSeq(i as Number, q as Number) as Void {
        buf[_eo(i) + SE_SEQ] = q;
    }

    function stUid(i as Number) as Number {
        return buf[_eo(i) + SE_UID];
    }

    function stPKg(i as Number) as Number {
        return readU16(buf, _eo(i) + SE_PKG);
    }

    function stPReps(i as Number) as Number {
        return readU16(buf, _eo(i) + SE_PREPS);
    }

    function stVKg(i as Number) as Number {
        return readU16(buf, _eo(i) + SE_VKG);
    }

    function stVReps(i as Number) as Number {
        return readU16(buf, _eo(i) + SE_VREPS);
    }

    function stSetVal(i as Number, kg as Number, reps as Number) as Void {
        writeU32(buf, _eo(i) + SE_VKG, (kg & 0xFFFF) | (reps << 16));
    }

    (:testSupport)
    function stSetVKg(i as Number, kg as Number) as Void {
        writeU16(buf, _eo(i) + SE_VKG, kg);
    }

    (:testSupport)
    function stSetVReps(i as Number, r as Number) as Void {
        writeU16(buf, _eo(i) + SE_VREPS, r);
    }

    function isMain(i as Number) as Boolean {
        return (buf[_eo(i) + SE_FLAGS] & SET_KIND_MASK) == 0;
    }

    function mainCount(s as Number) as Number {
        return countMain(s, -1);
    }

    // A negative status counts all main sets. An omitted slot (NO_IDX) scans the workout.
    function countMain(s as Number, status as Number) as Number {
        var first = s == NO_IDX ? 0 : slFirst(s);
        var end = s == NO_IDX ? nSets() : first + slN(s);
        var mask = status < 0 ? SET_KIND_MASK : SET_KIND_MASK | SET_ST_MASK;
        return _countFlags(first, end, mask, status < 0 ? 0 : status);
    }

    function countStatus(st as Number) as Number {
        return _countFlags(0, nSets(), SET_ST_MASK, st);
    }

    function _countFlags(first as Number, end as Number, mask as Number, flags as Number) as Number {
        var c = 0;
        var limit = _eo(end);
        for (var o = _eo(first) + SE_FLAGS; o < limit; o += SET_REC) {
            if ((buf[o] & mask) == flags) { c++; }
        }
        return c;
    }

    // ---- 초기화 · 구성 (Warm) ---------------------------------------------------------
    // EMPTY 버퍼로 초기화. gen·sessionUid 는 보존해 다음 저장이 더 높은 gen 으로 덮도록 한다.
    function initEmpty() as Void {
        var g = gen();
        var uid = readU32(buf, H_UID);
        var wasEmpty = buf[H_MAGIC0] == MAGIC0 && kind() == SK_EMPTY;
        var routine = wasEmpty ? h8(H_ROUTINE) : NO_IDX;
        var pinSec = wasEmpty ? h16(H_PIN_SEC) : 0;
        var pinEx = pinSec != 0 ? h8(H_PIN_SLOT) : NO_IDX;
        Bytes.fill(buf, 0, PREVKG_OFF, 0);
        Bytes.fill(buf, PREVKG_OFF, LEN - PREVKG_OFF, 0xFF);
        emptyHeader(buf, g, uid, routine, pinEx, pinSec);
        buf[H_SCHEMA] = SCHEMA;
        writeU16(buf, H_LEN, LEN);
    }

    // New EMPTY images have zeroed body and zero pin seconds when there is no journal.
    function emptyHeader(image as ByteArray, g as Number, uid as Number, routine as Number,
        pinEx as Number, pinSec as Number) as Void {
        image[H_MAGIC0] = MAGIC0;
        image[H_MAGIC1] = MAGIC1;
        image[H_KIND] = SK_EMPTY;
        writeU32(image, H_GEN, g);
        writeU32(image, H_UID, uid);
        image[H_ROUTINE] = routine;
        // curSlot=FF, curSet=FF, seq=0, restOwner=FF.
        writeU32(image, H_CURSLOT, 0xFF00FFFF);
        image[H_SWITCHED] = NO_IDX;
        image[H_PIN_SLOT] = pinEx;
        writeU16(image, H_PIN_SEC, pinSec);
    }

    function beginSession(routineId as Number, seedRev as Number, uid as Number, startEpoch as Number) as Void {
        initEmpty();
        buf[H_KIND] = SK_STRENGTH;
        buf[H_ROUTINE] = routineId;
        buf[H_PHASE] = PH_PREPARING;
        writeU16(buf, H_SEEDREV, seedRev);
        writeU32(buf, H_UID, uid);
        writeU32(buf, H_START, startEpoch);
    }

    (:testSupport)
    function addSlot(ex as Number, minR as Number, maxR as Number, rest5 as Number, flags as Number, badge as Number) as Number {
        var s = configureSlot(-1, ex, minR, maxR, rest5);
        if (s >= 0) {
            buf[_so(s) + SR_FLAGS] = flags;
            writeU16(buf, _so(s) + SR_BADGE, badge);
        }
        return s;
    }

    // Append a slot, or replace an empty slot's prescription in place.
    function configureSlot(s as Number, ex as Number, minR as Number, maxR as Number, rest5 as Number) as Number {
        if (s < 0) {
            s = nSlots();
            if (s >= MAX_SLOTS || ex < 0 || ex >= NO_IDX || rest5 < 0 || rest5 > 255 || minR > maxR) {
                return -1;
            }
            var slot = _so(s);
            buf[slot + SR_FLAGS] = BADGE_NEW;
            buf[slot + SR_FIRST] = nSets();
            buf[slot + SR_NSETS] = 0;
            buf[slot + SR_LASTDONE] = NO_IDX;
            writeU16(buf, slot + SR_BADGE, 0);
            buf[ORDER_OFF + s] = s;
            buf[H_NSLOTS] = s + 1;
        }
        var o = _so(s);
        buf[o + SR_EX] = ex;
        buf[o + SR_REST5] = rest5;
        writeU32(buf, o + SR_MIN, (minR & 0xFFFF) | (maxR << 16));
        return s;
    }

    // 생존 세트 최대 UID + 1 (u8). 255 포화 시 미사용 최소 양수 — 호출 시 세트 < 60 이므로 항상 존재.
    function _nextUid() as Number {
        var n = nSets();
        var m = 0;
        for (var i = 0; i < n; i++) {
            var u = stUid(i);
            if (u > m) {
                m = u;
            }
        }
        if (m < 255) {
            return m + 1;
        }
        var c = 1;
        for (var j = 0; j < n; j++) {
            if (stUid(j) == c) {
                c++;
                j = -1;   // 후보가 쓰이고 있으면 다음 후보로 처음부터 재검사
            }
        }
        return c;
    }

    // Move each set and its previous-session weight and reps in lockstep.
    function _shiftSets(src as Number, dst as Number, cnt as Number) as Void {
        if (cnt == 0) { return; }
        Bytes.move(buf, _eo(src), _eo(dst), cnt * SET_REC);
        Bytes.move(buf, PREVKG_OFF + src * 2, PREVKG_OFF + dst * 2, cnt * 2);
        Bytes.move(buf, PREVREPS_OFF + src * 2, PREVREPS_OFF + dst * 2, cnt * 2);
    }

    function _clearPrev(i as Number) as Void {
        stSetPrevious(i, KG_UNSET, PREV_NONE);
    }

    function _writeSet(i as Number, s as Number, kindV as Number, pkg as Number, preps as Number, uid as Number) as Void {
        var o = _eo(i);
        buf[o + SE_SLOT] = s;
        buf[o + SE_FLAGS] = (kindV << SET_KIND_SHIFT) & SET_KIND_MASK;
        buf[o + SE_SEQ] = 0;
        buf[o + SE_UID] = uid;
        var draft = (pkg & 0xFFFF) | (preps << 16);
        writeU32(buf, o + SE_PKG, draft);
        writeU32(buf, o + SE_VKG, draft);
        _clearPrev(i);
    }

    // 마지막 슬롯 끝에 세트 추가 (세션 구성 시). 실패 시 -1.
    function appendSet(s as Number, kindV as Number, pkg as Number, preps as Number) as Number {
        return s != nSlots() - 1 ? -1 : insertSet(s, nSets(), kindV, pkg, preps);
    }

    // 슬롯 s 의 절대 위치 pos(first..first+n) 에 세트 삽입 + memmove + 인덱스 재매핑.
    // 거절 시 -1 이고 버퍼는 한 바이트도 바뀌지 않는다.
    function insertSet(s as Number, pos as Number, kindV as Number, pkg as Number, preps as Number) as Number {
        var n = nSets();
        if (s < 0 || s >= nSlots() || n >= MAX_SETS
            || (kindV == KIND_MAIN && mainCount(s) >= MAX_MAIN_PER_SLOT)) {
            return -1;
        }
        var f = slFirst(s);
        var cnt = slN(s);
        if (pos < f || pos > f + cnt) {
            return -1;
        }
        var uid = _nextUid();
        _shiftSets(pos, pos + 1, n - pos);
        _reindex(s, pos, 1);
        _writeSet(pos, s, kindV, pkg, preps, uid);
        return pos;
    }

    // insertSet 의 역연산: 미완료 세트 i 제거 + memmove + 인덱스 재매핑 (insert→remove 바이트 왕복 동일).
    // 거절 시 false 이고 버퍼는 바뀌지 않는다. curSet 이 i 였다면 호출자가 다시 지정한다.
    function removeSet(i as Number) as Boolean {
        var n = nSets();
        if (i < 0 || i >= n || stStatus(i) != ST_PENDING) {
            return false;
        }
        var s = stSlot(i);
        var cnt = slN(s);
        if (cnt <= 1) { return false; }
        eraseUnrecorded(i, s);
        return true;
    }

    function eraseUnrecorded(i as Number, s as Number) as Void {
        var n = nSets();
        _shiftSets(i + 1, i, n - i - 1);
        Bytes.fill(buf, _eo(n - 1), SET_REC, 0);
        _clearPrev(n - 1);
        _reindex(s, i + 1, -1);
    }

    // Called only for an empty slot. References above it keep the same owner.
    function eraseSlot(s as Number) as Void {
        var n = nSlots() - 1;
        Bytes.move(buf, _so(s + 1), _so(s), (n - s) * SLOT_REC);
        p8(H_NSLOTS, n);
        var k = 0;
        for (var j = 0; j <= n; j++) {
            var slot = orderAt(j);
            if (slot != s) { p8(ORDER_OFF + k, slot > s ? slot - 1 : slot); k++; }
        }
        for (var i = slFirst(s); s < n && i < nSets(); i++) { p8(_eo(i), stSlot(i) - 1); }
        _shiftSlot(H_CURSLOT, s);
        _shiftSlot(H_RESTOWNER, s);
        _shiftSlot(H_SWITCHED, s);
        _shiftSlot(H_PIN_SLOT, s);
    }

    function _shiftSlot(field as Number, removed as Number) as Void {
        var s = h8(field);
        if (s != NO_IDX && s >= removed) { p8(field, s == removed ? NO_IDX : s - 1); }
    }

    // insert(d=+1)/remove(d=-1) 공통: 세트 수·슬롯 세트 수·이후 슬롯 first·lastDone·curSet 중 ≥ th 를 d 만큼 이동.
    function _reindex(s as Number, th as Number, d as Number) as Void {
        var n = nSets();
        buf[H_NSETS] = n + d;
        buf[_so(s) + SR_NSETS] = slN(s) + d;
        var ns = nSlots();
        if (th == n && s == ns - 1 && d > 0) { return; }
        for (var t = 0; t < ns; t++) {
            var o = _so(t);
            if (t > s) {
                buf[o + SR_FIRST] = buf[o + SR_FIRST] + d;
            }
            var ld = buf[o + SR_LASTDONE];
            if (ld != NO_IDX && ld >= th) {
                buf[o + SR_LASTDONE] = ld + d;
            }
        }
        var cs = curSet();
        if (cs != NO_IDX && cs >= th) {
            buf[H_CURSET] = cs + d;
        }
    }

    // ---- 질의 --------------------------------------------------------------------------
    function firstPendingOf(s as Number) as Number {
        var f = slFirst(s);
        var e = f + slN(s);
        for (var i = f; i < e; i++) {
            if (stStatus(i) == ST_PENDING) {
                return i;
            }
        }
        return NO_IDX;
    }

    // 다음 수행 대상: 현재 슬롯의 첫 미완료, 없으면 slotOrder 순 첫 미완료 슬롯.
    function nextTarget() as Number {
        var ns = nSlots();
        var cs = curSlot();
        for (var k = -1; k < ns; k++) {
            var slot = k < 0 ? cs : orderAt(k);
            if (slot < ns) {
                var set = firstPendingOf(slot);
                if (set != NO_IDX) { return set; }
            }
        }
        return NO_IDX;
    }

    function slotHasPending(s as Number) as Boolean {
        return firstPendingOf(s) != NO_IDX;
    }

    function setWithSeq(q as Number) as Number {
        var n = nSets();
        for (var i = 0; i < n; i++) {
            if (stStatus(i) == ST_DONE && stSeq(i) == q) {
                return i;
            }
        }
        return NO_IDX;
    }

    // 슬롯의 앵커 = seq 가 가장 큰 완료 본세트 (웜업·드롭 제외).
    function recomputeLastDone(s as Number) as Void {
        var f = slFirst(s);
        var e = f + slN(s);
        var best = NO_IDX;
        var bq = 0;
        for (var i = f; i < e; i++) {
            if (stStatus(i) == ST_DONE && isMain(i) && stSeq(i) > bq) {
                bq = stSeq(i);
                best = i;
            }
        }
        buf[_so(s) + SR_LASTDONE] = best;
    }

    // slot 을 curSlot 바로 앞으로 이동 (순열 보존).
    function moveBefore(slot as Number, before as Number) as Void {
        if (slot == before) { return; }
        var end = ORDER_OFF + nSlots() - 1;
        var from = -1;
        var to = end;
        for (var k = ORDER_OFF; k <= end; k++) {
            var v = buf[k];
            if (v == slot) { from = k; }
            if (v == before) { to = k; }
        }
        if (from < 0) { return; }
        if (from < to) {
            // A missing target appends; a present target moves left by one after removal.
            if (buf[to] == before) { to--; }
            Bytes.move(buf, from + 1, from, to - from);
        } else {
            Bytes.move(buf, to, to + 1, from - to);
        }
        buf[to] = slot;
    }

    // ---- 봉인 · 검증 (Cold) -----------------------------------------------------------
    // schema 2 CRC-16: 본문 [0, 1232) 에서 CRC 칸 제외.
    function crcOf(b as ByteArray) as Number {
        return Bytes.crc16(b, 0, LEN_CRC, H_CRC, 2);
    }

    // 태그 칸을 0 으로 정규화한 b 전체를 그 자리에서 해시한다 (slice·복사 0회).
    function _digest(b as ByteArray, h as Method) as ByteArray {
        writeU32(b, TAG_OFF, 0);
        writeU32(b, TAG_OFF + 4, 0);
        return h.invoke(b) as ByteArray;
    }

    // All writes use schema 3. Persistence checks that SHA-256 is available.
    function sealImage(b as ByteArray) as ByteArray {
        b[H_SCHEMA] = SCHEMA;
        writeU16(b, H_LEN, LEN);
        writeU16(b, H_CRC, 0);
        Bytes.copy(_digest(b, hasher as Method), 0, b, TAG_OFF, 8);
        return b;
    }

    (:testSupport)
    function seal() as Void {
        sealImage(buf);
    }

    // A/B 후보 검증. parity = 이 키가 기대하는 (gen & 1).
    // 길이: schema 3 = 1,240B, schema 2 = 1,232B (schema 2 로 봉인된 1,240B RAM 버퍼는 본문만 본다).
    function validate(v as Object?, parity as Number) as Number {
        if (!(v instanceof Lang.ByteArray)) {
            return V_TYPE;
        }
        var b = v as ByteArray;
        var n = b.size();
        if (n != LEN && n != LEN_CRC) { return V_LEN; }
        var declared = readU16(b, H_LEN);
        if (declared != n && declared != LEN_CRC) { return V_LEN; }
        var version = Bytes.imageVersion(b, MAGIC0, SCHEMA);
        if (version != V_OK) { return version; }
        var sc = b[H_SCHEMA];
        if (sc == SCHEMA && declared == LEN) {
            var h = hasher;
            if (h == null) {
                return V_NOHASH;
            }
            // 태그 8B 를 로컬에 보관 → 0 정규화 후 해시 → 원복 (호출자 배열 불변).
            var lo = readU32(b, TAG_OFF);
            var hi = readU32(b, TAG_OFF + 4);
            var d = _digest(b, h);
            writeU32(b, TAG_OFF, lo);
            writeU32(b, TAG_OFF + 4, hi);
            if (readU32(d, 0) != lo || readU32(d, 4) != hi) {
                return V_CRC;
            }
        } else if (sc != SCHEMA_CRC || declared != LEN_CRC || crcOf(b) != readU16(b, H_CRC)) {
            return V_CRC;
        }
        var result = Bytes.imageParity(b, parity);
        return result != V_OK || _bounds(b) ? result : V_BOUNDS;
    }

    function _bounds(b as ByteArray) as Boolean {
        var catalog = Catalog;
        var k = b[H_KIND];
        if (k == SK_EMPTY) {
            var sec = readU16(b, H_PIN_SEC);
            return sec == 0 || (b[H_PIN_SLOT] != NO_IDX
                && ProfileStore.validPin(sec));
        }
        var p = b[H_PHASE];
        if (k != SK_STRENGTH || p < PH_PREP || p > PH_FINISHING) {
            return false;
        }
        var ns = b[H_NSLOTS];
        var n = b[H_NSETS];
        var flags = b[H_SFLAGS];
        var pin = b[H_PIN_SLOT];
        var pinSec = readU16(b, H_PIN_SEC);
        if (((flags & SFL_FINISHING) != 0) != (p == PH_FINISHING)
            || (pin != NO_IDX && !ProfileStore.validPin(pinSec))) {
            return false;
        }
        if (ns < 1 || ns > MAX_SLOTS || n < 1 || n > MAX_SETS) {
            return false;
        }
        var seen = 0;
        for (var j = 0; j < ns; j++) {
            var s = b[ORDER_OFF + j];
            if (s >= ns || (seen & (1 << s)) != 0) {
                return false;
            }
            seen |= (1 << s);
        }
        var end = 0;
        var hs = b[H_SEQ];
        if (hs > n) { return false; }
        var done = 0;
        var seenSets = new [40]b;  // sequence 0..60 (8B), set UID 0..255 (32B)
        for (var slot = 0; slot < ns; slot++) {
            var o = SLOT_OFF + slot * SLOT_REC;
            var first = b[o + SR_FIRST];
            var count = b[o + SR_NSETS];
            var ex = b[o + SR_EX];
            if (first != end || count == 0 || first + count > n || !catalog.exists(ex)) {
                return false;
            }
            end = first + count;
            var latest = NO_IDX;
            var highSeq = 0;
            var mains = 0;
            var timed = catalog.isTimed(ex);
            var limit = timed ? SEC_MAX : REPS_MAX;
            var maxKg = catalog.maxKg(ex);
            for (var i = first; i < end; i++) {
                var so = SET_OFF + i * SET_REC;
                var f = b[so + SE_FLAGS];
                var st = f & SET_ST_MASK;
                var q = b[so + SE_SEQ];
                var uid = b[so + SE_UID];
                var pv = readU16(b, so + SE_PREPS);
                var hv = readU16(b, PREVREPS_OFF + i * 2);
                var hk = readU16(b, PREVKG_OFF + i * 2);
                if (b[so + SE_SLOT] != slot || pv > limit || (timed && pv < SEC_MIN)
                    || readU16(b, so + SE_VREPS) > limit || (hv != PREV_NONE && hv > limit)
                    || (hk != KG_UNSET && hk > maxKg) || uid == 0 || Bytes.seenSet(seenSets, uid + 64)
                    || st > ST_SKIPPED || ((f & SET_KIND_MASK) >> SET_KIND_SHIFT) > KIND_DROP) {
                    return false;
                }
                if (st == ST_DONE) {
                    if (q == 0 || q > hs || Bytes.seenSet(seenSets, q)) { return false; }
                    done++;
                } else if (q != 0) {
                    return false;
                }
                if ((f & SET_KIND_MASK) == 0) {
                    mains++;
                    if (q > highSeq) {
                        highSeq = q;
                        latest = i;
                    }
                }
            }
            if (b[o + SR_LASTDONE] != latest || mains > MAX_MAIN_PER_SLOT) { return false; }
        }
        if (end != n || done != hs) { return false; }
        var cs = b[H_CURSLOT];
        var ct = b[H_CURSET];
        if (cs >= ns || (p < PH_ALL_DONE
            ? ct >= n || b[SET_OFF + ct * SET_REC + SE_SLOT] != cs
                || (b[SET_OFF + ct * SET_REC + SE_FLAGS] & SET_ST_MASK) != ST_PENDING
            : ct != NO_IDX)) {
            return false;
        }
        var owner = b[H_RESTOWNER];
        if (owner >= ns && (owner != NO_IDX || (p >= PH_REST_RUNNING && p <= PH_REST_OVERTIME_SLEEP))) {
            return false;
        }
        if (ct < n) {
            var timedPhase = p >= PH_TIMED_PREP && p <= PH_TIMED_DONE;
            if (p <= PH_TIMED_DONE && timedPhase != catalog.isTimed(b[SLOT_OFF + cs * SLOT_REC])) {
                return false;
            }
        }
        return readU16(b, H_DUESUB) < 1000
            && _idxOk(b[H_SWITCHED], ns) && _idxOk(pin, ns);
    }

    function _idxOk(v as Number, lim as Number) as Boolean {
        return v == NO_IDX || v < lim;
    }

    // 검증된 후보(두 형식)의 본문을 활성 버퍼로 채택 (사본 복사, 참조 공유 금지). 태그는 다음 봉인이 쓴다.
    function adopt(b as ByteArray) as Void {
        Bytes.copy(b, 0, buf, 0, LEN_CRC);
        if (kind() == SK_EMPTY) {
            initEmpty();
        }
    }
}
