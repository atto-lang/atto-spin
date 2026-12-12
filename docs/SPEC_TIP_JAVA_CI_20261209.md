# Current compiler guest replay CI

Status: NOT_EXECUTED at authoring. Stacked on #10; preserves all historical pin files and upstream router script.

The existing upstream router script requires its own historical SOURCE_REF, which differs from JAVA_SPEC_TIP_REF. Running that script under the new compiler necessarily fails source admission. The portable candidate runner now executes the router's committed guest/golden pairs through the exact candidate adapter instead, checks clean gitlink identity and requires byte-identical stdout. This is separately named candidate evidence, not an upstream baseline receipt. All existing Spin guest tests remain required.

The workflow checks the exact event head before initializing dependencies, fetches the public compiler by committed SHA, rebuilds with JDK 25 and executes the actual guest suite. No production credentials or alternate organization are required. Workflow execution must be inspected at exact PR head; queued, skipped, no runner or no steps is NOT_EXECUTED. Do not qualify JVM, NativeAOT or additional backends based on this workflow alone. The spec target is recorded, not a claim of implemented features. The pinned GraalVM action/version matches the inspected Java fast-ci workflow.

Follow-up: if canonical syntax or the retained router fails compilation, record the first diagnostic and implement targeted corrections before changing the historical pins. Qualify the latest router and OTel candidate separately.
