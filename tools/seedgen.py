#!/usr/bin/env python3
"""FITLOG Solo v2 시드 파이프라인 (docs/08 §6-3, docs/10 §2.1).

  python3 tools/seedgen.py migrate-v1   data/seed-readable.json → data/seed-v2.json (1회성, 결정적)
  python3 tools/seedgen.py [--write]    data/seed-v2.json 검증 → 생성물 기록
  python3 tools/seedgen.py --check      메모리에서 재생성해 커밋된 생성물과 1바이트라도 다르면 실패

생성물(결정적, 커밋 대상):
  data/exid.lock.json         legacyId → exId 영구 잠금 (재할당·재사용 금지)
  resources/seed/seed.xml     <jsonData> Base64 블롭(catBin/wtBin/rtBin/histBin) + 이름 배열 + 홈 미리보기(rtPreview)
  source/seed/SeedMeta.mc     SEED_REV 등 상수

원칙: data/seed-readable.json 은 수정하지 않는다. 모호한 항목(매달리기 동명 2종, 어시스트 풀업 중량 의미,
시티드로우 12~12)은 값 변형 없이 보존하고 notes 로만 표시한다. 가중 기구의 0.0kg 시작값만 null(KG_UNSET)로
정제한다(맨몸·시간 종목의 0은 실제 0).
"""
import base64
import json
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
V1 = ROOT / "data" / "seed-readable.json"
V2 = ROOT / "data" / "seed-v2.json"
LOCK = ROOT / "data" / "exid.lock.json"
SEED_XML = ROOT / "resources" / "seed" / "seed.xml"
SEED_META = ROOT / "source" / "seed" / "SeedMeta.mc"

# ---- 바이너리 계약 (source/core/*.mc 와 1:1) -------------------------------------------
CAT_SCHEMA = 1
CAT_REC = 20
RT_SCHEMA = 1
RT_ITEM = 9
HIST_SCHEMA = 1
L2_SCHEMA = 1
L2_REC_HDR = 15
L2_SET = 7
KG_UNSET = 0xFFFF

EQUIP = {"barbell": 0, "pin": 1, "dumbbell": 2, "assisted": 3, "bodyweight": 4, "timed": 5, "plate_heavy": 6}
# 기구 프리셋(코드 상수 Catalog.mc 와 동일해야 함): step·격자 바닥(kg×10)
PRESET_STEP_X10 = {"barbell": 25, "pin": 10, "dumbbell": 10, "assisted": 25, "bodyweight": 25, "timed": 0,
                   "plate_heavy": 25}
PRESET_MIN_X10 = {"barbell": 200, "dumbbell": 10}
MUSCLES = ["가슴", "등", "하체", "어깨", "팔", "코어"]
STATUS = {"completed": 1, "skipped": 2}
CFG_UNIT_SEC = 0x01
CFG_ASSISTED = 0x02
CFG_SEED = 0x04

# ---- migrate-v1 큐레이션 표 (v0.1 index 기준; 값 자체는 변형하지 않는 메타데이터) ------------
CURATION = {
    0: ("dumbbell", "등", [19, 12]),
    1: ("bodyweight", "등", []),
    2: ("timed", "등", []),
    3: ("dumbbell", "팔", [9]),
    4: ("barbell", "가슴", [21, 13]),
    5: ("pin", "등", [18, 12, 19]),
    6: ("plate_heavy", "하체", [14, 7]),
    7: ("dumbbell", "하체", [6, 14]),
    8: ("pin", "어깨", [17]),
    9: ("pin", "팔", [3]),
    10: ("pin", "팔", []),
    11: ("timed", "코어", []),
    12: ("pin", "등", [19, 0, 5]),
    13: ("pin", "가슴", [4, 21]),
    14: ("plate_heavy", "하체", [6, 7]),
    15: ("pin", "하체", []),
    16: ("barbell", "어깨", [17]),
    17: ("dumbbell", "어깨", [8, 16]),
    18: ("assisted", "등", [5, 12]),
    19: ("barbell", "등", [0, 12]),
    20: ("barbell", "하체", []),
    21: ("barbell", "가슴", [4, 13]),
}
NOTES = {
    1: ["v0.1 동명 종목 2개 중 '회' 단위(카탈로그 전용). 임의 병합·개명 없이 원형 보존 — 사용자 확인 필요"],
    2: ["v0.1 동명 종목 2개 중 '초' 단위. 루틴별 범위(1~40 / 30~60) 원형 보존 — 사용자 확인 필요"],
    5: ["격자 밖 기록 41.3kg 원형 보존 (WeightModel 격자 밖 처리, 앵커 직접 상속)"],
    12: ["'가슴 + 등 B' 루틴의 minReps=maxReps=12 퇴화 범위 원형 보존 — 사용자 확인 필요"],
    18: ["보조 중량 의미(보조량 vs 카운터웨이트) 미확정: 최근 54kg(전부 생략)·이전 9/7kg 기록 원형 보존 — 사용자 확인 필요"],
}


def fail(msg):
    raise SystemExit(f"seedgen: ERROR: {msg}")


def kg_x10(v):
    if v is None:
        return KG_UNSET
    x = round(float(v) * 10)
    if abs(x - float(v) * 10) > 1e-6 or x < 0 or x >= KG_UNSET:
        fail(f"중량 {v} 은 kg×10 정수(0..6553.4)로 표현할 수 없음")
    return x


# ======================================================================================
# migrate-v1
# ======================================================================================
def migrate_v1():
    src = json.loads(V1.read_text(encoding="utf-8"))
    exs = src["exercises"]
    if len(exs) != 22:
        fail("v1 시드 종목 수가 22가 아님")
    # 종목 기본값: 루틴 첫 등장 → 카탈로그 전용 계획 순
    defaults = {}
    for r in src["routines"]:
        for it in r["items"]:
            defaults.setdefault(it["exerciseIndex"], it)
    for it in src["catalogOnlyPlans"]:
        defaults.setdefault(it["exerciseIndex"], it)

    out_ex = []
    for e in exs:
        idx = e["index"]
        equip, muscle, swaps = CURATION[idx]
        unit = "sec" if e["unit"] == "초" else "reps"
        if (equip == "timed") != (unit == "sec"):
            fail(f"종목 {idx} 단위/기구 불일치")
        d = defaults[idx]
        step = None
        if equip != "timed":
            sk = kg_x10(d["stepKg"])
            if sk != PRESET_STEP_X10[equip]:
                step = d["stepKg"]
        notes = list(NOTES.get(idx, []))
        met = e["met"] if e["met"] and e["met"] > 0 else None
        if met is None:
            notes.append("MET 미상(원본 0.0) — 임의 기본값을 채우지 않음")
        out_ex.append({
            "exId": idx,
            "name": e["name"],
            "equipment": equip,
            "muscle": muscle,
            "unit": unit,
            "assisted": bool(e["assisted"]),
            "stepKg": step,
            "minKg": None,
            "maxKg": None,
            "weightTable": None,
            "met": met,
            "defaults": {"minReps": d["minReps"], "maxReps": d["maxReps"], "restSec": d["restSeconds"]},
            "swaps": swaps,
            "legacyIds": [e["id"]],
            "notes": notes,
        })

    out_rt = []
    for r in src["routines"]:
        items = []
        for it in r["items"]:
            ex = out_ex[it["exerciseIndex"]]
            w = it["defaultWeightKg"]
            if ex["equipment"] in ("timed", "bodyweight"):
                start = 0.0 if not w else w
            else:
                start = None if (w is None or float(w) == 0.0) else w  # 가중 기구 0.0 = 미설정
            items.append({
                "exId": it["exerciseIndex"],
                "sets": it["mainSets"],
                "minReps": it["minReps"],
                "maxReps": it["maxReps"],
                "restSec": it["restSeconds"],
                "startKg": start,
            })
        out_rt.append({"routineId": r["index"], "legacyId": r["id"], "name": r["name"], "items": items})

    hist = {}
    for e in exs:
        recs = []
        for s in e["recentSessions"]:
            sid = s["sessionId"]
            sets = []
            for st in s["sets"]:
                if st["isWarmup"]:
                    continue
                tr = st.get("targetReps")
                sets.append({
                    "kg": st["weightKg"],
                    "reps": st["reps"],
                    "planReps": tr if tr is not None else st["reps"],
                    "status": st["status"],
                })
            first = s["sets"][0]
            recs.append({
                "sessionId": 3 + sid,  # -1 → 2(최신), -2 → 1 (합성 UID, 시드 표식으로 실세션과 구분)
                "seed": True,
                "unit": "sec" if s["unit"] == "초" else "reps",
                "assisted": bool(s["assisted"]),
                "plannedMain": first["plannedMainSets"],
                "minReps": first["minReps"],
                "maxReps": first["maxReps"],
                "restSec": first["restSeconds"],
                "stepKg": first["stepKg"],
                "sets": sets,
            })
        if recs:
            recs.sort(key=lambda r: -r["sessionId"])
            hist[str(e["index"])] = recs

    v2 = {
        "schemaVersion": 2,
        "seedRev": 1,
        "source": {"from": "data/seed-readable.json", "revision": src["meta"]["revision"]},
        "bodyKg": src["meta"]["bodyKg"],
        "muscleGroups": MUSCLES,
        "equipmentPresets": {k: {"stepKg": v / 10} for k, v in PRESET_STEP_X10.items() if k != "timed"},
        "weightTables": {},
        "exercises": out_ex,
        "routines": out_rt,
        "history": hist,
    }
    V2.write_text(json.dumps(v2, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"seedgen: wrote {V2.relative_to(ROOT)}")


# ======================================================================================
# 검증
# ======================================================================================
def validate(v2, lock):
    if v2.get("schemaVersion") != 2:
        fail("schemaVersion != 2")
    rev = v2["seedRev"]
    if not (1 <= rev <= 0xFFFF):
        fail("seedRev 범위")
    muscles = v2["muscleGroups"]
    if muscles != MUSCLES:
        fail("muscleGroups 는 고정 6종이어야 함")
    tables = v2.get("weightTables", {})
    if len(tables) > 8:
        fail("무게표는 최대 8개")
    tnames = sorted(tables)
    for t in tnames:
        vals = [kg_x10(x) for x in tables[t]]
        if not vals:
            fail(f"무게표 {t} 가 비어 있음")
        if len(vals) > 32:
            fail(f"무게표 {t} 항목 > 32")
        if any(b <= a for a, b in zip(vals, vals[1:])):
            fail(f"무게표 {t} 는 엄격한 오름차순이어야 함")
    exs = v2["exercises"]
    if len(exs) > 60:
        fail("종목 > 60")
    ids = set()
    by_id = {}
    per_group = {}
    for e in exs:
        i = e["exId"]
        if not isinstance(i, int) or not (0 <= i <= 254):
            fail(f"exId {i} 범위(0..254, 255 예약)")
        if i in ids:
            fail(f"exId {i} 중복")
        ids.add(i)
        by_id[i] = e
        if e["equipment"] not in EQUIP:
            fail(f"종목 {i} 기구 {e['equipment']}")
        if e["muscle"] not in muscles:
            fail(f"종목 {i} 근육군")
        per_group[e["muscle"]] = per_group.get(e["muscle"], 0) + 1
        if len(e["name"].encode("utf-8")) > 48 or not e["name"]:
            fail(f"종목 {i} 이름 길이")
        timed = e["equipment"] == "timed"
        if timed != (e["unit"] == "sec"):
            fail(f"종목 {i}: timed ⇔ 단위 초")
        if timed and (e["stepKg"] is not None or e["weightTable"] is not None or e["minKg"] is not None or e["maxKg"] is not None):
            fail(f"종목 {i}: 시간 종목은 무게·step 없음")
        if e["stepKg"] is not None:
            s = kg_x10(e["stepKg"])
            if not (1 <= s <= 255):
                fail(f"종목 {i}: stepX10 1..255")
        if e["weightTable"] is not None and e["weightTable"] not in tables:
            fail(f"종목 {i}: 무게표 {e['weightTable']} 없음")
        for k in ("minKg", "maxKg"):
            if e[k] is not None:
                kg_x10(e[k])
        d = e["defaults"]
        check_range(i, e["unit"], d["minReps"], d["maxReps"])
        check_rest(i, d["restSec"])
        if e["met"] is not None and not (0 < e["met"] <= 25.5):
            fail(f"종목 {i}: met 범위")
        sw = e["swaps"]
        if len(sw) > 4 or len(set(sw)) != len(sw):
            fail(f"종목 {i}: swaps ≤ 4, 중복 없음")
    for g, n in per_group.items():
        if n > 15:
            fail(f"근육군 {g} 종목 > 15")
    for e in exs:
        for s in e["swaps"]:
            if s == e["exId"] or s not in ids:
                fail(f"종목 {e['exId']}: swap {s} 무효")
    # 잠금 파일: 재할당·재사용 금지
    lex = lock.get("exercises", {})
    used = {}
    for e in exs:
        for lid in e["legacyIds"]:
            if lid in lex and lex[lid] != e["exId"]:
                fail(f"legacyId {lid} 는 exId {lex[lid]} 로 잠겨 있음 (재할당 금지)")
    for lid, i in lex.items():
        used.setdefault(i, set()).add(lid)
    for e in exs:
        locked = used.get(e["exId"], set())
        if locked and not (locked & set(e["legacyIds"])):
            fail(f"exId {e['exId']} 는 다른 종목({sorted(locked)})에 잠겨 있음 (재사용 금지)")
    # 루틴
    rts = v2["routines"]
    if not (1 <= len(rts) <= 8):
        fail("루틴 수 1..8")
    rids = set()
    for r in rts:
        rid = r["routineId"]
        if not (0 <= rid <= 254) or rid in rids:
            fail(f"routineId {rid}")
        rids.add(rid)
        if len(r["name"].encode("utf-8")) > 48:
            fail(f"루틴 {rid} 이름 길이")
        items = r["items"]
        if not (1 <= len(items) <= 16):
            fail(f"루틴 {rid}: 항목 1..16")
        seen = set()
        total = 0
        for it in items:
            if it["exId"] not in ids:
                fail(f"루틴 {rid}: 종목 {it['exId']} 없음")
            if it["exId"] in seen:
                fail(f"루틴 {rid}: 같은 종목 복수 Slot 금지(Phase 1)")
            seen.add(it["exId"])
            if not (1 <= it["sets"] <= 20):
                fail(f"루틴 {rid}: 세트 1..20")
            total += it["sets"]
            ex = by_id[it["exId"]]
            check_range(it["exId"], ex["unit"], it["minReps"], it["maxReps"])
            check_rest(it["exId"], it["restSec"])
            if ex["equipment"] in ("timed",) and it["startKg"] not in (0, 0.0, None):
                fail(f"루틴 {rid}: 시간 종목 시작 중량")
            sk = kg_x10(it["startKg"])
            lo = kg_x10(ex["minKg"]) if ex["minKg"] is not None else PRESET_MIN_X10.get(ex["equipment"], 0)
            if sk != KG_UNSET and ex["equipment"] not in ("timed", "bodyweight") and sk < lo:
                fail(f"루틴 {rid}: 종목 {it['exId']} 시작 중량 {it['startKg']}kg < 격자 바닥 {lo / 10}kg")
        if total > 60:
            fail(f"루틴 {rid}: 세트 합계 > 60")
    # 히스토리
    for k, recs in v2.get("history", {}).items():
        i = int(k)
        if i not in ids:
            fail(f"history {k}: 종목 없음")
        if len(recs) > 3:
            fail(f"history {k}: 최근 3회 초과")
        for rc in recs:
            if not (1 <= rc["sessionId"] <= 0xFFFFFFFF):
                fail("history sessionId")
            if not (1 <= len(rc["sets"]) <= 20):
                fail(f"history {k}: 세트 1..20")
            unit = rc["unit"]
            for st in rc["sets"]:
                if st["status"] not in STATUS:
                    fail(f"history {k}: status {st['status']}")
                hi = 3600 if unit == "sec" else 99
                if not (0 <= st["reps"] <= hi) or not (0 <= st["planReps"] <= hi):
                    fail(f"history {k}: 횟수/초 범위 {st['reps']}")
                kg_x10(st["kg"])
            check_rest(i, rc["restSec"])
    return True


def check_range(i, unit, lo, hi):
    top = 3600 if unit == "sec" else 99
    lo_min = 1 if unit == "sec" else 0
    if not (lo_min <= lo <= hi <= top):
        fail(f"종목 {i}: 범위 {lo}..{hi} ({unit})")


def check_rest(i, sec):
    if sec % 5 != 0 or not (0 <= sec <= 1275):
        fail(f"종목 {i}: 휴식 {sec}s (5의 배수, ≤1275 — rest5 u8)")


# ======================================================================================
# 인코딩
# ======================================================================================
def u16(v):
    return struct.pack("<H", v)


def u32(v):
    return struct.pack("<I", v)


def encode(v2):
    exs = sorted(v2["exercises"], key=lambda e: e["exId"])
    tnames = sorted(v2.get("weightTables", {}))
    tid = {t: n for n, t in enumerate(tnames)}
    muscles = v2["muscleGroups"]

    cat = bytearray([CAT_SCHEMA, len(exs)])
    for e in exs:
        flags = EQUIP[e["equipment"]] | (0x08 if e["unit"] == "sec" else 0)
        step = 0 if e["stepKg"] is None else kg_x10(e["stepKg"])
        met = 0 if e["met"] is None else round(e["met"] * 10)
        d = e["defaults"]
        sw = list(e["swaps"]) + [0xFF] * (4 - len(e["swaps"]))
        rec = bytes([e["exId"], flags, muscles.index(e["muscle"]), step,
                     0xFF if e["weightTable"] is None else tid[e["weightTable"]], met])
        rec += u16(KG_UNSET if e["minKg"] is None else kg_x10(e["minKg"]))
        rec += u16(KG_UNSET if e["maxKg"] is None else kg_x10(e["maxKg"]))
        rec += u16(d["minReps"]) + u16(d["maxReps"]) + bytes([d["restSec"] // 5, 0]) + bytes(sw)
        assert len(rec) == CAT_REC
        cat += rec

    wt = bytearray([len(tnames)])
    for t in tnames:
        vals = [kg_x10(x) for x in v2["weightTables"][t]]
        wt.append(len(vals))
        for x in vals:
            wt += u16(x)

    rts = v2["routines"]
    rt = bytearray([RT_SCHEMA, len(rts)])
    for r in rts:
        rt += bytes([r["routineId"], len(r["items"])])
        for it in r["items"]:
            item = bytes([it["exId"], it["sets"]]) + u16(it["minReps"]) + u16(it["maxReps"])
            item += bytes([it["restSec"] // 5]) + u16(kg_x10(it["startKg"]))
            assert len(item) == RT_ITEM
            rt += item

    by_id = {e["exId"]: e for e in exs}
    hist_keys = sorted(int(k) for k in v2.get("history", {}))
    hist = bytearray([HIST_SCHEMA, len(hist_keys)])
    l2_sizes = []
    for k in hist_keys:
        recs = v2["history"][str(k)]
        l2 = bytearray([L2_SCHEMA, len(recs)])
        for rc in recs:
            cfg = (CFG_UNIT_SEC if rc["unit"] == "sec" else 0) | (CFG_ASSISTED if rc["assisted"] else 0) | (CFG_SEED if rc.get("seed") else 0)
            step = 0 if by_id[k]["equipment"] == "timed" else kg_x10(rc["stepKg"])
            l2 += u32(rc["sessionId"]) + bytes([cfg, rc["plannedMain"]]) + u16(rc["minReps"]) + u16(rc["maxReps"])
            l2 += u16(rc["restSec"]) + u16(step) + bytes([len(rc["sets"])])
            for st in rc["sets"]:
                l2 += u16(kg_x10(st["kg"])) + u16(st["reps"]) + u16(st["planReps"]) + bytes([STATUS[st["status"]]])
        l2_sizes.append(len(l2))
        hist += bytes([k]) + u16(len(l2)) + l2

    names = [glyph_safe(e["name"]) for e in exs]
    rnames = [glyph_safe(r["name"]) for r in rts]
    previews = [preview([glyph_safe(by_id[it["exId"]]["name"]) for it in r["items"]]) for r in rts]
    blobs = {"catBin": bytes(cat), "wtBin": bytes(wt), "rtBin": bytes(rt), "histBin": bytes(hist)}
    return blobs, names, (rnames, previews), exs, rts, l2_sizes


# FR55 kor 시스템 폰트·시뮬레이터에 없는 기호 → ASCII (W2D 시각 검증: ± × · 가 깨져 보인다). 화면 문자열 전용.
GLYPH_SAFE = {"·": "/", "×": "x", "±": "+/-"}


def glyph_safe(text):
    for k, v in GLYPH_SAFE.items():
        text = text.replace(k, v)
    return text


# 홈 1줄 미리보기 폭 예산: 한글 2 · 그 외 1 단위 (FR55 xtiny 현 폭 ≈ 24 단위). 런타임 측정 0.
PREVIEW_UNITS = 24


def _units(text):
    return sum(2 if ord(c) >= 0x1100 else 1 for c in text)


def preview(names):
    rest = len(names) - 2
    two = " / ".join(names[:2]) + (f" 외 {rest}" if rest > 0 else "")
    if len(names) <= 1 or _units(two) <= PREVIEW_UNITS:
        return two
    return f"{names[0]} 외 {len(names) - 1}"


def render_xml(blobs, names, rnames):
    lines = [
        "<!-- [생성물] tools/seedgen.py — 수동 편집 금지. 원본: data/seed-v2.json -->",
        "<resources>",
    ]
    for k in ("catBin", "wtBin", "rtBin", "histBin"):
        lines.append(f'    <jsonData id="{k}">"{base64.b64encode(blobs[k]).decode()}"</jsonData>')
    for group in range(6):
        chunk = [
            name for i, name in enumerate(names)
            if blobs["catBin"][2 + i * CAT_REC + 2] == group
        ]
        lines.append(f'    <jsonData id="names{group}">{json.dumps(chunk, ensure_ascii=False)}</jsonData>')
    lines.append(f'    <jsonData id="rtNames">{json.dumps(rnames[0], ensure_ascii=False)}</jsonData>')
    lines.append(f'    <jsonData id="rtPreview">{json.dumps(rnames[1], ensure_ascii=False)}</jsonData>')
    lines.append("</resources>")
    return "\n".join(lines) + "\n"


def render_meta(v2, exs, rts, blobs):
    body = int(round(v2["bodyKg"] * 10))
    return (
        "// [생성물] tools/seedgen.py — 수동 편집 금지. 원본: data/seed-v2.json\n"
        "import Toybox.Lang;\n\n"
        "module SeedMeta {\n"
        f"    const SEED_REV = {v2['seedRev']};\n"
        f"    const SEED_SCHEMA = {v2['schemaVersion']};\n"
        f"    const EX_COUNT = {len(exs)};\n"
        f"    const ROUTINE_COUNT = {len(rts)};\n"
        f"    const BODY_KG_X10 = {body};\n"
        f"    const CAT_BYTES = {len(blobs['catBin'])};\n"
        f"    const HIST_BYTES = {len(blobs['histBin'])};\n"
        "}\n"
    )


def render_lock(v2, old):
    ex = dict(old.get("exercises", {}))
    for e in v2["exercises"]:
        for lid in e["legacyIds"]:
            ex[lid] = e["exId"]
    rt = dict(old.get("routines", {}))
    for r in v2["routines"]:
        rt[r["legacyId"]] = r["routineId"]
    obj = {
        "note": "exId/routineId 영구 잠금. 값 재할당·재사용 금지 (tools/seedgen.py 가 검증).",
        "exercises": dict(sorted(ex.items(), key=lambda kv: (kv[1], kv[0]))),
        "routines": dict(sorted(rt.items(), key=lambda kv: (kv[1], kv[0]))),
    }
    return json.dumps(obj, ensure_ascii=False, indent=2) + "\n"


def generate():
    v2 = json.loads(V2.read_text(encoding="utf-8"))
    old_lock = json.loads(LOCK.read_text(encoding="utf-8")) if LOCK.exists() else {}
    validate(v2, old_lock)
    blobs, names, rnames, exs, rts, l2_sizes = encode(v2)
    out = {
        LOCK: render_lock(v2, old_lock),
        SEED_XML: render_xml(blobs, names, rnames),
        SEED_META: render_meta(v2, exs, rts, blobs),
    }
    report = (
        f"catBin {len(blobs['catBin'])}B · wtBin {len(blobs['wtBin'])}B · rtBin {len(blobs['rtBin'])}B · "
        f"histBin {len(blobs['histBin'])}B (L2 최대 {max(l2_sizes) if l2_sizes else 0}B) · "
        f"종목 {len(exs)} · 루틴 {len(rts)} · 히스토리 종목 {len(l2_sizes)}"
    )
    return out, report


def main(argv):
    if len(argv) > 1 and argv[1] == "migrate-v1":
        migrate_v1()
        return 0
    out, report = generate()
    if "--check" in argv:
        bad = [p for p, s in out.items() if not p.exists() or p.read_text(encoding="utf-8") != s]
        if bad:
            for p in bad:
                print(f"seedgen: STALE {p.relative_to(ROOT)}")
            print("seedgen: --check FAIL (python3 tools/seedgen.py 로 재생성 필요)")
            return 1
        print(f"seedgen: --check PASS ({report})")
        return 0
    for p, s in out.items():
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(s, encoding="utf-8")
        print(f"seedgen: wrote {p.relative_to(ROOT)}")
    print(f"seedgen: {report}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
