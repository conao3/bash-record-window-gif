# CI execution time

CI_WINS: 0

Verified execution savings per run are 0 seconds. Queue time is excluded.
The local offline test step takes 2.020754 seconds at the median over ten
runs. This is a VM measurement, not a hosted runner timing.

The only workflow, `.github/workflows/ci.yml`, runs checkout, Bash syntax,
ShellCheck and offline unittest discovery once each in one job. It has
no dependency installation, Nix or Cargo build, source-built tooling,
job limit flag or repeated build to cache or eliminate. Mocks replace
capture tools and Nix. Ref-based cancellation covers superseded PR runs.
The job timeout is five minutes.

The sole action uses release tag `actions/checkout@v7.0.1`, matching
`.github/workflows/actions.lock`. No workflow or lock changes.

WORKFLOW_ACTIONS_LOCK_NEEDED: no
