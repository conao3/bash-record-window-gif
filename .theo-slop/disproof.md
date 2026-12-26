# Independent disproof at a77b7a073457d985340f1138a1c8e2fdd0c4d717

Static review of the pinned source, tests, README, workflow and all six audit files. Recomputed recorded ratios. Cloud was unavailable for fresh execution.

Survived: 3 / Disproved: 1 / Vetoed: 0

## F1 (survived) Inherited terminal descriptor

`record-window-gif.sh:207-211,301-315`

RecorderTest.run_script starts a new session and passes environment overrides. With terminal_fd=77 and --duration 1 --delay 0, opening /dev/tty fails before Bash assigns a descriptor. The duration bypasses the error and both nonempty checks accept 77. Redirection from the closed descriptor fails before the watcher can check the child. With errexit this prevents publication, even if capture finished. The fixture normally omits this variable. Initialize it before opening the terminal. Check for successful publication, cleanup and no keyboard prompt in this case. Preserve the untimed terminal requirement and q/Q stop behavior.

## F2 (survived) Redundant cleanup check

`tests/test_record_window_gif.py:123-125`

Path.glob includes dotfiles. For every .record-window-gif.* match, the leading wildcard in *record-window-gif.* can consume the dot. It can also consume zero characters for the visible capture directory. The fixture places TMPDIR and default output in the same root. Callers check after subprocess completion or waitpid. A second scan could observe a late creation, but supplies no synchronization or distinct coverage. Keep assert_clean and its broader check.

## F3 (disproved) Geometry parsing consolidation

`record-window-gif.sh:222-257`

Each anchored awk lookup exits on the first occurrence of a different label. Window mode needs signed offsets, root fixes both at zero and shares the dimension lookups, and rectangle bypasses awk. The mock title repeats the real dimensions, so a passing size check alone cannot establish correct anchoring. A combined parser would need to preserve missing-field rejection and first matches. No dead lookup, observed error or qualifying measurement justifies that rewrite.

## 10wh (survived) Short timed capture with idle PTY

`record-window-gif.sh:81-98,310-315`

The foreground read can outlast capture before wait. The variant changes its timeout from 1 to 0.05 seconds. Recomputing all 12 paired A/B ratios gives minimum 1.900540x, median 3.352232x and third smallest 2.287691x. Even the slowest relative gain clears 1.5x. The harness checks status, output bytes and cleanup. Fixed AB ordering and shared CPU load limit inference. This result covers only the 100 ms mock with no input. More frequent wakeups may cost CPU on long recordings. Preserve q/Q, EOF and error handling. This read does not keep the signal recipient alive.

## Constraints and CI

Keep tests/test_record_window_gif.py:52-53 unchanged. WAIT_FOR_STOP holds the SIGTERM recipient alive until the PTY test sends q after readiness. Stage 1 already excluded it, so it adds no vetoed finding. Preserve the requested countdown and cancellable progress sleep.

The usage heredoc matches api-surface.before.txt. Keep all options, defaults, exit behavior, Nix argument forwarding and atomic GIF publication. No symbols removed.

The ten recorded runs each passed 15 tests. No CI savings claimed. The single checkout action matches the lock at v7.0.1.

WORKFLOW_ACTIONS_LOCK_NEEDED: no
