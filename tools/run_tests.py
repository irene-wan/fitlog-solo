#!/usr/bin/env python3
"""Build and run the FR55 regression suite or verify the intentional canary failure."""
import argparse
import hashlib
import os
import re
import signal
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KNOWN_BUGGY = "e1a6f9018b0c2f7552e25a41b7a6e621e4322bda6916bfd7177e9f7538c385c8"
TIMEOUT = 180
MAX_ATTEMPTS = 3
CANARY = "intentionalCanaryFailure"
# FR55 PRGs are partitioned to keep each within the foreground budget.
SUITES = {
    ":suiteA": frozenset("""
crcVector integerPatterns sparseCatalog unsetAndOffGrid warmupSpecs epleyVectorsAndAnchor
""".split()),
    ":suiteB": frozenset("""
sessionValidation sha256Seal schemaMigration abDamageAndDiscard historyWidths profileWarmPins
""".split()),
    ":suiteC": frozenset("""
profileCancelsNoOpInput coalescedFrameNoFitAndSaveYield unsetWorkWeightPreview
""".split()),
    ":suiteD": frozenset("""
progressionRepSelection progressionWeightSafety progressionConfiguration editSwapAndCommit
editMergeAndCaps fitDelayUndoAndResume fitGapAndDiscard hrHysteresis
""".split()),
    ":suiteE": frozenset("""
cycleStepsAndMinStep snapshotAndSingleRearm lazyRearmOnLaterDue wrapAndDelayedTick
""".split()),
    ":suiteF": frozenset("""
restOvertimeAndSleep restPinElapsed timedEarlyAndCorrection timedResumeExcludesDowntime
cardioIntervals cardioWalking
""".split()),
    ":suiteG": frozenset("""
firstSetAndPreparation reorderPinAndRestOwner gatesAndUndoBoost endExerciseAndFallbackMenu
repeatedFinalUndo randomizedInvariants
""".split()),
    ":suiteH": frozenset("""
decisionTable
""".split()),
    ":suiteI": frozenset("""
warmupAndHistoryIsolation warmupPinAndCancel unknownRestRemainsAsleep
planBlocksUnreadableHistory fitTimedAmountAndFinish
""".split()),
    ":suiteJ": frozenset("""
finishPowerLossBoundaries pinIntentAndProfileRecovery thirtyCheckpointRestarts
debounceAndRetry warmupOnlyFinishKeepsHistory finishSurvivesProfileFaults
""".split()),
    ":suiteK": frozenset("""
dispatcherHomeToWorkout vibrationAndSilentLastSet workRepsKeepRecommendation
restPinCancelsExpiryPulses
""".split()),
    ":suiteL": frozenset("""
reservedAndHoldAlternatives rawGuardsAndDuplicate fr55HoldBackWithoutRelease
lateReleaseNoDuplicate startFiresOnSelectImmediately pressPreviewConfirmOnBehavior
holdUpRollsBackThenMenu backPreviewNoSaveAndHideRollback opposingDirectionBeforeHoldUp
""".split()),
    ":suiteM": frozenset("""
capacityAndInsertion stepCycleAndWorkMinStep
""".split()),
}
EXPECTED = frozenset().union(*SUITES.values())
# mode → (suite tag, artifact name)
RUNS = {
    "test": (":suiteA", "FITSOLO2T.prg"),
    "test-b": (":suiteB", "FITSOLO2TB.prg"),
    "test-c": (":suiteC", "FITSOLO2TC.prg"),
    "test-d": (":suiteD", "FITSOLO2TD.prg"),
    "test-e": (":suiteE", "FITSOLO2TE.prg"),
    "test-f": (":suiteF", "FITSOLO2TF.prg"),
    "test-g": (":suiteG", "FITSOLO2TG.prg"),
    "test-h": (":suiteH", "FITSOLO2TH.prg"),
    "test-i": (":suiteI", "FITSOLO2TI.prg"),
    "test-j": (":suiteJ", "FITSOLO2TJ.prg"),
    "test-k": (":suiteK", "FITSOLO2TK.prg"),
    "test-l": (":suiteL", "FITSOLO2TL.prg"),
    "test-m": (":suiteM", "FITSOLO2TM.prg"),
}
CANARY_PRG = "FITSOLO2C.prg"

TEST = re.compile(r"\(([^()]+)\)\s*function\s+(\w+)\s*\(")
ROW = re.compile(r"^\s*(?:[A-Za-z_]\w*\.)*(\w+)\s+(PASS|FAIL|ERROR)\s*$")
SUMMARY = re.compile(
    r"^\s*(PASSED|FAILED)\s*\(passed=(\d+)\s*,\s*failed=(\d+)\s*,\s*errors=(\d+)\)\s*$"
)


def annotated_tests(suite, canary):
    names = []
    for path in sorted((ROOT / "test").glob("*.mc")):
        source = re.sub(r"//[^\n]*|/\*.*?\*/", "", path.read_text(encoding="utf-8"), flags=re.S)
        for annotations, name in TEST.findall(source):
            tags = {tag.strip() for tag in annotations.split(",")}
            if ":test" in tags and (suite in tags or (canary and ":canary" in tags)):
                names.append(name)
    return names


def verify(output, code, digest, regular, canary):
    expected = regular | ({CANARY} if canary else set())
    tables = 0
    summaries = []
    rows = []
    for line in output.splitlines():
        if line.strip() == "RESULTS":
            tables += 1
        elif tables == 1:
            row = ROW.fullmatch(line)
            summary = SUMMARY.fullmatch(line)
            if summary:
                summaries.append(summary.groups())
            elif row:
                rows.append(row.groups())
    if tables != 1 or len(summaries) != 1 or len(rows) != len(expected):
        raise ValueError(f"Expected one complete RESULTS table with {len(expected)} rows, got {len(rows)}")
    names = {name for name, _ in rows}
    if names != expected:
        raise ValueError(f"Unexpected test names: missing={sorted(expected - names)}, extra={sorted(names - expected)}")
    status, passed, failed, errors = summaries[0]
    observed = dict(rows)
    if canary:
        correct = (status, int(passed), int(failed), int(errors)) == ("FAILED", len(regular), 1, 0)
        if not correct or code not in (0, 1) or observed[CANARY] != "FAIL" or any(observed[n] != "PASS" for n in regular):
            raise ValueError("Canary must fail exactly once while all regular tests pass")
    else:
        correct = (status, int(passed), int(failed), int(errors)) == ("PASSED", len(regular), 0, 0)
        if not correct or any(value != "PASS" for value in observed.values()):
            raise ValueError("Regression failure in the RESULTS table")
        if code != 0 and (code != 1 or digest != KNOWN_BUGGY):
            raise ValueError(f"Unexpected runner exit {code} (monkeybrains.jar SHA-256 {digest})")


def simulator_running(executable):
    result = subprocess.run(["pgrep", "-x", executable.name], capture_output=True, text=True, check=False)
    if result.returncode != 0:
        return False
    for pid in result.stdout.split():
        proc = subprocess.run(["ps", "-p", pid, "-o", "comm="], capture_output=True, text=True, check=False)
        if proc.stdout.strip() == str(executable):
            return True
    return False


def stop_owned(process):
    if process is None or process.poll() is not None:
        return
    process.terminate()
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=5)


def run_simulator(sdk, artifact, output_dir):
    executable = sdk / "bin/ConnectIQ.app/Contents/MacOS/simulator"
    command = [str(sdk / "bin/monkeydo"), str(artifact), "fr55", "-t"]
    external = simulator_running(executable)
    for attempt in range(1, (1 if external else MAX_ATTEMPTS) + 1):
        log = output_dir / f"runner-{attempt}.log"
        print(f"Simulator attempt {attempt}. Output: {log.relative_to(ROOT)}", flush=True)
        process = None
        with (output_dir / f"simulator-{attempt}.log").open("wb") as simulator_log:
            try:
                if not external:
                    process = subprocess.Popen([str(executable)], stdout=simulator_log, stderr=subprocess.STDOUT)
                    try:
                        code = process.wait(timeout=attempt + 1)
                    except subprocess.TimeoutExpired:
                        pass
                    else:
                        log.write_text(f"Simulator exited during startup ({code})\n", encoding="utf-8")
                        print(log.read_text(encoding="utf-8").strip(), file=sys.stderr)
                        continue
                with log.open("wb") as sink:
                    with subprocess.Popen(command, stdout=sink, stderr=subprocess.STDOUT,
                                          start_new_session=True) as runner:
                        try:
                            code = runner.wait(timeout=TIMEOUT)
                        except subprocess.TimeoutExpired:
                            try:
                                os.killpg(runner.pid, signal.SIGKILL)
                            except ProcessLookupError:
                                pass
                            raise
                output = log.read_text(encoding="utf-8", errors="replace")
                if "RESULTS" in output:
                    return output, code
                print(f"Simulator returned no RESULTS (exit {code}).", file=sys.stderr)
            except subprocess.TimeoutExpired:
                with log.open("ab") as sink:
                    sink.write(f"\nRunner timed out after {TIMEOUT}s\n".encode())
                print(f"Simulator timed out after {TIMEOUT}s.", file=sys.stderr)
            finally:
                stop_owned(process)
        if not external and attempt < MAX_ATTEMPTS:
            time.sleep(1)
    if external:
        raise ValueError("The existing simulator produced no results. Restart it and retry.")
    raise ValueError(f"No simulator test results. See {output_dir.relative_to(ROOT)}/runner-*.log and simulator-*.log.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--canary", action="store_true")
    args = parser.parse_args()
    modes = ["canary"] if args.canary else list(RUNS)
    mode = modes[0]
    try:
        everything = [name for suite in SUITES for name in annotated_tests(suite, False)]
        if len(everything) != len(EXPECTED) or set(everything) != EXPECTED:
            raise ValueError("Test annotations differ from the fixed regression roster")
        sdk_path = Path.home() / "Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg"
        sdk = Path(sdk_path.read_text(encoding="utf-8").strip())
        with (sdk / "bin/monkeybrains.jar").open("rb") as jar:
            digest = hashlib.file_digest(jar, "sha256").hexdigest()
        for mode in modes:
            canary = mode == "canary"
            suite, prg = (None, CANARY_PRG) if canary else RUNS[mode]
            regular = frozenset() if canary else SUITES[suite]
            names = annotated_tests(suite, canary)
            if set(names) != regular | ({CANARY} if canary else set()):
                raise ValueError(f"{suite} annotations differ from its roster")
            subprocess.run([str(ROOT / "tools/build.sh"), mode], cwd=ROOT, check=True)
            output_dir = ROOT / "bin" / mode
            output, code = run_simulator(sdk, output_dir / prg, output_dir)
            print(output, end="" if output.endswith("\n") else "\n")
            verify(output, code, digest, regular, canary)
            if canary:
                print(f"Canary detected: {CANARY} failed as expected.")
            else:
                if code == 1:
                    print("Accepted the SDK 9.3.0 exit-code bug after verifying every result and the exact jar SHA-256.")
                print(f"{mode}: passed {len(regular)} {suite} tests.")
        if not args.canary:
            print(f"Passed {len(EXPECTED)} regression tests across {len(modes)} PRGs.")
        return 0
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"{mode}: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
