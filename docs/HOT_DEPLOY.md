# Spin hot loading, rolling deployment and actor upgrade

**Candidate / unqualified.** This replay exercises the existing Java HotReloadManager code-unit publication API, not a second route authority. The fixture uses a stable loopback JDK HTTP listener with actual imported runtime classes and independently loaded Atto source. It is intentionally restricted to trusted, import-free scalar responses and no detached tasks. It is not a native Spin HttpExchange integration or same-incarnation actor upgrade. No deployment management endpoint is exposed.

Use a clean [atto-source.graal](https://github.com/atto-lang/atto-source.graal) checkout at the commit in `HOT_DEPLOY_JAVA_REF`. Run `bash scripts/test-hot-deploy-java.sh /absolute/path/to/atto-source.graal` with JDK 25 and Maven. This pin belongs to the hosted Truffle replay. The direct Java Native Image job has its own [compiler pin](../.github/workflows/native-spin.yml).

The acceptance harness verifies staged-but-unpublished code, abort, actual failing guest initialization, stable old route, atomic select-and-pin, new requests on v2 while an admitted v1 request remains pinned, independent shared code-unit continuity, retirement refusal while pinned, bounded wait for release, and rollback by loading v1 as a new generation. It keeps the response lease until host response close; this does not attest native kernel/FFI quiescence.

## Required native Spin integration

Reuse std.theatre.deployment (atto-spec architecture/actor-deployment-api-v1.md) and the runtime's single publication owner. Bind immutable route, middleware and actor generation at NativeHttp admission; retain a runtime-minted physical lease through actor cleanup and transport settlement, not merely a Future result. Never hot-deploy by shutting down the listener. Bound staged/draining code bytes and generations, never force-purge live pins, fail closed on incompatible artifacts, check authority and CAS epoch at publication. Stateful upgrade requires frozen new invocation admission, old stack drain, checked state schema and migration, atomic mailbox/code/heap publication, and a fresh generation for downgrade without erasing acknowledged writes. SSE/WebSocket must drain or explicitly close under bounded policy.

## Audit of PR #21

Exact head 19897d9a5a37204cc01310fcdb5c3f04a6904a6e: provenance and host contract checks passed, Java guest suite failed (run 48929714141). The pinned compiler explicitly rejects canonical isolated actor declarations because arena isolation/sealed state loans are not enabled; it also reports E_MOVED for the plain decision argument in src/spin.atto. No substitution of legacy implicit-consuming behavior or isolation downgrade is permitted. Keep the target source and negative evidence; qualify the compiler profile before promotion. The separate Java loader replay cannot turn that failure into a Spin guest pass.

## Scope of rollback

Only stateless code-unit rollback is exercised. Same-ActorRef migration, isolated/untrusted execution, durable operation receipts, canary traffic, hot native images and all other backends require separate qualified runtime integration and exact-head tests. The example's local control is not an authenticated production deployment API.
