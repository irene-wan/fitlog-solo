#!/usr/bin/env python3
"""Check the Phase 1 Zero-Lag rules in docs/08 §6-6."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LEX = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'', re.S)


def blank(token):
    return re.sub(r"[^\n]", " ", token)


def scan(path):
    relative = path.relative_to(ROOT).as_posix()
    raw = path.read_text(encoding="utf-8")
    comments = {}
    strings = {}

    def strip(match):
        token = match[0]
        if token.startswith("//"):
            comments[raw.count("\n", 0, match.start()) + 1] = token
        if token.startswith('"'):
            strings[match.start()] = match.end()
        return blank(token)

    code = LEX.sub(strip, raw)
    core = relative.startswith("source/core/")
    ui = relative.startswith("source/ui/")
    renderer = relative.startswith("source/ui/screens/")
    app = "source/app/"
    rules = []

    def rule(identifier, expression, message, enabled=True):
        if enabled:
            rules.append((identifier, expression, message))

    rule("L1", r"\bStorage\s*\.|\bApplication\s*\.\s*Storage\b|\bloadResource\b",
         "storage and resource I/O belongs in Persistence or Preloader",
         relative not in {app + "Persistence.mc", app + "Preloader.mc"})
    # The two I/O owners have distinct read/write responsibilities.
    rule("L1", r"\bgetValue\b|\bloadResource\b", "reads belong in Preloader",
         relative == app + "Persistence.mc")
    rule("L1", r"\bsetValue\b", "writes belong in Persistence", relative == app + "Preloader.mc")
    rule("L2", r"\bnew\s+(?:Toybox\s*\.\s*)?Timer\s*\.\s*Timer\b",
         "Scheduler owns the timer", relative != app + "Scheduler.mc")
    rule("L3", r"\b(?:toCharArray|getTextWidthInPixels|fitTextToArea)\b",
         "text measurement belongs in TextCache", relative != "source/ui/TextCache.mc")

    yield from (
        (4, "L4", "MainView must clear its drawing context exactly once")
        for _ in range(int(relative == "source/ui/MainView.mc" and
                           len(re.findall(r"\bdc\s*\.\s*clear\s*\(", code)) != 1))
    )
    rule("L4", r"\bdc\s*\.\s*clear\s*\(", "only MainView clears the frame",
         relative != "source/ui/MainView.mc")
    rule("L5", r"=>", "dictionary literal in hot code or without a cold-ok mark")
    rule("L6", r"\bLang\s*\.\s*format\b|\bnew\s+(?:\[|(?:Lang\s*\.\s*)?Array\b)|(?:[=(:,]|\breturn\b)\s*\[",
         "renderer formatting or array allocation", renderer)
    rule("L7", r"\benableSensorEvents\b", "sensor events are disabled")
    rule("L8", r"\b(?:pushView|switchToView|Menu2)\b", "only the single view is supported")
    rule("L9", r"\bToybox\s*\.\s*(?:WatchUi|Application|Timer)\b|\bSystem\s*\.\s*getTimer\b",
         "core must stay independent of the runtime", core)
    rule("L10", r"\b(?:encodeNumber|decodeNumber)\b", "codec must avoid option dictionaries", core or ui)
    rule("L11", r"(?<![\w.])(?:0[xX][0-9a-fA-F]+[lL]|(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?[lLdD])(?!\w)",
         "Long and Double literals are prohibited")

    hot = core or ui or relative in {app + "Dispatcher.mc", app + "Scheduler.mc"}
    for identifier, expression, message in rules:
        for match in re.finditer(expression, code):
            line = code.count("\n", 0, match.start()) + 1
            if identifier == "L5" and not hot and re.search(r"\bcold-ok\b", comments.get(line, "")):
                continue
            yield line, identifier, message

    if renderer:
        string_positions = set(strings) | {end - 1 for end in strings.values()}
        significant = "".join(raw[i] if i in string_positions else code[i] for i in range(len(code)))
        string_fields = set(re.findall(r"\bvar\s+(\w+)\s+as\s+String\b", code))
        for match in re.finditer(r'(?<!\+)\+(?!\+)', significant):
            left = significant[:match.start()].rstrip()
            right = significant[match.end():].lstrip()
            lhs = re.search(r"(\w+)\s*$", left)
            rhs = re.match(r"(\w+)", right)
            if left.endswith('"') or right.startswith('"') or any(
                part and part[1] in string_fields for part in (lhs, rhs)
            ):
                yield code.count("\n", 0, match.start()) + 1, "L6", "renderer concatenates strings"


def main():
    files = sorted(path for folder in ("source", "source-perf") for path in (ROOT / folder).rglob("*.mc"))
    violations = 0
    for path in files:
        for line, identifier, message in sorted(set(scan(path))):
            print(f"{path.relative_to(ROOT)}:{line}: {identifier} {message}")
            violations += 1
    print(f"lint: {violations} violations across {len(files)} files")
    return int(violations != 0)


if __name__ == "__main__":
    raise SystemExit(main())
