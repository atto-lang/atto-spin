# Spec-tip Java migration candidate — 2026-12-09

Status: NOT_EXECUTED. This is a reproducible candidate, not a new supported baseline.

- Spec target: [atto-spec@04db13106ae31ae1b78e119a39a26d72cb8435a9](https://github.com/atto-lang/atto-spec/tree/04db13106ae31ae1b78e119a39a26d72cb8435a9)
- Java candidate: [atto-source.java@d17b8f9f86fb17baffffd68ec58cf8763199be86](https://github.com/atto-lang/atto-source.java/tree/d17b8f9f86fb17baffffd68ec58cf8763199be86)
- Historical SOURCE_REF: e6098659c2e1641564bb5835b4dbb92a6a00b1a8 (unchanged).
- Stacked on #7 for its portable replay and adapter; no replacement of the baseline checker or previous receipts.

From a clean candidate checkout with initialized committed submodules, use a separate clean compiler checkout at JAVA_SPEC_TIP_REF, JDK 25, Maven and GNU timeout:

```sh
git clone https://github.com/atto-lang/atto-source.java.git ../atto-source.java
git -C ../atto-source.java checkout --detach "$(cat JAVA_SPEC_TIP_REF)"
bash scripts/replay-spec-tip-java.sh ../atto-source.java
```

The wrapper selects committed immutable pins, verifies clean checkout identity, rebuilds Java, then delegates the complete canonical .atto inventory and executed builder/HTML/router/HTTP suites to #7. It does not qualify NativeAOT or other backends. SPEC_TIP_REF records the reviewed language target; the compiler may implement only a subset. Record compile failures rather than weakening tests. Do not change SOURCE_REF, BACKENDS.json or production dependency links until exact-head executed results justify a separate promotion. No live network targets are required for qualification; the existing HTTP suite uses local fixtures.

Follow-on source migrations: explicit set on local rebindings; canonical borrow! aliases; explicit consuming constructors/receiver ownership (audit before conversion); suspending entrypoints and std/core/alloc imports only when implemented. Preserve legacy .ores as historical evidence.
