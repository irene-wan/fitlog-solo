#!/usr/bin/env python3
"""Decode Garmin FIT activity files and report FITLOG Solo strength history."""

from __future__ import annotations

import argparse
import csv
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
import io
import json
from pathlib import Path
import struct
import sys


APP_ID = bytes.fromhex("9934c3b6be2c485e80a084f9217bf243")
DEFAULT_SEED = Path(__file__).resolve().parents[1] / "data" / "seed-v2.json"
FIT_EPOCH = datetime(1989, 12, 31, tzinfo=timezone.utc)
UNIX_EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
FIT_EPOCH_OFFSET = (FIT_EPOCH - UNIX_EPOCH).days * 86400
FILE_ID, SESSION, LAP, FIELD_DESCRIPTION, DEVELOPER_DATA_ID = 0, 18, 19, 206, 207
TIMESTAMP, START_TIME, ELAPSED_TIME = 253, 2, 7
UINT8, UINT16, UINT32 = 0x02, 0x84, 0x86
KINDS = ("main", "warmup", "drop")

# FIT base type -> struct code and invalid value. Strings and byte arrays
# have dedicated handling, including preserving every byte of an app UUID.
BASE_TYPES = {
    0x00: ("B", 0xFF), 0x01: ("b", 0x7F), UINT8: ("B", 0xFF),
    0x83: ("h", 0x7FFF), UINT16: ("H", 0xFFFF),
    0x85: ("i", 0x7FFFFFFF), UINT32: ("I", 0xFFFFFFFF),
    0x88: ("f", None), 0x89: ("d", None),
    0x0A: ("B", 0), 0x8B: ("H", 0), 0x8C: ("I", 0),
    0x8E: ("q", 0x7FFFFFFFFFFFFFFF), 0x8F: ("Q", 0xFFFFFFFFFFFFFFFF),
    0x90: ("Q", 0),
}
FITLOG_TYPES = {
    LAP: {0: (UINT16,), 1: (UINT8,), 2: (UINT16,), 3: (UINT8, UINT16)},
    SESSION: {4: (UINT32,)},
}
CSV_COLUMNS = (
    "session_id", "date", "ex_id", "ex_name", "muscle", "kind", "set_num",
    "weight_kg", "reps_or_sec", "est_1rm", "lap_sec", "avg_hr",
)


class FitError(ValueError):
    """An invalid FIT structure or checksum."""


def fit_crc(data):
    """FIT CRC-16, reflected polynomial 0xA001 with initial value zero."""
    crc = 0
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ (0xA001 if crc & 1 else 0)
    return crc


def fit_members(data, ignore_crc):
    """Yield data records from each independently framed member of a FIT file."""
    if not data:
        raise FitError("empty FIT file")
    data = memoryview(data)
    offset = 0
    while offset < len(data):
        header_size = data[offset]
        if header_size != 12 and header_size < 14:
            raise FitError(f"invalid FIT header size {header_size} at byte {offset}")
        if len(data) - offset < header_size or data[offset + 8:offset + 12] != b".FIT":
            raise FitError(f"invalid or truncated FIT header at byte {offset}")
        body = offset + header_size
        end = body + struct.unpack_from("<I", data, offset + 4)[0]
        if end + 2 > len(data):
            raise FitError(f"truncated FIT data or file CRC at byte {offset}")
        if not ignore_crc:
            if header_size >= 14:
                header_crc = struct.unpack_from("<H", data, body - 2)[0]
                if header_crc and fit_crc(data[offset:body - 2]) != header_crc:
                    raise FitError(f"FIT header CRC mismatch at byte {offset}")
            if fit_crc(data[offset:end]) != struct.unpack_from("<H", data, end)[0]:
                raise FitError(f"FIT file CRC mismatch at byte {offset}")
        yield data[body:end]
        offset = end + 2


def decode_field(raw, base_type, endian):
    if base_type == 0x07:
        return bytes(raw).split(b"\0", 1)[0].decode("utf-8", errors="replace")
    if base_type not in BASE_TYPES:
        return bytes(raw)
    code, invalid = BASE_TYPES[base_type]
    size = struct.calcsize(code)
    if not raw or len(raw) % size:
        return bytes(raw)
    values = tuple(
        None if value == invalid or value != value else value
        for (value,) in struct.iter_unpack(endian + code, raw)
    )
    return values[0] if len(values) == 1 else values


@dataclass
class Definition:
    number: int
    endian: str
    fields: tuple
    developer_fields: tuple


class FitDecoder:
    """Read one FIT member using its record definitions, independent of profile version."""

    def __init__(self, data):
        self.data = data
        self.offset = 0
        self.definitions = {}
        self.developers = {}
        self.descriptions = {}
        self.timestamp = None

    def take(self, count):
        start = self.offset
        self.offset += count
        if self.offset > len(self.data):
            raise FitError(f"truncated FIT record at data byte {start}")
        return self.data[start:self.offset]

    def field_definitions(self, count):
        return tuple(tuple(self.take(3)) for _ in range(count))

    def read_definition(self, header):
        _, architecture, first, second, count = self.take(5)
        if architecture not in (0, 1):
            raise FitError(f"unknown FIT architecture {architecture}")
        endian = ">" if architecture else "<"
        number = int.from_bytes(bytes((first, second)), "big" if architecture else "little")
        fields = self.field_definitions(count)
        developers = self.field_definitions(self.take(1)[0]) if header & 0x20 else ()
        self.definitions[header & 0x0F] = Definition(number, endian, fields, developers)

    def read_data(self, header):
        compressed = header & 0x80
        local = (header >> 5) & 3 if compressed else header & 0x0F
        if local not in self.definitions:
            raise FitError(f"missing FIT local message definition {local}")
        definition = self.definitions[local]
        fields = {}
        for number, size, base_type in definition.fields:
            if compressed and (number, size, base_type) == (TIMESTAMP, 4, UINT32):
                continue  # The header supplies the timestamp without a four-byte payload.
            fields[number] = decode_field(self.take(size), base_type, definition.endian)
        if compressed:
            if self.timestamp is None:
                raise FitError("compressed FIT timestamp has no full timestamp reference")
            self.timestamp += ((header & 31) - (self.timestamp & 31)) & 31
            fields[TIMESTAMP] = self.timestamp
        elif isinstance(fields.get(TIMESTAMP), int):
            self.timestamp = fields[TIMESTAMP]

        developer_fields = {}
        for number, size, index in definition.developer_fields:
            raw = self.take(size)
            description = self.descriptions.get((index, number))
            if description is not None:
                developer_fields[index, number] = (description, raw)
        return definition, fields, developer_fields

    def messages(self):
        """Yield (global number, native fields, FITLOG developer fields)."""
        while self.offset < len(self.data):
            header = self.take(1)[0]
            if (header & 0xC0) == 0x40:
                self.read_definition(header)
                continue
            definition, fields, developer_fields = self.read_data(header)
            if definition.number == DEVELOPER_DATA_ID:
                self.developers[fields.get(3)] = fields.get(1)
            elif definition.number == FIELD_DESCRIPTION:
                base_type = fields.get(2)
                if isinstance(base_type, int):
                    self.descriptions[fields.get(0), fields.get(1)] = base_type

            fitlog = {}
            expected_types = FITLOG_TYPES.get(definition.number, {})
            for (index, number), (base_type, raw) in developer_fields.items():
                if (self.developers.get(index) == APP_ID
                        and base_type in expected_types.get(number, ())
                        and len(raw) == struct.calcsize(BASE_TYPES[base_type][0])):
                    # All-ones values carry meaning in FITLOG, including Undo.
                    endian = "little" if definition.endian == "<" else "big"
                    fitlog[number] = (int.from_bytes(raw, endian), base_type)
            yield definition.number, fields, fitlog


def first_known(*values):
    return next((value for value in values if value is not None), None)


def seconds(milliseconds):
    return None if milliseconds is None else milliseconds / 1000


@dataclass
class Lap:
    ex_id: int
    set_raw: int
    weight_x10: int | None
    amount: int
    tombstone: bool
    timestamp: int | None
    start: int | None
    duration: float | None
    avg_hr: int | None
    max_hr: int | None

    @classmethod
    def from_message(cls, native, dev):
        if not {0, 1, 3}.issubset(dev):
            return None
        ex_id, set_raw = dev[0][0], dev[1][0]
        if ex_id > 254 or set_raw >> 6 >= len(KINDS) or not set_raw & 63:
            return None
        weight = dev.get(2, (0xFFFF, UINT16))[0]
        amount, base_type = dev[3]
        return cls(ex_id, set_raw, None if weight == 0xFFFF else weight,
                   amount, amount == (0xFF if base_type == UINT8 else 0xFFFF),
                   native.get(TIMESTAMP), native.get(START_TIME),
                   seconds(native.get(ELAPSED_TIME)), native.get(15), native.get(16))


@dataclass
class WorkoutPart:
    session_id: int | str
    created: int | None
    start: int | None
    end: int | None
    duration: float | None
    calories: int | None
    avg_hr: int | None
    max_hr: int | None
    sport: int | None
    sub_sport: int | None
    laps: list[Lap] = field(default_factory=list)

    @property
    def start_hint(self):
        native_start = first_known(self.start, self.created)
        if native_start is not None:
            return native_start
        lap_start = min((stamp for lap in self.laps
                         if (stamp := first_known(lap.start, lap.timestamp)) is not None),
                        default=None)
        return first_known(lap_start, self.end)

    @property
    def elapsed(self):
        if self.duration is not None:
            return self.duration
        if self.start is not None and self.end is not None and self.end >= self.start:
            return self.end - self.start
        return None


def read_part(records, fallback_id):
    """Extract the single workout part written by FITLOG in this FIT member."""
    created = None
    native_session = {}
    fitlog_session = {}
    laps = []
    for number, native, dev in FitDecoder(records).messages():
        if number == FILE_ID:
            created = native.get(4)
        elif number == LAP:
            lap = Lap.from_message(native, dev)
            if lap is not None:
                laps.append(lap)
        elif number == SESSION:
            # Prefer a FITLOG-tagged session summary if the file also has others.
            if 4 in dev or not fitlog_session:
                native_session, fitlog_session = native, dev

    session_id = fitlog_session.get(4, (0xFFFFFFFF, UINT32))[0]
    if session_id == 0xFFFFFFFF:
        if not laps:
            return None
        session_id = fallback_id
    return WorkoutPart(
        session_id, created, native_session.get(START_TIME), native_session.get(TIMESTAMP),
        seconds(native_session.get(ELAPSED_TIME)), native_session.get(11),
        native_session.get(16), native_session.get(17),
        native_session.get(5), native_session.get(6), laps,
    )


def input_files(inputs):
    paths = {}
    for path in map(Path, inputs):
        if path.is_dir():
            members = sorted(child for child in path.iterdir()
                             if child.is_file() and child.suffix.lower() == ".fit")
        elif path.is_file():
            members = [path]
        else:
            raise ValueError(f"input does not exist or is not a regular file: {path}")
        for member in members:
            paths.setdefault(member.resolve(), member)
    if not paths:
        raise ValueError("no FIT files found in the supplied inputs")
    return paths.values()


def read_workouts(inputs, ignore_crc=False):
    groups = {}
    for file_index, path in enumerate(input_files(inputs), 1):
        try:
            for member_index, records in enumerate(fit_members(path.read_bytes(), ignore_crc), 1):
                fallback_id = f"{path.name}#{file_index}.{member_index}"
                part = read_part(records, fallback_id)
                if part is not None:
                    groups.setdefault(part.session_id, []).append(part)
        except FitError as error:
            raise FitError(f"{path}: {error}") from error
    return groups


@dataclass(frozen=True)
class Exercise:
    name: str
    equipment: str | None = None
    muscle: str | None = None
    unit: str | None = None


def load_seed(path):
    with Path(path).open(encoding="utf-8") as stream:
        seed = json.load(stream)
    try:
        return {entry["exId"]: Exercise(entry["name"], entry["equipment"],
                                        entry["muscle"], entry["unit"])
                for entry in seed["exercises"]}
    except (KeyError, TypeError) as error:
        raise ValueError(f"{path}: invalid exercise catalog ({error})") from error


def matches_exercise(filter_text, ex_id, exercise):
    if filter_text is None:
        return True
    if filter_text.isdecimal():
        return ex_id == int(filter_text)
    return filter_text.casefold() in exercise.name.casefold()


def resolved_laps(parts):
    events = []
    for part_index, part in enumerate(parts):
        stamp = part.start_hint
        for record_index, lap in enumerate(part.laps):
            stamp = first_known(lap.timestamp, lap.start, stamp)
            events.append((first_known(stamp, -1), part_index, record_index, lap))
    resolved = {}
    for _, _, _, lap in sorted(events):
        key = (lap.ex_id, lap.set_raw)
        resolved.pop(key, None)
        if not lap.tombstone:
            resolved[key] = lap
    return resolved.values()


def known_sum(values):
    values = [value for value in values if value is not None]
    return sum(values) if values else None


def average_hr(samples):
    samples = [(hr, duration) for hr, duration in samples if hr is not None]
    weighted = [(hr, duration) for hr, duration in samples if duration and duration > 0]
    if weighted:
        return round(sum(hr * duration for hr, duration in weighted)
                     / sum(duration for _, duration in weighted), 1)
    if samples:
        return round(sum(hr for hr, _ in samples) / len(samples), 1)
    return None


def iso_time(fit_timestamp):
    if fit_timestamp is None:
        return None
    return (FIT_EPOCH + timedelta(seconds=fit_timestamp)).isoformat().replace("+00:00", "Z")


def describe_set(lap, exercise):
    weight = None if lap.weight_x10 is None else lap.weight_x10 / 10
    loaded_reps = (exercise.unit == "reps" and exercise.equipment != "assisted"
                   and weight is not None and weight > 0 and lap.amount > 0)
    return {
        "kind": KINDS[lap.set_raw >> 6],
        "set_num": lap.set_raw & 63,
        "weight_kg": weight,
        "reps_or_sec": lap.amount,
        "est_1rm": round(weight * (1 + lap.amount / 30), 2) if loaded_reps else None,
        "volume_kg": round(weight * lap.amount, 2) if loaded_reps else None,
        "timestamp": iso_time(lap.timestamp),
        "start_time": iso_time(lap.start),
        "lap_sec": lap.duration,
        "avg_hr": lap.avg_hr,
        "max_hr": lap.max_hr,
    }


def session_report(session_id, parts, catalog, exercise_filter, include_warmup):
    parts = sorted(parts, key=lambda part: first_known(part.start_hint, -1))
    laps = list(resolved_laps(parts))
    start = next((hint for part in parts if (hint := part.start_hint) is not None), None)
    if start is None and isinstance(session_id, int):
        start = session_id - FIT_EPOCH_OFFSET
    start_time = iso_time(start)
    grouped = {}
    for lap in laps:
        exercise = catalog.get(lap.ex_id, Exercise(f"ex#{lap.ex_id}"))
        if not matches_exercise(exercise_filter, lap.ex_id, exercise):
            continue
        completed = describe_set(lap, exercise)
        if completed["kind"] == "warmup" and not include_warmup:
            continue
        grouped.setdefault(lap.ex_id, {
            "ex_id": lap.ex_id, "ex_name": exercise.name, "equipment": exercise.equipment,
            "muscle": exercise.muscle, "unit": exercise.unit, "sets": [],
        })["sets"].append(completed)

    work_sets = [s for ex in grouped.values() for s in ex["sets"] if s["kind"] != "warmup"]
    avg_hr = average_hr((part.avg_hr, part.elapsed) for part in parts)
    max_hr = max((part.max_hr for part in parts if part.max_hr is not None), default=None)
    return {
        "session_id": session_id,
        "date": start_time[:10] if start_time is not None else None,
        "start_time": start_time,
        "sport": first_known(*(part.sport for part in parts)),
        "sub_sport": first_known(*(part.sub_sport for part in parts)),
        "duration_sec": known_sum(part.elapsed for part in parts),
        "total_calories": known_sum(part.calories for part in parts),
        "main_sets": sum(s["kind"] == "main" for s in work_sets),
        "total_tonnage_kg": round(sum(s["volume_kg"] or 0 for s in work_sets), 2),
        "avg_hr": first_known(avg_hr, average_hr((lap.avg_hr, lap.duration) for lap in laps)),
        "max_hr": first_known(max_hr, max((lap.max_hr for lap in laps if lap.max_hr is not None),
                                         default=None)),
        "exercises": list(grouped.values()),
    }


def delta(current, previous):
    return None if current is None or previous is None else round(current - previous, 2)


def best_set_key(item):
    return (item["est_1rm"] is not None, item["est_1rm"] or 0, item["reps_or_sec"],
            item["weight_kg"] or 0)


def progression_report(sessions):
    trends = {}
    records = {}
    for session in sessions:
        for exercise in session["exercises"]:
            sets = [s for s in exercise["sets"] if s["kind"] != "warmup"]
            if not sets:
                continue
            ex_id = exercise["ex_id"]
            trend = trends.setdefault(ex_id, {
                "ex_id": ex_id, "ex_name": exercise["ex_name"], "unit": exercise["unit"],
                "sessions": [],
            })["sessions"]
            best = max(sets, key=best_set_key)
            estimate, amount = best["est_1rm"], best["reps_or_sec"]
            volume = round(sum(s["volume_kg"] or 0 for s in sets), 2)
            unit = exercise["unit"]
            metric = "est_1rm" if estimate is not None else unit
            score = estimate if estimate is not None else amount
            record_key = ex_id, metric
            pr = metric is not None and score > records.get(record_key, -1)
            if pr:
                records[record_key] = score
            previous = trend[-1] if trend else {}
            trend.append({
                "session_id": session["session_id"], "date": session["date"],
                "best_set": {key: best[key] for key in
                             ("kind", "set_num", "weight_kg", "reps_or_sec")},
                "est_1rm": estimate, "total_volume_kg": volume,
                "delta_est_1rm": delta(estimate, previous.get("est_1rm")),
                "delta_volume_kg": delta(volume, previous.get("total_volume_kg")),
                "delta_reps_or_sec": delta(amount, previous.get("best_set", {}).get("reps_or_sec")),
                "pr": pr, "pr_metric": metric if pr else None,
            })
    return [trends[ex_id] for ex_id in sorted(trends)]


def build_report(groups, catalog, exercise_filter=None, include_warmup=False):
    sessions = [session_report(session_id, parts, catalog, exercise_filter, include_warmup)
                for session_id, parts in groups.items()]
    if exercise_filter is not None:
        sessions = [session for session in sessions if session["exercises"]]
    sessions.sort(key=lambda session: session["start_time"] or "")
    return {"sessions": sessions, "progression": progression_report(sessions)}


def render_csv(report):
    stream = io.StringIO(newline="")
    writer = csv.DictWriter(stream, fieldnames=CSV_COLUMNS)
    writer.writeheader()
    for session in report["sessions"]:
        for exercise in session["exercises"]:
            for completed in exercise["sets"]:
                row = {**session, **exercise, **completed}
                writer.writerow({column: row[column] for column in CSV_COLUMNS})
    return stream.getvalue()


def md_text(value):
    if value is None:
        return "—"
    return str(value).replace("|", r"\|").replace("\r", " ").replace("\n", " ")


def md_number(value, signed=False):
    if value is None:
        return "—"
    return format(value, "+.2f" if signed else ".2f").rstrip("0").rstrip(".")


def md_row(*cells):
    return "| " + " | ".join(map(md_text, cells)) + " |"


def set_label(completed, unit):
    amount = f"{completed['reps_or_sec']} {unit or 'units'}"
    weight = completed["weight_kg"]
    return amount if weight is None else f"{md_number(weight)} kg × {amount}"


def render_markdown(report):
    lines = [
        "# FITLOG Workout Report",
        "",
        "## Workout Summary",
        "",
        "| Date (UTC) | Session | Duration (s) | Main sets | Tonnage (kg) | Avg HR | Max HR |",
        "| --- | --- | ---: | ---: | ---: | ---: | ---: |",
    ]
    for session in report["sessions"]:
        lines.append(md_row(session["date"], session["session_id"],
                            md_number(session["duration_sec"]), session["main_sets"],
                            md_number(session["total_tonnage_kg"]),
                            md_number(session["avg_hr"]), session["max_hr"]))
    if not report["sessions"]:
        lines.extend(("", "No matching FITLOG workouts."))
    for session in report["sessions"]:
        lines.extend(("", f"## {md_text(session['date'])} · {md_text(session['session_id'])}"))
        if not session["exercises"]:
            lines.extend(("", "No completed sets to display."))
        for exercise in session["exercises"]:
            lines.extend((
                "", f"### {md_text(exercise['ex_name'])} (#{exercise['ex_id']})", "",
                "| Kind | Set | Result | Est. 1RM (kg) | Lap (s) | Avg HR | Max HR |",
                "| --- | ---: | --- | ---: | ---: | ---: | ---: |",
            ))
            for completed in exercise["sets"]:
                lines.append(md_row(
                    completed["kind"], completed["set_num"], set_label(completed, exercise["unit"]),
                    md_number(completed["est_1rm"]), md_number(completed["lap_sec"]),
                    completed["avg_hr"], completed["max_hr"],
                ))
    lines.extend(("", "## Long-Term Progression Trend"))
    if not report["progression"]:
        lines.extend(("", "No work sets to compare."))
    for trend in report["progression"]:
        lines.extend((
            "", f"### {md_text(trend['ex_name'])} (#{trend['ex_id']})", "",
            "| Date (UTC) | Session | Best set | Est. 1RM (kg) | Volume (kg) |"
            " Δ 1RM (kg) | Δ volume (kg) | Δ reps/s | PR |",
            "| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | --- |",
        ))
        for entry in trend["sessions"]:
            lines.append(md_row(
                entry["date"], entry["session_id"], set_label(entry["best_set"], trend["unit"]),
                md_number(entry["est_1rm"]), md_number(entry["total_volume_kg"]),
                md_number(entry["delta_est_1rm"], signed=True),
                md_number(entry["delta_volume_kg"], signed=True),
                md_number(entry["delta_reps_or_sec"], signed=True),
                "**PR**" if entry["pr"] else "",
            ))
    return "\n".join(lines) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("inputs", metavar="file_or_dir", nargs="+")
    parser.add_argument("--seed", type=Path, default=DEFAULT_SEED, help="exercise catalog JSON")
    parser.add_argument("--format", choices=("md", "json", "csv"), default="md")
    parser.add_argument("--exercise", metavar="ID_OR_NAME", help="exercise ID or name substring")
    parser.add_argument("--include-warmup", action="store_true", help="show completed warm-up sets")
    parser.add_argument("--ignore-crc", action="store_true", help="skip header and file CRC checks")
    parser.add_argument("--out", type=Path, help="write UTF-8 output to this path")
    args = parser.parse_args(argv)

    try:
        groups = read_workouts(args.inputs, args.ignore_crc)
        report = build_report(groups, load_seed(args.seed), args.exercise, args.include_warmup)
        if args.format == "json":
            output = json.dumps(report, ensure_ascii=False, indent=2) + "\n"
        elif args.format == "csv":
            output = render_csv(report)
        else:
            output = render_markdown(report)
        if args.out is None:
            sys.stdout.write(output)
        else:
            with args.out.open("w", encoding="utf-8", newline="") as stream:
                stream.write(output)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
