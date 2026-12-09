# Canonical dependency origins — 2026-12-09

Status: repository identity inspected; checkout and guest execution NOT_EXECUTED.

The existing gitlink commits are available through the canonical atto-lang repositories:

| Dependency | Retained commit | Canonical tree |
| --- | --- | --- |
| [atto-http-routing](https://github.com/atto-lang/atto-http-routing/tree/4c28fe37178f52ebe4bd504d608ff42215f1ec48) | 4c28fe37178f52ebe4bd504d608ff42215f1ec48 | e87874093864a68ff7bf4e5aa8f3867d589e8cba |
| [atto-otel](https://github.com/atto-lang/atto-otel/tree/ee6aa6f54c7ba60efa2f199426526911592d0a65) | ee6aa6f54c7ba60efa2f199426526911592d0a65 | c36249294759ac2cbdcd3467154f558ba3892730 |

Only .gitmodules URLs change. Existing gitlinks and historical compiler pins remain intact. For an existing checkout run git submodule sync --recursive, then git submodule update --init --recursive; do not use --remote.

Latest observed dependency candidates (not selected):
- Router 75f4a3aa3a23b48a00fb347b03eb87ce3dd28ad7: 203 commits ahead; changes include routing implementation and additional guest fixtures.
- OTel 183b97280e9e5bf2bc1fcb97348a11e4a4528b34: 44 commits ahead; changes include host reference tooling and legacy guest fixtures.

Both router revisions still require the historical Java SOURCE_REF in their upstream pinned test runner. Candidate testing must preserve that runner and use an explicitly differentiated golden replay on the new compiler; do not change upstream SOURCE_REF merely to label a run passing.

Next: qualify the retained dependency tree with #8/#9 before evaluating new gitlinks separately. Record exact source, compiler and dependency identities. No dependency feature or performance claim changes here.
