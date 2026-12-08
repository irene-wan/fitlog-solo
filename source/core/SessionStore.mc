// core/mc — 단일 세션 버퍼 (docs/10 §3.1, docs/11 P0 세트별 직전 쌍, docs/12 §3).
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

module SessionCore {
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
    const H_PIN_OWNER = 61;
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
    function setSflag(f as Number, on as Boolean) as Void {
        var v = buf[H_SFLAGS];
        buf[H_SFLAGS] = on ? (v | f) : (v & ~f);
    }

    function hasSflag(f as Number) as Boolean {
        return (buf[H_SFLAGS] & f) != 0;
    }

    // ---- Slot 접근 ---------------------------------------------------------------------
    function _so(s as Number) as Number {
        return SLOT_OFF + s * SLOT_REC;
    }

    function slotByte(s as Number, field as Number) as Number {
        return buf[_so(s) + field];
    }

    function slotWord(s as Number, field as Number) as Number {
        return readU16(buf, _so(s) + field);
    }

    function setByte(i as Number, field as Number) as Number {
        return buf[setOffset(i) + field];
    }

    function setWord(i as Number, field as Number) as Number {
        return readU16(buf, setOffset(i) + field);
    }

    function slotOf(ex as Number) as Number {
        for (var s = 0; s < buf[H_NSLOTS]; s++) { if (slotByte(s, SR_EX) == ex) { return s; } }
        return -1;
    }

    function slotEnd(s as Number) as Number {
        var o = _so(s);
        return buf[o + SR_FIRST] + buf[o + SR_NSETS];
    }

    function lastMain(s as Number) as Number {
        var first = slotByte(s, SR_FIRST);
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
    function setOffset(i as Number) as Number {
        return SET_OFF + i * SET_REC;
    }

    function selectSet(i as Number) as Void {
        buf[H_CURSET] = i;
        if (i != NO_IDX) { buf[H_CURSLOT] = setByte(i, SE_SLOT); }
    }

    function stStatus(i as Number) as Number {
        return buf[setOffset(i) + SE_FLAGS] & SET_ST_MASK;
    }

    function stSetStatus(i as Number, st as Number) as Void {
        var o = setOffset(i) + SE_FLAGS;
        buf[o] = (buf[o] & ~SET_ST_MASK) | st;
    }

    function stKind(i as Number) as Number {
        return (buf[setOffset(i) + SE_FLAGS] & SET_KIND_MASK) >> SET_KIND_SHIFT;
    }

    (:testSupport)
    function stSetVal(i as Number, kg as Number, reps as Number) as Void {
        writeU32(buf, setOffset(i) + SE_VKG, (kg & 0xFFFF) | (reps << 16));
    }

    (:testSupport)
    function stSetVKg(i as Number, kg as Number) as Void {
        writeU16(buf, setOffset(i) + SE_VKG, kg);
    }

    (:testSupport)
    function stSetVReps(i as Number, r as Number) as Void {
        writeU16(buf, setOffset(i) + SE_VREPS, r);
    }

    function isMain(i as Number) as Boolean {
        return (buf[setOffset(i) + SE_FLAGS] & SET_KIND_MASK) == 0;
    }

    // A negative status counts all main sets. An omitted slot (NO_IDX) scans the workout.
    function countMain(s as Number, status as Number) as Number {
        var first = s == NO_IDX ? 0 : slotByte(s, SR_FIRST);
        var end = s == NO_IDX ? buf[H_NSETS] : first + slotByte(s, SR_NSETS);
        var mask = status < 0 ? SET_KIND_MASK : SET_KIND_MASK | SET_ST_MASK;
        return _countFlags(first, end, mask, status < 0 ? 0 : status);
    }

    function _countFlags(first as Number, end as Number, mask as Number, flags as Number) as Number {
        var c = 0;
        var limit = setOffset(end);
        for (var o = setOffset(first) + SE_FLAGS; o < limit; o += SET_REC) {
            if ((buf[o] & mask) == flags) { c++; }
        }
        return c;
    }

    // ---- 초기화 · 구성 (Warm) ---------------------------------------------------------
    // EMPTY 버퍼로 초기화. gen·sessionUid 는 보존해 다음 저장이 더 높은 gen 으로 덮도록 한다.
    function initEmpty() as Void {
        var session = buf;
        var g = readU32(session, H_GEN);
        var uid = readU32(session, H_UID);
        var wasEmpty = session[H_MAGIC0] == MAGIC0 && session[H_KIND] == SK_EMPTY;
        var routine = wasEmpty ? session[H_ROUTINE] : NO_IDX;
        var pinSec = wasEmpty ? readU16(session, H_PIN_SEC) : 0;
        var pinEx = pinSec != 0 ? session[H_PIN_OWNER] : NO_IDX;
        Bytes.fill(session, 0, PREVKG_OFF, 0);
        Bytes.fill(session, PREVKG_OFF, LEN - PREVKG_OFF, 0xFF);
        emptyHeader(session, g, uid, routine, pinEx, pinSec);
    }

    // New EMPTY images have zeroed body and zero pin seconds when there is no journal.
    function emptyHeader(image as ByteArray, g as Number, uid as Number, routine as Number,
        pinEx as Number, pinSec as Number) as Void {
        writeU32(image, H_MAGIC0, MAGIC0 | (MAGIC1 << 8) | (SCHEMA << 16) | (SK_EMPTY << 24));
        writeU16(image, H_LEN, LEN);
        writeU32(image, H_GEN, g);
        writeU32(image, H_UID, uid);
        image[H_ROUTINE] = routine;
        // curSlot=FF, curSet=FF, seq=0, restOwner=FF.
        writeU32(image, H_CURSLOT, 0xFF00FFFF);
        image[H_SWITCHED] = NO_IDX;
        image[H_PIN_OWNER] = pinEx;
        writeU16(image, H_PIN_SEC, pinSec);
    }

    function beginSession(routineId as Number, seedRev as Number, uid as Number, startEpoch as Number) as Void {
        var session = buf;
        initEmpty();
        session[H_KIND] = SK_STRENGTH;
        session[H_ROUTINE] = routineId;
        session[H_PHASE] = PH_PREPARING;
        writeU16(session, H_SEEDREV, seedRev);
        writeU32(session, H_UID, uid);
        writeU32(session, H_START, startEpoch);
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
        var session = buf;
        if (s < 0) {
            s = session[H_NSLOTS];
            if (s >= MAX_SLOTS || ex < 0 || ex >= NO_IDX || rest5 < 0 || rest5 > 255 || minR > maxR) {
                return -1;
            }
            var slot = _so(s);
            writeU32(session, slot + SR_FIRST, session[H_NSETS] | (NO_IDX << 24));
            session[slot + SR_FLAGS] = BADGE_NEW;
            writeU16(session, slot + SR_BADGE, 0);
            session[ORDER_OFF + s] = s;
            session[H_NSLOTS] = s + 1;
        }
        var o = _so(s);
        session[o + SR_EX] = ex;
        session[o + SR_REST5] = rest5;
        writeU32(session, o + SR_MIN, (minR & 0xFFFF) | (maxR << 16));
        return s;
    }

    // Move each set and its previous-session weight and reps in lockstep.
    function _shiftSets(src as Number, dst as Number, cnt as Number) as Void {
        var session = buf;
        if (cnt == 0) { return; }
        Bytes.move(session, setOffset(src), setOffset(dst), cnt * SET_REC);
        Bytes.move(session, PREVKG_OFF + src * 2, PREVKG_OFF + dst * 2, cnt * 2);
        Bytes.move(session, PREVREPS_OFF + src * 2, PREVREPS_OFF + dst * 2, cnt * 2);
    }

    // 마지막 슬롯 끝에 세트 추가 (세션 구성 시). 실패 시 -1.
    (:testSupport)
    function appendSet(s as Number, kindV as Number, pkg as Number, preps as Number) as Number {
        return s != buf[H_NSLOTS] - 1 ? -1 : insertSet(s, buf[H_NSETS], kindV, pkg, preps);
    }

    // 슬롯 s 의 절대 위치 pos(first..first+n) 에 세트 삽입 + memmove + 인덱스 재매핑.
    // 거절 시 -1 이고 버퍼는 한 바이트도 바뀌지 않는다.
    function insertSet(s as Number, pos as Number, kindV as Number, pkg as Number, preps as Number) as Number {
        var n = buf[H_NSETS];
        if (s < 0 || s >= buf[H_NSLOTS] || n >= MAX_SETS
            || (kindV == KIND_MAIN && countMain(s, -1) >= MAX_MAIN_PER_SLOT)) {
            return -1;
        }
        if (pos < slotByte(s, SR_FIRST) || pos > slotEnd(s)) {
            return -1;
        }
        // 생존 세트 최대 UID + 1 (u8). 255 포화 시 미사용 최소 양수 — 세트 < 60 이므로 항상 존재.
        var uid = 0;
        for (var i = 0; i < n; i++) {
            var u = setByte(i, SE_UID);
            if (u > uid) {
                uid = u;
            }
        }
        if (uid < 255) {
            uid++;
        } else {
            uid = 1;
            for (var j = 0; j < n; j++) {
                if (setByte(j, SE_UID) == uid) {
                    uid++;
                    j = -1;   // 후보가 쓰이고 있으면 다음 후보로 처음부터 재검사
                }
            }
        }
        _shiftSets(pos, pos + 1, n - pos);
        _reindex(s, pos, 1);
        var o = setOffset(pos);
        writeU32(buf, o, s | ((kindV << SET_KIND_SHIFT & SET_KIND_MASK) << 8) | (uid << 24));
        var draft = (pkg & 0xFFFF) | (preps << 16);
        writeU32(buf, o + SE_PKG, draft);
        writeU32(buf, o + SE_VKG, draft);
        stSetPrevious(pos, KG_UNSET, PREV_NONE);
        return pos;
    }

    // insertSet 의 역연산: 미완료 세트 i 제거 + memmove + 인덱스 재매핑 (insert→remove 바이트 왕복 동일).
    // 거절 시 false 이고 버퍼는 바뀌지 않는다. curSet 이 i 였다면 호출자가 다시 지정한다.
    function removeSet(i as Number) as Boolean {
        var n = buf[H_NSETS];
        if (i < 0 || i >= n || stStatus(i) != ST_PENDING) {
            return false;
        }
        var s = setByte(i, SE_SLOT);
        var cnt = slotByte(s, SR_NSETS);
        if (cnt <= 1) { return false; }
        eraseUnrecorded(i, s);
        return true;
    }

    function eraseUnrecorded(i as Number, s as Number) as Void {
        var n = buf[H_NSETS];
        _shiftSets(i + 1, i, n - i - 1);
        Bytes.fill(buf, setOffset(n - 1), SET_REC, 0);
        stSetPrevious(n - 1, KG_UNSET, PREV_NONE);
        _reindex(s, i + 1, -1);
    }

    // Called only for an empty slot. References above it keep the same owner.
    function eraseSlot(s as Number) as Void {
        var session = buf;
        var n = session[H_NSLOTS] - 1;
        Bytes.move(session, _so(s + 1), _so(s), (n - s) * SLOT_REC);
        session[H_NSLOTS] = n;
        var k = 0;
        for (var j = 0; j <= n; j++) {
            var slot = session[ORDER_OFF + j];
            if (slot != s) { session[ORDER_OFF + k] = slot > s ? slot - 1 : slot; k++; }
        }
        if (s < n) {
            var end = setOffset(session[H_NSETS]);
            for (var at = setOffset(slotByte(s, SR_FIRST)); at < end; at += SET_REC) { session[at]--; }
        }
        _shiftSlot(H_CURSLOT, s);
        _shiftSlot(H_RESTOWNER, s);
        _shiftSlot(H_SWITCHED, s);
    }

    function _shiftSlot(field as Number, removed as Number) as Void {
        var s = buf[field];
        if (s != NO_IDX && s >= removed) { buf[field] = s == removed ? NO_IDX : s - 1; }
    }

    // insert(d=+1)/remove(d=-1) 공통: 세트 수·슬롯 세트 수·이후 슬롯 first·lastDone·curSet 중 ≥ th 를 d 만큼 이동.
    function _reindex(s as Number, th as Number, d as Number) as Void {
        var session = buf;
        session[H_NSETS] = session[H_NSETS] + d;
        var count = _so(s) + SR_NSETS;
        session[count] = session[count] + d;
        var ns = session[H_NSLOTS];
        // Earlier slots contain only sets below the shift boundary.
        for (var t = s; t < ns; t++) {
            var o = _so(t);
            if (t > s) {
                session[o + SR_FIRST] = session[o + SR_FIRST] + d;
            }
            var ld = session[o + SR_LASTDONE];
            if (ld != NO_IDX && ld >= th) {
                session[o + SR_LASTDONE] = ld + d;
            }
        }
        var cs = session[H_CURSET];
        if (cs != NO_IDX && cs >= th) {
            session[H_CURSET] = cs + d;
        }
    }

    // ---- 질의 --------------------------------------------------------------------------
    function firstPendingOf(s as Number) as Number {
        var f = slotByte(s, SR_FIRST);
        var e = f + slotByte(s, SR_NSETS);
        for (var i = f; i < e; i++) {
            if (stStatus(i) == ST_PENDING) {
                return i;
            }
        }
        return NO_IDX;
    }

    // 다음 수행 대상: 현재 슬롯의 첫 미완료, 없으면 slotOrder 순 첫 미완료 슬롯.
    function nextTarget() as Number {
        var session = buf;
        var ns = session[H_NSLOTS];
        var cs = session[H_CURSLOT];
        for (var k = -1; k < ns; k++) {
            var slot = k < 0 ? cs : session[ORDER_OFF + k];
            if (slot < ns) {
                var set = firstPendingOf(slot);
                if (set != NO_IDX) { return set; }
            }
        }
        return NO_IDX;
    }

    function setWithSeq(q as Number) as Number {
        var b = buf;
        var end = setOffset(b[H_NSETS]);
        for (var at = SET_OFF; at < end; at += SET_REC) {
            if (b[at + SE_SEQ] == q && (b[at + SE_FLAGS] & SET_ST_MASK) == ST_DONE) {
                return (at - SET_OFF) / SET_REC;
            }
        }
        return NO_IDX;
    }

    // 슬롯의 앵커 = seq 가 가장 큰 완료 본세트 (웜업·드롭 제외).
    function recomputeLastDone(s as Number) as Void {
        var f = slotByte(s, SR_FIRST);
        var e = f + slotByte(s, SR_NSETS);
        var best = NO_IDX;
        var bq = 0;
        for (var i = f; i < e; i++) {
            if (stStatus(i) == ST_DONE && isMain(i) && setByte(i, SE_SEQ) > bq) {
                bq = setByte(i, SE_SEQ);
                best = i;
            }
        }
        buf[_so(s) + SR_LASTDONE] = best;
    }

    // slot 을 curSlot 바로 앞으로 이동 (순열 보존).
    function moveBefore(slot as Number, before as Number) as Void {
        var session = buf;
        if (slot == before) { return; }
        var end = ORDER_OFF + session[H_NSLOTS] - 1;
        var from = -1;
        var to = end;
        for (var k = ORDER_OFF; k <= end; k++) {
            var v = session[k];
            if (v == slot) { from = k; }
            if (v == before) { to = k; }
        }
        if (from < 0) { return; }
        if (from < to) {
            // A missing target appends; a present target moves left by one after removal.
            if (session[to] == before) { to--; }
            Bytes.move(session, from + 1, from, to - from);
        } else {
            Bytes.move(session, to, to + 1, from - to);
        }
        session[to] = slot;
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
        var size = b.size();
        if (size != LEN && size != LEN_CRC) { return V_LEN; }
        var declared = readU16(b, H_LEN);
        if (declared != size && declared != LEN_CRC) { return V_LEN; }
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
        if (result != V_OK) {
            return result;
        }
        // ---- 경계 (docs/10 §1-3.1): 헤더·슬롯 순열·세트 레코드·앵커·커서 ----
        var catalog = Catalog;
        var k = b[H_KIND];
        if (k == SK_EMPTY) {
            var sec = readU16(b, H_PIN_SEC);
            return sec == 0 || (b[H_PIN_OWNER] != NO_IDX
                && ProfileStore.validPin(sec)) ? V_OK : V_BOUNDS;
        }
        var p = b[H_PHASE];
        if (k != SK_STRENGTH || p < PH_PREP || p > PH_FINISHING) {
            return V_BOUNDS;
        }
        var ns = b[H_NSLOTS];
        var n = b[H_NSETS];
        var flags = b[H_SFLAGS];
        var pin = b[H_PIN_OWNER];
        var pinSec = readU16(b, H_PIN_SEC);
        if (((flags & SFL_FINISHING) != 0) != (p == PH_FINISHING)
            || (pin != NO_IDX && !ProfileStore.validPin(pinSec))) {
            return V_BOUNDS;
        }
        if (ns < 1 || ns > MAX_SLOTS || n < 1 || n > MAX_SETS) {
            return V_BOUNDS;
        }
        var seen = 0;
        for (var j = 0; j < ns; j++) {
            var s = b[ORDER_OFF + j];
            if (s >= ns || (seen & (1 << s)) != 0) {
                return V_BOUNDS;
            }
            seen |= (1 << s);
        }
        var end = 0;
        var hs = b[H_SEQ];
        if (hs > n) { return V_BOUNDS; }
        var done = 0;
        var seenSets = new [40]b;  // sequence 0..60 (8B), set UID 0..255 (32B)
        for (var slot = 0; slot < ns; slot++) {
            var o = SLOT_OFF + slot * SLOT_REC;
            var first = b[o + SR_FIRST];
            var count = b[o + SR_NSETS];
            var ex = b[o + SR_EX];
            if (first != end || count == 0 || first + count > n || !catalog.exists(ex)) {
                return V_BOUNDS;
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
                    return V_BOUNDS;
                }
                if ((st == ST_DONE) != (q != 0) || q > hs || (q != 0 && Bytes.seenSet(seenSets, q))) {
                    return V_BOUNDS;
                }
                if (q != 0) { done++; }
                if ((f & SET_KIND_MASK) == 0) {
                    mains++;
                    if (q > highSeq) {
                        highSeq = q;
                        latest = i;
                    }
                }
            }
            if (b[o + SR_LASTDONE] != latest || mains > MAX_MAIN_PER_SLOT) { return V_BOUNDS; }
        }
        if (end != n || done != hs) { return V_BOUNDS; }
        var cs = b[H_CURSLOT];
        var ct = b[H_CURSET];
        if (cs >= ns || (p < PH_ALL_DONE
            ? ct >= n || b[SET_OFF + ct * SET_REC + SE_SLOT] != cs
                || (b[SET_OFF + ct * SET_REC + SE_FLAGS] & SET_ST_MASK) != ST_PENDING
            : ct != NO_IDX)) {
            return V_BOUNDS;
        }
        var owner = b[H_RESTOWNER];
        if (owner >= ns && (owner != NO_IDX || (p >= PH_REST_RUNNING && p <= PH_REST_OVERTIME_SLEEP))) {
            return V_BOUNDS;
        }
        if (ct < n) {
            var timedPhase = p >= PH_TIMED_PREP && p <= PH_TIMED_DONE;
            if (p <= PH_TIMED_DONE && timedPhase != catalog.isTimed(b[SLOT_OFF + cs * SLOT_REC])) {
                return V_BOUNDS;
            }
        }
        var sw = b[H_SWITCHED];
        return readU16(b, H_DUESUB) < 1000 && (sw == NO_IDX || sw < ns)
            && (pin == NO_IDX || ((flags & SFL_PIN_BY_EX) != 0 ? catalog.exists(pin) : pin < ns)) ? V_OK : V_BOUNDS;
    }

    // 검증된 후보(두 형식)의 본문을 활성 버퍼로 채택 (사본 복사, 참조 공유 금지). 태그는 다음 봉인이 쓴다.
    function adopt(b as ByteArray) as Void {
        var session = buf;
        Bytes.copy(b, 0, session, 0, LEN_CRC);
        if (session[H_KIND] == SK_EMPTY) {
            initEmpty();
        } else if (session[H_PIN_OWNER] != NO_IDX && !hasSflag(SFL_PIN_BY_EX)) {
            session[H_PIN_OWNER] = slotByte(session[H_PIN_OWNER], SR_EX);
            setSflag(SFL_PIN_BY_EX, true);
        }
    }
}
