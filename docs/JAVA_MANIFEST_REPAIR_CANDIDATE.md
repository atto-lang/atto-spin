# Java test-compile repair candidate
Exact Spin #12 run 48327341126 failed in Maven testCompile: two obsolete ToolManifestV1Test.function calls. No Spin guest executed. Existing upstream draft atto-source.java#3405 repairs those exact fixtures; #3408 integrates it with unrelated changes. Reuse the narrowly scoped #3405 head 0450e92d2a6c6f86fb574e83b72f9eef9d4b1d50, an ahead-only single-file change from d17b8f9f86fb17baffffd68ec58cf8763199be86. Do not duplicate the upstream fix or skip compiler test compilation.

This is a candidate pin, not a production promotion. Require clean build and real guest replay. The upstream main pin remains the previously observed target in history; SOURCE_REF is unchanged. Requalify after upstream repair lands. No native execution receipt at authoring.
