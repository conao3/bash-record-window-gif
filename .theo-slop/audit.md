# Stage 1 audit

Full scope at `5456a783f97ea56c274a7eec4f4226d073d91b0b` covers all 344 lines of
`record-window-gif.sh` and all 329 lines of `tests/test_record_window_gif.py`,
including the embedded mocks. Findings await independent review. No removals.

## F1. Inherited terminal descriptor breaks timed capture

At script lines 207-211 a failed open of /dev/tty permits timed capture but
leaves an inherited terminal_fd intact. Lines 301-303 advertise keyboard
control and line 311 tries to redirect from a closed descriptor. In the
RecorderTest fixture, `run_script("--duration", "1", "--delay", "0", terminal_fd="77")`
exits 1 with `Bad file descriptor`. A regression check should require exit 0,
published output and no keyboard prompt under these conditions. Clearing
terminal_fd before the open would isolate it from the caller.

## F2. Overlapping cleanup assertions

At test lines 123-125, pathlib includes dotfiles in wildcard matches.
A fixture directory named `.record-window-gif.sample` appears in
`root.glob("*record-window-gif.*")`. On a stable directory the second
assertion adds no coverage. The first assertion can catch leaks of either
temporary directory.

## F3. Repeated window field extraction

Script lines 242-248 repeat the same awk extraction for four fields.
Any consolidation must retain the anchored labels, first occurrence of
each field, negative coordinates, rejection of missing fields and root
origin of 0,0. The mock title contains misleading dimensions. No speed
claim attaches to this duplication.

## Other categories

All 15 test methods have observable failure conditions. No redundant
wrappers, restating comments, dead legacy paths or avoidable fixed sleeps
identified. The mock sleep at test lines 52-53 keeps the signal recipient
alive. The countdown implements the requested delay and the progress
logger cancels its sleeper on TERM. The idle terminal read is measured
separately in [10wh.md](10wh.md).

[Baseline](baseline.json) covers 150 passing test executions across ten
processes with no observed flakes. [CLI snapshot](api-surface.before.txt)
contains the complete help output. The suite uses fake media tools.
