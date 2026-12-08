#!/usr/bin/env python3
"""Summarize FITLOG B/I/S/L/M/W/E CSV output.

I rows: 2.0 = I,t,action,total,mem,dc,taps (dc = onUpdate 진입→끝, ViewModel 포함)
        2.1 = I,t,action,total,mem,vm,dc,taps,logic,early (vm/dc 분리, early = onKeyPressed 미리보기)
"""
import argparse
import csv
import math
from collections import defaultdict
from pathlib import Path


def percentiles(samples):
    ordered = sorted(samples)
    n = len(ordered)
    pick = lambda p: ordered[math.ceil(p * n) - 1]
    return f"n={n} p50={pick(0.50)} p95={pick(0.95)} max={ordered[-1]}"


def report(lines):
    metrics = defaultdict(list)
    total_mem = 0
    peak = 0
    errors = defaultdict(int)
    malformed = 0
    boots = 0
    for row in csv.reader(lines):
        if not row:
            continue
        try:
            match row[0]:
                case "B":
                    total_mem = max(total_mem, int(row[4]))
                    boots += 1
                case "I":
                    metrics["input→draw (ms)"].append(int(row[3]))
                    metrics[f"input {row[2]} (ms)"].append(int(row[3]))
                    peak = max(peak, int(row[4]))
                    if len(row) >= 10:
                        total, vm, dc, logic = int(row[3]), int(row[5]), int(row[6]), int(row[8])
                        path = "press" if row[9] == "1" else "behavior"
                        metrics[f"input {row[2]} {path} logic (ms)"].append(logic)
                        metrics[f"input {row[2]} {path} vm (ms)"].append(vm)
                        metrics[f"input {row[2]} {path} dc (ms)"].append(dc)
                        metrics[f"input {row[2]} {path} wait (ms)"].append(max(0, total - logic - vm - dc))
                    else:
                        metrics[f"input {row[2]} onUpdate (ms)"].append(int(row[5]))
                case "S":
                    metrics["storage write (ms)"].append(int(row[4]))
                    metrics["checksum (ms)"].append(int(row[5]))
                case "L":
                    metrics["load (ms)"].append(int(row[3]))
                    metrics[f"load {row[2]} (ms)"].append(int(row[3]))
                case "M":
                    peak = max(peak, int(row[3]), int(row[4]))
                case "W":
                    metrics[f"wakeups/min (phase {row[3]})"].append(int(row[2]))
                case "E":
                    errors[row[2]] += 1
        except (IndexError, ValueError):
            malformed += 1
    print(f"Boots: {boots}")
    for metric, samples in sorted(metrics.items()):
        print(f"{metric}: {percentiles(samples)}")
    print(f"Memory peak: {peak} B" + (f" / {total_mem} B" if total_mem else ""))
    for code, count in sorted(errors.items()):
        print(f"Error {code}: {count}")
    if malformed:
        print(f"Malformed records: {malformed}")
    return int(malformed > 0 or not (boots or metrics or peak or errors))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    with parser.parse_args().log.open(encoding="utf-8-sig", errors="replace") as log:
        return report(log)


if __name__ == "__main__":
    raise SystemExit(main())
