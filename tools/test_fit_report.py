"""Binary FIT fixtures and end-to-end tests for the FITLOG report."""

import csv
import io
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

import fit_report


ROOT = Path(__file__).resolve().parents[1]
APP_UUID = bytes.fromhex("9934c3b6be2c485e80a084f9217bf243")
JAN_1 = 1136160000  # FIT seconds at 2026-01-01T00:00:00Z.
UNIX_OFFSET = 631065600
U8, U16, U32 = 0x02, 0x84, 0x86
WARMUP, DROP = 1 << 6, 2 << 6


def encoder_crc(data):
    # FIT CRC from the protocol's nibble lookup, independent of the report.
    table = (
        0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401,
        0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400,
    )
    crc = 0
    for byte in data:
        crc = (crc >> 4) ^ table[(crc ^ byte) & 15]
        crc = (crc >> 4) ^ table[(crc ^ (byte >> 4)) & 15]
    return crc


def text_value(value, size):
    return value.encode("utf-8").ljust(size, b"\0")


class FitEncoder:
    def __init__(self, endian="<"):
        self.endian = endian
        self.data = bytearray()

    def define(self, local, global_number, fields, developer=()):
        self.data.extend((0x40 | (0x20 if developer else 0) | local, 0, int(self.endian == ">")))
        self.data.extend(struct.pack(self.endian + "HB", global_number, len(fields)))
        for definition in fields:
            self.data.extend(definition)
        if developer:
            self.data.append(len(developer))
            for definition in developer:
                self.data.extend(definition)

    def record(self, local, fmt, *values, compressed_time=None):
        header = local if compressed_time is None else 0x80 | (local << 5) | (compressed_time & 31)
        self.data.append(header)
        self.data.extend(struct.pack(self.endian + fmt, *values))

    def file_id(self, start):
        self.define(0, 0, ((0, 1, 0), (1, 2, U16), (2, 2, U16),
                           (3, 4, 0x8C), (4, 4, U32)))
        self.record(0, "BHHII", 4, 1, 1, 123456, start)

    def describe(self, app_id, index, legacy):
        self.define(0, 207, ((1, 16, 0x0D), (3, 1, U8)))
        self.record(0, "16sB", app_id, index)
        self.define(0, 206, ((0, 1, U8), (1, 1, U8), (2, 1, U8), (3, 24, 7)))
        amount = (U8, "reps") if legacy else (U16, "reps_or_sec")
        descriptions = ((U16, "ex_id"), (U8, "set_num"), (U16, "weight_x10"),
                        amount, (U32, "sess_id"))
        for number, (base_type, name) in enumerate(descriptions):
            self.record(0, "BBB24s", index, number, base_type, text_value(name, 24))

    def finish(self, header_size, header_crc=True):
        header = struct.pack("<BBHI4s", header_size, 0x20, 2100, len(self.data), b".FIT")
        if header_size == 14:
            header += struct.pack("<H", encoder_crc(header) if header_crc else 0)
        payload = header + self.data
        return payload + struct.pack("<H", encoder_crc(payload))


def encode_fit(laps, *, start=JAN_1, session_id=None, legacy=False, endian="<",
               header_size=14, header_crc=True, app_id=APP_UUID, developer_index=0,
               include_session_id=True, compressed=False, average=110, maximum=130,
               duration_ms=300000, calories=40, native_lap_times=True):
    """Write a FIT activity. LAP rows are (seconds after start, ID, raw set, x10, amount)."""
    encoder = FitEncoder(endian)
    encoder.file_id(start)
    encoder.describe(app_id, developer_index, legacy)
    lap_fields = ((2, 4, U32), (7, 4, U32), (15, 1, U8), (16, 1, U8))
    dev_lap = tuple((number, size, developer_index)
                    for number, size in enumerate((2, 1, 2, 1 if legacy else 2)))
    timestamp_field = ((253, 4, U32),) if native_lap_times else ()
    encoder.define(1, 19, timestamp_field + lap_fields, dev_lap)
    if compressed:
        # The compressed definition contains all ordinary data fields
        # except the full timestamp, which is supplied by the record header.
        encoder.define(2, 19, lap_fields, dev_lap)

    for index, (offset, ex_id, set_raw, weight, amount) in enumerate(laps):
        stamp = start + offset
        fmt = "IIBBHBH" + ("B" if legacy else "H")
        values = (stamp - 30 if native_lap_times else 0xFFFFFFFF, 30500,
                  110, 130, ex_id, set_raw, weight, amount)
        if compressed and index:
            encoder.record(2, fmt, *values, compressed_time=stamp)
        elif native_lap_times:
            encoder.record(1, "I" + fmt, stamp, *values)
        else:
            encoder.record(1, fmt, *values)

    # A native SESSION summary normally follows the LAPs in an activity file.
    native_session = ((253, 4, U32), (2, 4, U32), (7, 4, U32), (11, 2, U16),
                      (16, 1, U8), (17, 1, U8), (5, 1, 0), (6, 1, 0))
    session_id = start + UNIX_OFFSET if session_id is None else session_id
    session_dev = ((4, 4, developer_index),) if include_session_id else ()
    encoder.define(3, 18, native_session, session_dev)
    summary = (start + duration_ms // 1000, start, duration_ms, calories, average, maximum, 10, 20)
    if include_session_id:
        encoder.record(3, "IIIHBBBBI", *summary, session_id)
    else:
        encoder.record(3, "IIIHBBBB", *summary)

    encoder.define(4, 34, ((253, 4, U32), (0, 4, U32), (1, 2, U16), (2, 1, 0)))
    encoder.record(4, "IIHB", start + duration_ms // 1000, duration_ms, 1, 0)
    return encoder.finish(header_size, header_crc)


class FitReportTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)
        self.catalog = fit_report.load_seed(ROOT / "data/seed-v2.json")

    def write_fit(self, name, laps, **kwargs):
        path = self.directory / name
        path.write_bytes(encode_fit(laps, **kwargs))
        return path

    def report(self, *paths, **options):
        return fit_report.build_report(fit_report.read_workouts(paths), self.catalog, **options)

    def cli(self, *args):
        return subprocess.run(
            [sys.executable, str(ROOT / "tools/fit_report.py"), *map(str, args)],
            cwd=self.directory, capture_output=True, text=True, encoding="utf-8", check=False,
        )

    def test_identity_matches_manifest(self):
        manifest = ET.parse(ROOT / "manifest.xml")
        application = manifest.getroot().find("{http://www.garmin.com/xml/connectiq}application")
        self.assertEqual(bytes.fromhex(application.attrib["id"]), APP_UUID)
        self.assertEqual(fit_report.APP_ID, APP_UUID)
        self.assertEqual(fit_report.fit_crc(b"123456789"), 0xBB3D)

    def test_multi_exercise_weights_kinds_and_native_statistics(self):
        path = self.write_fit("strength.FIT", [
            (30, 4, WARMUP | 1, 200, 10), (60, 4, 1, 425, 8), (90, 4, DROP | 1, 350, 10),
            (120, 5, 1, 360, 9), (150, 0, 1, 125, 12),
        ])
        session, = self.report(path)["sessions"]
        self.assertEqual(session["date"], "2026-01-01")
        self.assertEqual(session["start_time"], "2026-01-01T00:00:00Z")
        self.assertEqual((session["sport"], session["sub_sport"]), (10, 20))
        self.assertEqual(session["main_sets"], 3)
        self.assertEqual(session["total_tonnage_kg"], 1164)
        self.assertEqual(session["duration_sec"], 300)
        self.assertEqual(session["total_calories"], 40)
        self.assertEqual((session["avg_hr"], session["max_hr"]), (110, 130))
        self.assertEqual([ex["equipment"] for ex in session["exercises"]],
                         ["barbell", "pin", "dumbbell"])
        barbell = session["exercises"][0]
        self.assertEqual((barbell["ex_name"], barbell["muscle"], barbell["unit"]),
                         ("인클라인 벤치프레스", "가슴", "reps"))
        self.assertEqual([s["kind"] for s in barbell["sets"]], ["main", "drop"])
        first = barbell["sets"][0]
        self.assertEqual(first["weight_kg"], 42.5)
        self.assertEqual(first["timestamp"], "2026-01-01T00:01:00Z")
        self.assertEqual(first["start_time"], "2026-01-01T00:00:30Z")
        self.assertEqual(first["lap_sec"], 30.5)
        self.assertEqual((first["avg_hr"], first["max_hr"]), (110, 130))

        included, = self.report(path, include_warmup=True, exercise_filter="인클라인")["sessions"]
        self.assertEqual(included["main_sets"], 1)
        self.assertEqual(included["total_tonnage_kg"], 690)
        self.assertEqual([s["kind"] for s in included["exercises"][0]["sets"]],
                         ["warmup", "main", "drop"])
        self.assertEqual(self.report(path, exercise_filter="0")["sessions"][0]["main_sets"], 1)
        self.assertEqual(self.report(path, exercise_filter="999")["sessions"], [])

    def test_timed_uint16_and_unknown_exercise(self):
        path = self.write_fit("timed.fit", [
            (60, 2, 1, 0xFFFF, 300), (90, 2, 2, 0xFFFF, 255),
            (120, 254, 1, 425, 65534), (140, 255, 1, 425, 12),
        ])
        report = self.report(path)
        session, = report["sessions"]
        timed, unknown = session["exercises"]
        self.assertEqual(timed["unit"], "sec")
        self.assertEqual([s["reps_or_sec"] for s in timed["sets"]], [300, 255])
        self.assertIsNone(timed["sets"][0]["weight_kg"])
        self.assertIsNone(timed["sets"][0]["est_1rm"])
        self.assertEqual(unknown["ex_name"], "ex#254")
        self.assertEqual(unknown["sets"][0]["reps_or_sec"], 65534)
        self.assertIsNone(unknown["unit"])
        self.assertEqual(session["total_tonnage_kg"], 0)
        timed_trend, unknown_trend = report["progression"]
        self.assertEqual(timed_trend["sessions"][0]["pr_metric"], "sec")
        self.assertFalse(unknown_trend["sessions"][0]["pr"])

    def test_tombstone_deletes_only_matching_raw_set_key(self):
        path = self.write_fit("undo.fit", [
            (60, 4, 1, 425, 8), (90, 4, DROP | 1, 350, 8), (90, 4, 1, 0xFFFF, 0xFFFF),
        ])
        session, = self.report(path)["sessions"]
        self.assertEqual(session["main_sets"], 0)
        completed, = session["exercises"][0]["sets"]
        self.assertEqual(completed["kind"], "drop")
        empty_path = self.write_fit("empty.fit", [(60, 4, 1, 425, 8), (90, 4, 1, 0, 0xFFFF)])
        empty, = self.report(empty_path)["sessions"]
        self.assertEqual(empty["exercises"], [])
        self.assertEqual(empty["total_tonnage_kg"], 0)

    def test_recompletion_wins_at_equal_timestamp_in_file_order(self):
        path = self.write_fit("redo.fit", [
            (60, 4, 1, 425, 8), (60, 4, 1, 0xFFFF, 0xFFFF), (60, 4, 1, 450, 10),
        ])
        session, = self.report(path)["sessions"]
        completed, = session["exercises"][0]["sets"]
        self.assertEqual((completed["weight_kg"], completed["reps_or_sec"]), (45, 10))

    def test_crash_split_cross_file_undo_directory_and_native_summaries(self):
        sess_id = JAN_1 + UNIX_OFFSET
        late = self.write_fit("a-resumed.FIT", [
            (30, 4, 1, 0xFFFF, 0xFFFF), (60, 0, 2, 125, 10),
        ], start=JAN_1 + 600, session_id=sess_id, duration_ms=150000,
            calories=12, average=140, maximum=160)
        early = self.write_fit("z-first.fit", [
            (60, 4, 1, 425, 8), (90, 0, 1, 125, 12),
        ], session_id=sess_id)
        (self.directory / "notes.txt").write_text("ignored", encoding="utf-8")
        report = self.report(late, self.directory, early)
        session, = report["sessions"]
        self.assertEqual(session["session_id"], sess_id)
        self.assertEqual(session["duration_sec"], 450)
        self.assertEqual(session["total_calories"], 52)
        self.assertEqual((session["avg_hr"], session["max_hr"]), (120, 160))
        self.assertEqual(session["main_sets"], 2)
        exercise, = session["exercises"]
        self.assertEqual(exercise["ex_id"], 0)
        self.assertEqual([s["set_num"] for s in exercise["sets"]], [1, 2])
        self.assertEqual(len(report["progression"]), 1)

    def test_legacy_uint8_and_invalid_set_numbers(self):
        path = self.write_fit("legacy.fit", [
            (60, 2, 1, 0xFFFF, 254), (90, 2, 2, 0xFFFF, 90), (120, 2, 2, 0, 255),
            (150, 2, 0, 0, 56), (180, 2, 193, 0, 72),
        ], legacy=True, include_session_id=False)
        session, = self.report(path)["sessions"]
        completed, = session["exercises"][0]["sets"]
        self.assertEqual((completed["reps_or_sec"], completed["set_num"]), (254, 1))
        self.assertEqual(session["session_id"], "legacy.fit#1.1")

    def test_bad_file_and_header_crc_require_explicit_cli_override(self):
        valid = encode_fit([(60, 4, 1, 425, 8)])
        for crc_kind, index in (("file", -1), ("header", 12)):
            with self.subTest(crc_kind=crc_kind):
                raw = bytearray(valid)
                raw[index] ^= 1
                path = self.directory / f"bad-{crc_kind}.fit"
                path.write_bytes(raw)
                rejected = self.cli(path, "--format", "json")
                self.assertNotEqual(rejected.returncode, 0)
                self.assertEqual(rejected.stdout, "")
                self.assertIn(f"{crc_kind} CRC mismatch", rejected.stderr)
                recovered = self.cli(path, "--format", "json", "--ignore-crc")
                self.assertEqual(recovered.returncode, 0, recovered.stderr)
                self.assertEqual(json.loads(recovered.stdout)["sessions"][0]["main_sets"], 1)

    def test_ignore_crc_still_rejects_truncated_data_and_undefined_local_type(self):
        valid = encode_fit([(60, 4, 1, 425, 8)])
        for raw, error in ((valid[:-3], "truncated FIT"),
                           (valid[:14] + b"\x0f" + valid[15:], "local message definition 15")):
            with self.subTest(error=error):
                path = self.directory / "broken.fit"
                path.write_bytes(raw)
                with self.assertRaisesRegex(fit_report.FitError, error):
                    fit_report.read_workouts([path], ignore_crc=True)

    def test_big_endian_12_byte_header_and_compressed_timestamp_rollover(self):
        path = self.write_fit("compressed.fit", [
            (27, 2, 1, 0xFFFF, 288), (29, 2, 2, 1234, 296), (34, 2, 3, 0xFFFF, 300),
        ], endian=">", header_size=12, compressed=True, developer_index=7)
        session, = self.report(path)["sessions"]
        self.assertEqual(session["session_id"], JAN_1 + UNIX_OFFSET)
        sets = session["exercises"][0]["sets"]
        self.assertEqual([s["reps_or_sec"] for s in sets], [288, 296, 300])
        self.assertEqual(sets[1]["weight_kg"], 123.4)
        self.assertEqual([s["timestamp"] for s in sets], [
            "2026-01-01T00:00:27Z", "2026-01-01T00:00:29Z", "2026-01-01T00:00:34Z",
        ])

    def test_chained_members_zero_header_crc_and_foreign_app(self):
        path = self.directory / "chain.fit"
        path.write_bytes(
            encode_fit([(60, 0, 1, 100, 10)], app_id=bytes.fromhex("ff" * 16))
            + encode_fit([(60, 2, 1, 0xFFFF, 300)], header_crc=False)
            + encode_fit([(60, 4, 2, 425, 7)], start=JAN_1 + 600, endian=">")
        )
        sessions = self.report(path)["sessions"]
        self.assertEqual([s["exercises"][0]["ex_id"] for s in sessions], [2, 4])
        self.assertEqual([s["main_sets"] for s in sessions], [1, 1])

    def test_lap_time_fallback_and_incomplete_session_statistics(self):
        path = self.write_fit("partial.fit", [
            (30, 4, 1, 425, 8), (60, 4, 1, 0xFFFF, 0xFFFF), (90, 4, 1, 425, 10),
        ], native_lap_times=False, average=0xFF, maximum=0xFF, calories=0xFFFF)
        session, = self.report(path)["sessions"]
        completed, = session["exercises"][0]["sets"]
        self.assertIsNone(completed["timestamp"])
        self.assertEqual(completed["reps_or_sec"], 10)
        self.assertEqual((session["avg_hr"], session["max_hr"]), (110, 130))
        self.assertIsNone(session["total_calories"])

    def test_cli_progression_markdown_json_and_csv(self):
        first = self.write_fit("first.fit", [(60, 4, 1, 425, 8)])
        second = self.write_fit("second.fit", [(60, 4, 1, 450, 10)], start=JAN_1 + 7 * 86400)
        third = self.write_fit("third.fit", [(60, 4, 1, 450, 10)], start=JAN_1 + 14 * 86400)
        fourth = self.write_fit("fourth.fit", [(60, 4, 1, 400, 10)], start=JAN_1 + 21 * 86400)
        ordered_inputs = [fourth, second, third, first]

        markdown = self.cli(*ordered_inputs)
        self.assertEqual(markdown.returncode, 0, markdown.stderr)
        self.assertIn("## Workout Summary", markdown.stdout)
        self.assertIn("## Long-Term Progression Trend", markdown.stdout)
        self.assertIn("42.5 kg × 8 reps", markdown.stdout)
        self.assertIn("| +6.17 | +110 | +2 | **PR** |", markdown.stdout)
        self.assertEqual(markdown.stdout.count("**PR**"), 2)

        json_out = self.directory / "report.json"
        machine = self.cli(*ordered_inputs, "--format", "json", "--out", json_out)
        self.assertEqual(machine.returncode, 0, machine.stderr)
        self.assertEqual(machine.stdout, "")
        result = json.loads(json_out.read_text(encoding="utf-8"))
        trend = result["progression"][0]["sessions"]
        self.assertEqual([s["date"] for s in trend],
                         ["2026-01-01", "2026-01-08", "2026-01-15", "2026-01-22"])
        self.assertEqual([s["est_1rm"] for s in trend], [53.83, 60.0, 60.0, 53.33])
        self.assertEqual([s["delta_est_1rm"] for s in trend], [None, 6.17, 0, -6.67])
        self.assertEqual([s["delta_volume_kg"] for s in trend], [None, 110, 0, -50])
        self.assertEqual([s["pr"] for s in trend], [True, True, False, False])
        self.assertEqual(trend[1]["best_set"]["weight_kg"], 45)

        csv_output = self.cli(second, first, "--exercise", "4", "--format", "csv")
        self.assertEqual(csv_output.returncode, 0, csv_output.stderr)
        reader = csv.DictReader(io.StringIO(csv_output.stdout))
        self.assertEqual(reader.fieldnames,
                         "session_id,date,ex_id,ex_name,muscle,kind,set_num,weight_kg,reps_or_sec,"
                         "est_1rm,lap_sec,avg_hr".split(","))
        before, after = list(reader)
        self.assertEqual(before["date"], "2026-01-01")
        self.assertEqual(before["ex_name"], "인클라인 벤치프레스")
        self.assertEqual(before["est_1rm"], "53.83")
        self.assertEqual((after["weight_kg"], after["reps_or_sec"], after["lap_sec"]),
                         ("45.0", "10", "30.5"))

    def test_cli_custom_seed_and_include_warmup(self):
        custom_seed = self.directory / "catalog.json"
        custom_seed.write_text(json.dumps({"exercises": [
            {"exId": 4, "name": "Custom Lift", "muscle": "Chest", "equipment": "barbell", "unit": "reps"},
        ]}), encoding="utf-8")
        path = self.write_fit("warmups.fit", [(60, 4, WARMUP | 1, 200, 8)])
        result = self.cli(path, "--seed", custom_seed, "--format", "csv", "--include-warmup",
                          "--exercise", "custom")
        self.assertEqual(result.returncode, 0, result.stderr)
        row, = csv.DictReader(io.StringIO(result.stdout))
        self.assertEqual((row["kind"], row["ex_name"]), ("warmup", "Custom Lift"))


if __name__ == "__main__":
    unittest.main()
