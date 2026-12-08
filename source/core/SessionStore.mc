// core/SessionStore.mc — 단일 세션 버퍼 (docs/10 §3.1, docs/11 P0 세트별 직전 쌍, docs/12 §3).
// 본문 1,232B = 64B 헤더 + slotOrder[16] + Slot[16×12B] + Set[60×12B] + SetPrevKg[60×2B] + SetPrevReps[60×2B].
// schema 3 = 본문 + 8B 태그(SHA-256 앞 8B, H_CRC=0·태그 0 으로 정규화한 1,240B 전체의 해시) — 버퍼를 그대로 저장.
// schema 2 = 본문 1,232B + CRC-16 (해시 훅이 없을 때의 폴백·구 레코드 읽기).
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
    // 앱 경계(Persistence)가 등록하는 (ByteArray) → digest 훅. null 이면 schema 2 CRC-16.
    var hasher as Method? = null;

    // ---- 헤더 접근 ---------------------------------------------------------------------
    function h8(o as Number) as Number {
        return buf[o] & 0xFF;
    }

    function h16(o as Number) as Number {
        return Bytes.u16(buf, o);
    }

    function h32(o as Number) as Number {
        return Bytes.u32(buf, o);
    }

    function p8(o as Number, v as Number) as Void {
        buf[o] = v & 0xFF;
    }

    function p16(o as Number, v as Number) as Void {
        Bytes.put16(buf, o, v);
    }

    function p32(o as Number, v as Number) as Void {
        Bytes.put32(buf, o, v);
    }

    function kind() as Number {
        return buf[H_KIND] & 0xFF;
    }

    function phase() as Number {
        return buf[H_PHASE] & 0xFF;
    }

    function setPhase(p as Number) as Void {
        buf[H_PHASE] = p;
    }

    function gen() as Number {
        return Bytes.u32(buf, H_GEN);
    }

    function nSlots() as Number {
        return buf[H_NSLOTS] & 0xFF;
    }

    function nSets() as Number {
        return buf[H_NSETS] & 0xFF;
    }

    function curSlot() as Number {
        return buf[H_CURSLOT] & 0xFF;
    }

    function curSet() as Number {
        return buf[H_CURSET] & 0xFF;
    }

    function seq() as Number {
        return buf[H_SEQ] & 0xFF;
    }

    function restOwner() as Number {
        return buf[H_RESTOWNER] & 0xFF;
    }

    function setSflag(f as Number, on as Boolean) as Void {
        var v = buf[H_SFLAGS] & 0xFF;
        buf[H_SFLAGS] = on ? (v | f) : (v & ~f);
    }

    function hasSflag(f as Number) as Boolean {
        return (buf[H_SFLAGS] & f) != 0;
    }

    function orderAt(k as Number) as Number {
        return buf[ORDER_OFF + k] & 0xFF;
    }

    // ---- Slot 접근 ---------------------------------------------------------------------
    function _so(s as Number) as Number {
        return SLOT_OFF + s * SLOT_REC;
    }

    function slEx(s as Number) as Number {
        return buf[_so(s) + SR_EX] & 0xFF;
    }

    function slFirst(s as Number) as Number {
        return buf[_so(s) + SR_FIRST] & 0xFF;
    }

    function slN(s as Number) as Number {
        return buf[_so(s) + SR_NSETS] & 0xFF;
    }

    function slRestSec(s as Number) as Number {
        return (buf[_so(s) + SR_REST5] & 0xFF) * 5;
    }

    function slSetRest5(s as Number, r5 as Number) as Void {
        buf[_so(s) + SR_REST5] = MathUtil.iClamp(r5, 0, 255);
    }

    function slLastDone(s as Number) as Number {
        return buf[_so(s) + SR_LASTDONE] & 0xFF;
    }

    function slMin(s as Number) as Number {
        return Bytes.u16(buf, _so(s) + SR_MIN);
    }

    function slMax(s as Number) as Number {
        return Bytes.u16(buf, _so(s) + SR_MAX);
    }

    function stPrevKg(i as Number) as Number {
        return Bytes.u16(buf, PREVKG_OFF + i * 2);
    }

    function stSetPrevKg(i as Number, kg as Number) as Void {
        Bytes.put16(buf, PREVKG_OFF + i * 2, kg);
    }

    function stPrevReps(i as Number) as Number {
        return Bytes.u16(buf, PREVREPS_OFF + i * 2);
    }

    function stSetPrevReps(i as Number, v as Number) as Void {
        Bytes.put16(buf, PREVREPS_OFF + i * 2, v);
    }

    // ---- Set 접근 ----------------------------------------------------------------------
    function _eo(i as Number) as Number {
        return SET_OFF + i * SET_REC;
    }

    function stSlot(i as Number) as Number {
        return buf[_eo(i) + SE_SLOT] & 0xFF;
    }

    function stFlags(i as Number) as Number {
        return buf[_eo(i) + SE_FLAGS] & 0xFF;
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
        return buf[_eo(i) + SE_SEQ] & 0xFF;
    }

    function stSetSeq(i as Number, q as Number) as Void {
        buf[_eo(i) + SE_SEQ] = q;
    }

    function stUid(i as Number) as Number {
        return buf[_eo(i) + SE_UID] & 0xFF;
    }

    function stPKg(i as Number) as Number {
        return Bytes.u16(buf, _eo(i) + SE_PKG);
    }

    function stPReps(i as Number) as Number {
        return Bytes.u16(buf, _eo(i) + SE_PREPS);
    }

    function stVKg(i as Number) as Number {
        return Bytes.u16(buf, _eo(i) + SE_VKG);
    }

    function stVReps(i as Number) as Number {
        return Bytes.u16(buf, _eo(i) + SE_VREPS);
    }

    function stSetVal(i as Number, kg as Number, reps as Number) as Void {
        var o = _eo(i);
        Bytes.put16(buf, o + SE_VKG, kg);
        Bytes.put16(buf, o + SE_VREPS, reps);
    }

    function stSetVKg(i as Number, kg as Number) as Void {
        Bytes.put16(buf, _eo(i) + SE_VKG, kg);
    }

    function stSetVReps(i as Number, r as Number) as Void {
        Bytes.put16(buf, _eo(i) + SE_VREPS, r);
    }

    function isMain(i as Number) as Boolean {
        return (buf[_eo(i) + SE_FLAGS] & SET_KIND_MASK) == 0;
    }

    function mainCount(s as Number) as Number {
        var f = slFirst(s);
        var e = f + slN(s);
        var n = 0;
        for (var k = f; k < e; k++) {
            if (isMain(k)) {
                n++;
            }
        }
        return n;
    }

    function countStatus(st as Number) as Number {
        var n = nSets();
        var c = 0;
        for (var i = 0; i < n; i++) {
            if (stStatus(i) == st) {
                c++;
            }
        }
        return c;
    }

    // ---- 초기화 · 구성 (Warm) ---------------------------------------------------------
    // EMPTY 버퍼로 초기화. gen·sessionUid 는 보존해 다음 저장이 더 높은 gen 으로 덮도록 한다.
    function initEmpty() as Void {
        var g = gen();
        var uid = Bytes.u32(buf, H_UID);
        var routine = (buf[H_MAGIC0] == MAGIC0 && kind() == SK_EMPTY) ? h8(H_ROUTINE) : NO_IDX;
        Bytes.fill(buf, 0, PREVKG_OFF, 0);
        Bytes.fill(buf, PREVKG_OFF, LEN - PREVKG_OFF, 0xFF);
        buf[H_MAGIC0] = MAGIC0;
        buf[H_MAGIC1] = MAGIC1;
        buf[H_SCHEMA] = SCHEMA;
        buf[H_KIND] = SK_EMPTY;
        Bytes.put16(buf, H_LEN, LEN);
        Bytes.put32(buf, H_GEN, g);
        Bytes.put32(buf, H_UID, uid);
        buf[H_ROUTINE] = routine;
        buf[H_CURSLOT] = NO_IDX;
        buf[H_CURSET] = NO_IDX;
        buf[H_RESTOWNER] = NO_IDX;
        buf[H_SWITCHED] = NO_IDX;
        buf[H_PIN_SLOT] = NO_IDX;
    }

    function beginSession(routineId as Number, seedRev as Number, uid as Number, startEpoch as Number) as Void {
        initEmpty();
        buf[H_KIND] = SK_STRENGTH;
        buf[H_ROUTINE] = routineId;
        buf[H_PHASE] = PH_PREPARING;
        Bytes.put16(buf, H_SEEDREV, seedRev);
        Bytes.put32(buf, H_UID, uid);
        Bytes.put32(buf, H_START, startEpoch);
    }

    // 다음 슬롯 추가. 실패 시 -1 (버퍼 무변경).
    function addSlot(ex as Number, minR as Number, maxR as Number, rest5 as Number, flags as Number, badge as Number) as Number {
        var s = nSlots();
        if (s >= MAX_SLOTS || ex < 0 || ex >= NO_IDX || rest5 < 0 || rest5 > 255 || minR > maxR) {
            return -1;
        }
        var o = _so(s);
        buf[o + SR_EX] = ex;
        buf[o + SR_FLAGS] = flags;
        buf[o + SR_FIRST] = nSets();
        buf[o + SR_NSETS] = 0;
        buf[o + SR_REST5] = rest5;
        buf[o + SR_LASTDONE] = NO_IDX;
        Bytes.put16(buf, o + SR_MIN, minR);
        Bytes.put16(buf, o + SR_MAX, maxR);
        Bytes.put16(buf, o + SR_BADGE, badge);
        buf[ORDER_OFF + s] = s;
        buf[H_NSLOTS] = s + 1;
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

    // SetPrevKg·SetPrevReps 를 세트 이동과 함께 옮긴다 (src → dst, cnt 세트).
    function _movePrev(src as Number, dst as Number, cnt as Number) as Void {
        Bytes.move(buf, PREVKG_OFF + src * 2, PREVKG_OFF + dst * 2, cnt * 2);
        Bytes.move(buf, PREVREPS_OFF + src * 2, PREVREPS_OFF + dst * 2, cnt * 2);
    }

    function _clearPrev(i as Number) as Void {
        Bytes.put16(buf, PREVKG_OFF + i * 2, KG_UNSET);
        Bytes.put16(buf, PREVREPS_OFF + i * 2, PREV_NONE);
    }

    function _writeSet(i as Number, s as Number, kindV as Number, pkg as Number, preps as Number, uid as Number) as Void {
        var o = _eo(i);
        buf[o + SE_SLOT] = s;
        buf[o + SE_FLAGS] = (kindV << SET_KIND_SHIFT) & SET_KIND_MASK;
        buf[o + SE_SEQ] = 0;
        buf[o + SE_UID] = uid;
        Bytes.put16(buf, o + SE_PKG, pkg);
        Bytes.put16(buf, o + SE_PREPS, preps);
        Bytes.put16(buf, o + SE_VKG, pkg);
        Bytes.put16(buf, o + SE_VREPS, preps);
        _clearPrev(i);
    }

    // 마지막 슬롯 끝에 세트 추가 (세션 구성 시). 실패 시 -1.
    function appendSet(s as Number, kindV as Number, pkg as Number, preps as Number) as Number {
        var n = nSets();
        if (n >= MAX_SETS || s < 0 || s != nSlots() - 1
            || (kindV == KIND_MAIN && mainCount(s) >= MAX_MAIN_PER_SLOT)) {
            return -1;
        }
        _writeSet(n, s, kindV, pkg, preps, _nextUid());
        buf[_so(s) + SR_NSETS] = slN(s) + 1;
        buf[H_NSETS] = n + 1;
        return n;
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
        Bytes.move(buf, _eo(pos), _eo(pos + 1), (n - pos) * SET_REC);
        _movePrev(pos, pos + 1, n - pos);
        _writeSet(pos, s, kindV, pkg, preps, uid);
        _reindex(s, pos, 1);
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
        if (cnt <= 1) {
            return false;
        }
        Bytes.move(buf, _eo(i + 1), _eo(i), (n - i - 1) * SET_REC);
        Bytes.fill(buf, _eo(n - 1), SET_REC, 0);
        _movePrev(i + 1, i, n - i - 1);
        _clearPrev(n - 1);
        _reindex(s, i + 1, -1);
        return true;
    }

    // insert(d=+1)/remove(d=-1) 공통: 세트 수·슬롯 세트 수·이후 슬롯 first·lastDone·curSet 중 ≥ th 를 d 만큼 이동.
    function _reindex(s as Number, th as Number, d as Number) as Void {
        buf[H_NSETS] = nSets() + d;
        buf[_so(s) + SR_NSETS] = slN(s) + d;
        var ns = nSlots();
        for (var t = 0; t < ns; t++) {
            var o = _so(t);
            if (t > s) {
                buf[o + SR_FIRST] = (buf[o + SR_FIRST] & 0xFF) + d;
            }
            var ld = buf[o + SR_LASTDONE] & 0xFF;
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
        var cs = curSlot();
        if (cs != NO_IDX && cs < nSlots()) {
            var i = firstPendingOf(cs);
            if (i != NO_IDX) {
                return i;
            }
        }
        var ns = nSlots();
        for (var k = 0; k < ns; k++) {
            var j = firstPendingOf(orderAt(k));
            if (j != NO_IDX) {
                return j;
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
        var ns = nSlots();
        var from = -1;
        for (var k = 0; k < ns; k++) {
            if (orderAt(k) == slot) {
                from = k;
            }
        }
        if (from < 0) {
            return;
        }
        for (var k2 = from; k2 < ns - 1; k2++) {
            buf[ORDER_OFF + k2] = buf[ORDER_OFF + k2 + 1];
        }
        var to = ns - 1;
        for (var k3 = 0; k3 < ns - 1; k3++) {
            if (orderAt(k3) == before) {
                to = k3;
                break;
            }
        }
        for (var k4 = ns - 1; k4 > to; k4--) {
            buf[ORDER_OFF + k4] = buf[ORDER_OFF + k4 - 1];
        }
        buf[ORDER_OFF + to] = slot;
    }

    // ---- 봉인 · 검증 (Cold) -----------------------------------------------------------
    // schema 2 CRC-16: 본문 [0, 1232) 에서 CRC 칸 제외.
    function crcOf(b as ByteArray) as Number {
        return Bytes.crc16(b, 0, LEN_CRC, H_CRC, 2);
    }

    // 태그 칸을 0 으로 정규화한 b 전체를 그 자리에서 해시한다 (slice·복사 0회).
    function _digest(b as ByteArray, h as Method) as ByteArray {
        Bytes.put32(b, TAG_OFF, 0);
        Bytes.put32(b, TAG_OFF + 4, 0);
        return h.invoke(b) as ByteArray;
    }

    // LEN 바이트 이미지를 활성 형식으로 봉인하고 저장할 값을 돌려준다.
    // 해시 훅이 있으면 b 자신(schema 3), 없으면 schema 2 본문 1,232B.
    function sealImage(b as ByteArray) as ByteArray {
        var h = hasher;
        if (h == null) {
            b[H_SCHEMA] = SCHEMA_CRC;
            Bytes.put16(b, H_LEN, LEN_CRC);
            Bytes.put16(b, H_CRC, crcOf(b));
            return b.slice(0, LEN_CRC);
        }
        b[H_SCHEMA] = SCHEMA;
        Bytes.put16(b, H_LEN, LEN);
        Bytes.put16(b, H_CRC, 0);
        Bytes.copy(_digest(b, h), 0, b, TAG_OFF, 8);
        return b;
    }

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
        if ((n != LEN && n != LEN_CRC) || (Bytes.u16(b, H_LEN) != n && Bytes.u16(b, H_LEN) != LEN_CRC)) {
            return V_LEN;
        }
        if ((b[H_MAGIC0] & 0xFF) != MAGIC0 || (b[H_MAGIC1] & 0xFF) != MAGIC1) {
            return V_MAGIC;
        }
        var sc = b[H_SCHEMA] & 0xFF;
        if (sc > SCHEMA) {
            return V_FUTURE;
        }
        if (sc == SCHEMA && Bytes.u16(b, H_LEN) == LEN) {
            var h = hasher;
            if (h == null) {
                return V_NOHASH;
            }
            // 태그 8B 를 로컬에 보관 → 0 정규화 후 해시 → 원복 (호출자 배열 불변).
            var lo = Bytes.u32(b, TAG_OFF);
            var hi = Bytes.u32(b, TAG_OFF + 4);
            var d = _digest(b, h);
            Bytes.put32(b, TAG_OFF, lo);
            Bytes.put32(b, TAG_OFF + 4, hi);
            if (Bytes.u32(d, 0) != lo || Bytes.u32(d, 4) != hi) {
                return V_CRC;
            }
        } else if (sc != SCHEMA_CRC || Bytes.u16(b, H_LEN) != LEN_CRC || crcOf(b) != Bytes.u16(b, H_CRC)) {
            return V_CRC;
        }
        if ((Bytes.u32(b, H_GEN) & 1) != parity) {
            return V_PARITY;
        }
        return _bounds(b) ? V_OK : V_BOUNDS;
    }

    function _bounds(b as ByteArray) as Boolean {
        var k = b[H_KIND] & 0xFF;
        if (k == SK_EMPTY) {
            return true;
        }
        var p = b[H_PHASE] & 0xFF;
        if (k != SK_STRENGTH || p < PH_PREP || p > PH_FINISHING) {
            return false;
        }
        var ns = b[H_NSLOTS] & 0xFF;
        var n = b[H_NSETS] & 0xFF;
        var flags = Bytes.u8(b, H_SFLAGS);
        var pin = Bytes.u8(b, H_PIN_SLOT);
        var pinSec = Bytes.u16(b, H_PIN_SEC);
        if (((flags & SFL_FINISHING) != 0) != (p == PH_FINISHING)
            || (pin != NO_IDX && (pinSec < PIN_MIN_SEC || pinSec > PIN_MAX_SEC || pinSec % PIN_STEP_SEC != 0))) {
            return false;
        }
        if (ns < 1 || ns > MAX_SLOTS || n < 1 || n > MAX_SETS) {
            return false;
        }
        var seen = 0;
        for (var j = 0; j < ns; j++) {
            var s = b[ORDER_OFF + j] & 0xFF;
            if (s >= ns || (seen & (1 << s)) != 0) {
                return false;
            }
            seen |= (1 << s);
        }
        var expect = 0;
        for (var s2 = 0; s2 < ns; s2++) {
            var o = SLOT_OFF + s2 * SLOT_REC;
            var f = b[o + SR_FIRST] & 0xFF;
            var c = b[o + SR_NSETS] & 0xFF;
            var ld = b[o + SR_LASTDONE] & 0xFF;
            if (f != expect || c < 1 || f + c > n || !Catalog.exists(b[o + SR_EX] & 0xFF)) {
                return false;
            }
            if (ld != NO_IDX && (ld < f || ld >= f + c)) {
                return false;
            }
            var latest = NO_IDX;
            var highSeq = 0;
            var mains = 0;
            var ex = Bytes.u8(b, o + SR_EX);
            var timed = Catalog.isTimed(ex);
            for (var i = f; i < f + c; i++) {
                var eo = SET_OFF + i * SET_REC;
                var setFlags = Bytes.u8(b, eo + SE_FLAGS);
                var pv = Bytes.u16(b, eo + SE_PREPS);
                var av = Bytes.u16(b, eo + SE_VREPS);
                var hv = Bytes.u16(b, PREVREPS_OFF + i * 2);
                var hk = Bytes.u16(b, PREVKG_OFF + i * 2);
                if (Bytes.u8(b, eo + SE_SLOT) != s2
                    || (timed ? pv < SEC_MIN || pv > SEC_MAX || av > SEC_MAX : pv > REPS_MAX || av > REPS_MAX)
                    || (hv != PREV_NONE && hv > (timed ? SEC_MAX : REPS_MAX))
                    || (hk != KG_UNSET && hk > Catalog.maxKg(ex))) {
                    return false;
                }
                if ((setFlags & SET_KIND_MASK) == 0) {
                    mains++;
                    var q = Bytes.u8(b, eo + SE_SEQ);
                    if ((setFlags & SET_ST_MASK) == ST_DONE && q > highSeq) {
                        highSeq = q;
                        latest = i;
                    }
                }
            }
            if (ld != latest || mains > MAX_MAIN_PER_SLOT) {
                return false;
            }
            expect = f + c;
        }
        if (expect != n) {
            return false;
        }
        var hs = b[H_SEQ] & 0xFF;
        var seqSeen = new [MAX_SETS + 1]b;
        var uidSeen = new [256]b;
        var done = 0;
        for (var i2 = 0; i2 < n; i2++) {
            var eo = SET_OFF + i2 * SET_REC;
            var fl = b[eo + SE_FLAGS] & 0xFF;
            var st = fl & SET_ST_MASK;
            var q = b[eo + SE_SEQ] & 0xFF;
            var uid = Bytes.u8(b, eo + SE_UID);
            if (uid == 0 || uidSeen[uid] != 0) {
                return false;
            }
            uidSeen[uid] = 1;
            if (st > ST_SKIPPED || ((fl & SET_KIND_MASK) >> SET_KIND_SHIFT) > KIND_DROP) {
                return false;
            }
            if (st == ST_DONE) {
                if (q < 1 || q > hs || q > MAX_SETS || seqSeen[q] != 0) {
                    return false;
                }
                seqSeen[q] = 1;
                done++;
            } else if (q != 0) {
                return false;
            }
        }
        if (done != hs) {
            return false;
        }
        var cs = b[H_CURSLOT] & 0xFF;
        var ct = b[H_CURSET] & 0xFF;
        if (cs >= ns || (p < PH_ALL_DONE
            ? ct >= n || (b[SET_OFF + ct * SET_REC + SE_SLOT] & 0xFF) != cs
                || (b[SET_OFF + ct * SET_REC + SE_FLAGS] & SET_ST_MASK) != ST_PENDING
            : ct != NO_IDX)) {
            return false;
        }
        var owner = Bytes.u8(b, H_RESTOWNER);
        if ((p >= PH_REST_RUNNING && p <= PH_REST_OVERTIME_SLEEP) && owner >= ns) {
            return false;
        }
        if (ct < n) {
            var timedPhase = p >= PH_TIMED_PREP && p <= PH_TIMED_DONE;
            if (p <= PH_TIMED_DONE && timedPhase != Catalog.isTimed(Bytes.u8(b, SLOT_OFF + cs * SLOT_REC))) {
                return false;
            }
        }
        return Bytes.u16(b, H_DUESUB) < 1000
            && _idxOk(owner, ns) && _idxOk(b[H_SWITCHED] & 0xFF, ns)
            && _idxOk(b[H_PIN_SLOT] & 0xFF, ns);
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
