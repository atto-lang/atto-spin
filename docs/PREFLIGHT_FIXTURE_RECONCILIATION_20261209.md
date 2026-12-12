# Source provenance mock reconciliation

Observed failure: [run 48326074775](https://github.com/atto-lang/atto-spin/actions/runs/48326074775), exact #9 head 9d942c6ab27f62738cd39e15c61ee7d788a23f36. Checkout and shell syntax succeeded; mocked admission regression exited 1 before producing a PASS. No native guest work occurred.

Static audit identified a concrete mismatch: test-preflight.sh created only the historic .ores fixtures and expected three invocations, while scripts/test.sh checks/executes seven canonical and compatibility entries. Reconcile the mock fixture inventory, require the complete ordered call trace, and add a negative control for incorrect golden stdout despite zero guest exit. Keep wrong-pin, staged/dirty/untracked, router gitlink, wrong JDK and failed Maven checks. Fix shell syntax loop so bash -n checks every candidate script, not just the first argument.

This is a host-only mock repair, not a compiler result. Exact new head material execution remains NOT_EXECUTED at authoring; do not promote the candidate based on the mock alone.
