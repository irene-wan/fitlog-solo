# 16. FITLOG v2 FIT schema and PC report

This is the write and read contract for Track 2A-2 `FitSink.mc` and Track 2C `tools/fit_report.py`. Current LAP payloads use 7 developer bytes. The reader also accepts the 6-byte legacy LAP layout with an 8-bit amount. [Track 2C brief](briefs/W2-TRACK-2C-FIT-REPORT-CLI.md) · [Writer architecture](08-V2-ARCHITECTURE.md#5-9-phase-2-fit-6b-lap-모듈-격리-설계) · [7-byte decision](14-RUN4-M3-SIGNOFF-AUDIT.md#phase-2-기능별-최대-증가량)

## Binary contract

`developer_data_id` (global message **207**) field **1** (`application_id`) is the 16-byte manifest ID `9934c3b6-be2c-485e-80a0-84f9217bf243`. Its literal bytes are `99 34 C3 B6 BE 2C 48 5E 80 A0 84 F9 21 7B F2 43` in either message architecture. Message 207 field **3** supplies the file-local developer data index. The Connect IQ runtime emits this identification from the app's manifest. [App manifest](../manifest.xml) · [Garmin developer data](https://developer.garmin.com/fit/cookbook/developer-data)

Each `field_description` (global message **206**) uses field **0** for that developer index, **1** for the developer field number, **2** for the FIT base type, and **3** for the name. Emit the identity and descriptions before their data. Each developer field in a local message definition has a field number, byte size, and developer index. Multi-byte values follow that message's architecture. The reporting tool uses the UUID, index, field number, type, and size to identify FITLOG values. [Garmin FIT protocol](https://developer.garmin.com/fit/articles/fit-protocol/fit_protocol.html#developer-data-field-description)

| Global message | Field | Name | FIT base type | Bytes | Value |
| --- | ---: | --- | --- | ---: | --- |
| LAP (19) | 0 | `ex_id` | `UINT16` (0x84) | 2 | Stable catalog `exId`, 0–254. |
| LAP (19) | 1 | `set_num` | `UINT8` (0x02) | 1 | Bits 0–5 hold the 1-based set number 1–63. Bits 6–7 hold the kind: 0 main, 1 warmup, 2 drop. Kind 3 is reserved. |
| LAP (19) | 2 | `weight_x10` | `UINT16` (0x84) | 2 | Kilograms × 10. For example, 425 encodes 42.5 kg. `0xFFFF` means unset or bodyweight. |
| LAP (19) | 3 | `reps_or_sec` | `UINT16` (0x84) | 2 | Repetitions or seconds, 0–65,534. `0xFFFF` is the Undo tombstone. A 300-second set is `0x012C`. |
| SESSION (18) | 4 | `sess_id` | `UINT32` (0x86) | 4 | Original app session `startEpoch` in Unix seconds. Preserve it across resumes. `0xFFFFFFFF` is reserved. |

Use `set_num = (kind << 6) | setIndex` and preserve the raw byte through Undo and re-completion. Names, equipment, muscle groups, and reps/seconds units come from the seed catalog's stable IDs. In the legacy format, LAP field 3 may be named `reps` and is described as `UINT8` (0x02, one byte). Its valid range is 0–254 with `0xFF` reserved for Undo. In the 7-byte format, 255 is a valid amount.

Native FIT date-time fields count seconds from 1989-12-31 00:00 UTC. The developer `sess_id` retains the original Unix seconds from Connect IQ. Use sport 10 `SPORT_TRAINING` and sub-sport 20 `SUB_SPORT_STRENGTH_TRAINING`. An optional cardio recording may use its corresponding native sport and sub-sport with the same SESSION field. [Garmin FIT time](https://developer.garmin.com/fit/articles/cookbook/decoding_activity_files.html) · [Connect IQ time](https://developer.garmin.com/connect-iq/api-docs/Toybox/Time/Moment.html) · [Sport constants](https://developer.garmin.com/connect-iq/api-docs/Toybox/Activity.html)

| Global message | Standard fields read by the report |
| --- | --- |
| `file_id` (0) | `time_created` (4) for ordering when session start is unavailable. |
| LAP (19) | `timestamp` (253), `start_time` (2), `total_elapsed_time` (7, raw milliseconds), `avg_heart_rate` (15), `max_heart_rate` (16). |
| SESSION (18) | `timestamp` (253), `start_time` (2), `total_elapsed_time` (7, raw milliseconds), `total_calories` (11), `avg_heart_rate` (16), `max_heart_rate` (17), `sport` (5), `sub_sport` (6). |

## Track 2A-2 watch writer

Place this complete resource in `resources/fit/fitcontributions.xml`. Lap labels describe the encoded values displayed by Garmin Connect. The session ID is bookkeeping and has all display flags disabled. [Garmin FIT contribution resources](https://developer.garmin.com/downloads/connect-iq/wearable-programming-for-the-active-lifestyle.pdf#page=53)

```xml
<resources>
    <string id="FitExerciseLabel">Exercise ID</string>
    <string id="FitExerciseUnit">id</string>
    <string id="FitSetLabel">Encoded set</string>
    <string id="FitSetUnit">code</string>
    <string id="FitWeightLabel">Weight x10</string>
    <string id="FitWeightUnit">0.1 kg</string>
    <string id="FitAmountLabel">Reps or seconds</string>
    <string id="FitAmountUnit">rep/s</string>
    <string id="FitSessionLabel">Session ID</string>
    <string id="FitSessionUnit">s</string>
    <fitContributions>
        <fitField id="0" displayInChart="false" displayInActivitySummary="false" displayInActivityLaps="true" sortOrder="0" precision="0" dataLabel="@Strings.FitExerciseLabel" unitLabel="@Strings.FitExerciseUnit"/>
        <fitField id="1" displayInChart="false" displayInActivitySummary="false" displayInActivityLaps="true" sortOrder="1" precision="0" dataLabel="@Strings.FitSetLabel" unitLabel="@Strings.FitSetUnit"/>
        <fitField id="2" displayInChart="false" displayInActivitySummary="false" displayInActivityLaps="true" sortOrder="2" precision="0" dataLabel="@Strings.FitWeightLabel" unitLabel="@Strings.FitWeightUnit"/>
        <fitField id="3" displayInChart="false" displayInActivitySummary="false" displayInActivityLaps="true" sortOrder="3" precision="0" dataLabel="@Strings.FitAmountLabel" unitLabel="@Strings.FitAmountUnit"/>
        <fitField id="4" displayInChart="false" displayInActivitySummary="false" displayInActivityLaps="false" sortOrder="4" precision="0" dataLabel="@Strings.FitSessionLabel" unitLabel="@Strings.FitSessionUnit"/>
    </fitContributions>
</resources>
```

Add `<iq:uses-permission id="Fit"/>` and `<iq:uses-permission id="FitContributor"/>` under `iq:permissions`. Import `Toybox.Activity`, `Toybox.ActivityRecording`, and `Toybox.FitContributor`. In the writer's cold start path after the first frame, create each field once per recording part and retain the handles through stop and save. Set the original session ID on every new or resumed recording. [Session API](https://developer.garmin.com/connect-iq/api-docs/Toybox/ActivityRecording/Session.html) · [Manifest permissions](https://developer.garmin.com/connect-iq/core-topics/manifest-and-permissions/)

```monkeyc
_s = ActivityRecording.createSession({
    :name => "FITLOG",
    :sport => Activity.SPORT_TRAINING,
    :subSport => Activity.SUB_SPORT_STRENGTH_TRAINING
});
_fEx = _s.createField("ex_id", 0, FitContributor.DATA_TYPE_UINT16,
    { :mesgType => FitContributor.MESG_TYPE_LAP, :count => 1, :units => "id" });
_fSet = _s.createField("set_num", 1, FitContributor.DATA_TYPE_UINT8,
    { :mesgType => FitContributor.MESG_TYPE_LAP, :count => 1, :units => "code" });
_fKg = _s.createField("weight_x10", 2, FitContributor.DATA_TYPE_UINT16,
    { :mesgType => FitContributor.MESG_TYPE_LAP, :count => 1, :units => "0.1 kg" });
_fAmount = _s.createField("reps_or_sec", 3, FitContributor.DATA_TYPE_UINT16,
    { :mesgType => FitContributor.MESG_TYPE_LAP, :count => 1, :units => "rep/s" });
_fSess = _s.createField("sess_id", 4, FitContributor.DATA_TYPE_UINT32,
    { :mesgType => FitContributor.MESG_TYPE_SESSION, :count => 1, :units => "s" });
_fSess.setData(startEpoch);
_s.start();
```

1. On `EV_SET_DONE`, retain one pending completion with its original exercise ID, encoded set number, weight, and amount. Its commit becomes eligible at the earliest of `FIT_COMMIT_DELAY_MS = 10000` after completion, `ENTER_SET`, the next `COMPLETE_SET`, or `FINISH_SESSION`. Make the previous completion eligible before accepting a new pending completion.
2. If Undo arrives before the completion is written, cancel the buffered completion. If the completion was written, queue an Undo LAP with the same exercise ID and raw set number, weight `0xFFFF`, and amount `0xFFFF`. A subsequent re-completion uses the same key and goes through the usual delay.
3. Run eligible writes in order after the input frame via the task queue or `SL_FIT`. Require at least `FIT_MIN_GAP_MS = 1500` between successful `addLap()` calls, including writes for Undo. When the gap has yet to elapse, schedule the remaining time and retain eligible values. At the write, call `setData` on all four LAP handles and then call `addLap()`. Advance the last-write time only when `addLap()` succeeds. The LAP boundary reflects write time, so LAP elapsed time can include rest and commit delay. Use the exercise's amount for timed-set duration. [FIT field API](https://developer.garmin.com/connect-iq/api-docs/Toybox/FitContributor/Field.html)
4. On an explicit finish, drain eligible LAP writes under the gap rule before stopping and saving. On discard, clear pending data and discard the recording. In `onStop`, save the recorded part and commit any eligible LAP that can be written immediately while honoring the gap. A forced shutdown can lose pending FIT writes and a hard crash can lose an unsaved part. On resume with a new recording, use the original persisted `startEpoch` as `sess_id`. Release field and recording handles after closing the part.

## PC CLI

```sh
python3 tools/fit_report.py <file_or_dir>... [--seed data/seed-v2.json] [--format md|json|csv] [--exercise ID_OR_NAME] [--include-warmup] [--ignore-crc] [--out PATH]
```

```sh
python3 tools/fit_report.py exports/ latest.FIT
python3 tools/fit_report.py exports/ --exercise 4 --format json --out bench.json
python3 tools/fit_report.py exports/ --exercise '인클라인' --include-warmup --format csv
python3 tools/fit_report.py recovered.fit --ignore-crc
```

Markdown goes to standard output by default. The seed defaults to the repository's `data/seed-v2.json` regardless of working directory. Directories supply their immediate `.fit` files in name order, with case-insensitive extension matching. Repeated paths to the same resolved file are read once. The decoder reads the 12- and 14-byte headers, validates the optional nonzero header CRC and required file CRC-16, and supports chained FIT members, both byte orders, local definition changes and compressed timestamp rollover. `--ignore-crc` bypasses checksum validation. Structural errors still fail with a diagnostic.

Each FITLOG member contributes one recording part. Parts sharing `sess_id` form one workout. Without an ID, a member with FITLOG LAPs uses its own `filename#file.member` ID. Other apps' developer fields are skipped, even when their field numbers match. LAP events use the native end timestamp, then lap start, then the last available time in that part or its start hint. Equal times use chronological part order, then input and record order for ties. For each `(ex_id, set_num_raw)`, the last event replaces the old set. A final tombstone removes that set. A later completion restores it. Unknown IDs in 0–254 appear as `ex#<id>` with missing catalog metadata.

- Dates and timestamps are UTC. The session starts at the earliest part's start hint, preferring its native session start, then file creation time, then available LAP or SESSION timestamps. If none are available, the report uses the Unix session ID when present.
- Duration and calories add the recorded parts. The duration excludes time between crash-split parts. Average HR prefers native SESSION HR, weighted by recorded duration where available. Maximum HR uses the highest available SESSION max. When a SESSION HR statistic is entirely absent, the corresponding statistic is computed from the surviving LAPs. Available positive durations are used for averaging, with a simple mean when none are available.
- `--exercise` matches a numeric ID or a case-insensitive name substring. It limits visible sets, main-set counts, tonnage, and progression. Duration, calories, and HR remain workout-wide. Warmups are hidden by default. `--include-warmup` displays them in all exports. Main-set counts include only main sets. Drop sets contribute to tonnage and progression.
- Tonnage sums kg × repetitions for work sets with positive recorded load. Each qualifying set's Epley estimate is kg × (1 + reps / 30). Timed, assisted, unset-load, and unknown-unit sets have no kg-based estimate or tonnage contribution.
- Progression lists one entry per chronological exercise session containing work sets. The best set uses the highest Epley estimate when available, then the highest repetitions or seconds, then recorded weight. Deltas compare with the previous reported session for the same exercise. The first measured best and each strictly higher result count as PRs. Loaded sets track Epley PRs, timed sets track seconds, and other exercises with a known repetition unit track reps when an estimate is unavailable.

### Markdown example

```markdown
## Workout Summary

| Date (UTC) | Session | Duration (s) | Main sets | Tonnage (kg) | Avg HR | Max HR |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 2026-01-01 | 1767225600 | 300 | 1 | 340 | 110 | 130 |
| 2026-01-08 | 1767830400 | 300 | 1 | 450 | 110 | 130 |

## 2026-01-01 · 1767225600

### 인클라인 벤치프레스 (#4)

| Kind | Set | Result | Est. 1RM (kg) | Lap (s) | Avg HR | Max HR |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| main | 1 | 42.5 kg × 8 reps | 53.83 | 30.5 | 110 | 130 |

## Long-Term Progression Trend

### 인클라인 벤치프레스 (#4)

| Date (UTC) | Session | Best set | Est. 1RM (kg) | Volume (kg) | Δ 1RM (kg) | Δ volume (kg) | Δ reps/s | PR |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| 2026-01-01 | 1767225600 | 42.5 kg × 8 reps | 53.83 | 340 | — | — | — | **PR** |
| 2026-01-08 | 1767830400 | 45 kg × 10 reps | 60 | 450 | +6.17 | +110 | +2 | **PR** |
```

### JSON example

JSON contains `sessions` and `progression` arrays. Each session's `exercises` entries contain catalog metadata and a `sets` array. Each progression entry groups one exercise's chronological results under `sessions`. Missing values use `null`. Example LAP from the first session's `sets` array.

```json
{
  "kind": "main",
  "set_num": 1,
  "weight_kg": 42.5,
  "reps_or_sec": 8,
  "est_1rm": 53.83,
  "volume_kg": 340.0,
  "timestamp": "2026-01-01T00:01:00Z",
  "start_time": "2026-01-01T00:00:30Z",
  "lap_sec": 30.5,
  "avg_hr": 110,
  "max_hr": 130
}
```

### CSV example

CSV has one row per visible completed set. Missing values are empty cells.

```csv
session_id,date,ex_id,ex_name,muscle,kind,set_num,weight_kg,reps_or_sec,est_1rm,lap_sec,avg_hr
1767225600,2026-01-01,4,인클라인 벤치프레스,가슴,main,1,42.5,8,53.83,30.5,110
1767830400,2026-01-08,4,인클라인 벤치프레스,가슴,main,1,45.0,10,60.0,30.5,110
```

## Verification

Run `python3 -m unittest discover -s tools -p test_fit_report.py -v`. The PC tests generate their own FIT binaries, including native messages, developer metadata, and checksums. The Track 2A-2 integration gate uses exported simulator and FR55 files to compare exercise ID, raw set key, weight, and amount against the watch store for completion, Undo, re-completion, and resume.
