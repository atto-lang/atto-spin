#!/usr/bin/env bash
# Run the Graal/Truffle guest from a clean pinned source checkout.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
compiler_tests=false
if [[ ${1:-} == --compiler-tests ]]; then
  compiler_tests=true
  shift
fi
[[ $# == 1 ]] || { echo 'usage: replay-spec-tip-java.sh [--compiler-tests] CLEAN_JAVA_CHECKOUT' >&2; exit 64; }
src="$(cd "$1" && pwd -P)" || { echo "Cannot resolve compiler checkout" >&2; exit 65; }
cd "$root"
spin_sha="$(git rev-parse --verify HEAD)"
pin="$(git show HEAD:JAVA_SPEC_TIP_REF)"
spec="$(git show HEAD:SPEC_TIP_REF)"
[[ "$pin" =~ ^[0-9a-f]{40}$ && "$spec" =~ ^[0-9a-f]{40}$ ]] || exit 65
for pinfile in JAVA_SPEC_TIP_REF SPEC_TIP_REF; do
  [[ -f "$pinfile" && ! -L "$pinfile" ]] || exit 65
  expected_blob="$(git rev-parse "HEAD:$pinfile")" || exit 65
  index_blob="$(git rev-parse ":$pinfile")" || exit 65
  physical_blob="$(git hash-object --no-filters -- "$pinfile")" || exit 65
  [[ "$expected_blob" == "$index_blob" && "$expected_blob" == "$physical_blob" ]] || {
    echo "Pin differs from committed bytes: $pinfile" >&2; exit 65;
  }
done
[[ "$(git -C "$src" rev-parse --show-toplevel)" == "$src" ]] || exit 65
[[ "$(git -C "$src" rev-parse HEAD)" == "$pin" ]] || exit 65
compiler_dirty="$(git -C "$src" status --porcelain --untracked-files=all --ignore-submodules=none)" || { echo 'Cannot inspect compiler checkout status' >&2; exit 65; }
[[ -z "$compiler_dirty" ]] || { echo 'Compiler checkout must be clean' >&2; exit 65; }
spin_dirty="$(git status --porcelain --untracked-files=all --ignore-submodules=none)" || { echo 'Cannot inspect Spin checkout status' >&2; exit 65; }
[[ -z "$spin_dirty" ]] || { echo 'Spin checkout must be clean' >&2; exit 65; }
[[ ! -L "$src/target" ]] || exit 65
java_bin="${SPIN_JAVA_BIN:-java}"
version="$("$java_bin" -version 2>&1)"
grep -Eq '^(openjdk|java) version "25([.+" ]|$)' <<< "$version" || exit 65
maven_options=(-q -DskipTests)
if "$compiler_tests"; then
  maven_options=(
    -Dtest=SignatureOperatorTest,OwnershipParametersTest,FormalDirectedBorrowTest,AttoImportedModuleClassGuestTest,StdioLogAndSpreadTest,SpinScalarPolicyGuestTest,AllocStringLinkedGuestTest,AuditCallReceiverLoanTest,TrapResultSemanticsTest,NativeHttpTest,InferredReceiverWritesTest,RenamedReceiverTest
    -DfailIfNoTests=true
  )
fi
(cd "$src" && mvn -B -ntp "${maven_options[@]}" clean package \
  org.apache.maven.plugins:maven-dependency-plugin:3.7.0:build-classpath -Dmdep.outputFile=target/classpath.txt)
(cd "$src" && sh scripts/build-native-thread.sh)
if "$compiler_tests"; then
  python3 - "$src/target/surefire-reports" <<'PY'
import sys
from pathlib import Path
from xml.etree import ElementTree

reports = Path(sys.argv[1])
suites = {
    "SignatureOperatorTest": (
        12, {"theMessageNamesTheFormToWrite", "everyDeclarationFollowsTheRule",
             "theReplacementsAndTheCallSiteOperatorsAreAccepted"}
    ),
    "OwnershipParametersTest": (
        43, {"accepts", "rejects", "keepsFunctions", "aKeptFunctionVariableNeedsTake",
            "signaturesNameNoOperator", "anotherFileFollowsTheSameRules"}
    ),
    "FormalDirectedBorrowTest": (
        7, {"anImplicitReadEndsBeforeTheFollowingTransfer", "mutIsNotACallSiteOperator",
            "exclusiveLoanSpansLaterArgumentEvaluation", "cannotUpgradeAnIncomingReadLoan"}
    ),
    "AttoImportedModuleClassGuestTest": (
        8, {"importedReadParametersPreserveOwnerAndInvalidateStaleCalls",
            "importedArrayReaderAllowsRepeatUseButNeverReborrowsForAWriter",
            "intrinsicStringChainsAndArrayReadsKeepTheirCopyProof"}
    ),
    "StdioLogAndSpreadTest": (1, {"consoleLogSeparatesValuesByPositionAndPreservesTheOwner"}),
    "SpinScalarPolicyGuestTest": (
        2, {"explicitRegistryPackagesOriginalSourceBytes", "allSharedPolicyFixturesExecuteWithActualImports"}
    ),
    "AllocStringLinkedGuestTest": (1, {"strictUtf8AndOwnedAppendExecuteActualLibrary"}),
    "AuditCallReceiverLoanTest": (12, set()),
    "InferredReceiverWritesTest": (
        6, {"importersSeeAWriteTwoFilesAway", "anHttpHandlerStaysReadOnly"}
    ),
    "RenamedReceiverTest": (9, {"anyIdentifierNamesTheReceiver", "aMethodHasOneReceiver"}),
    "TrapResultSemanticsTest": (1, {"suspendedIfConditionFailureRunsCatchAndFinallyOnce"}),
    "runtime.NativeHttpTest": (
        4,
        {
            "dispatchLanesOverlapWithOneExclusiveAcceptOwner",
            "guestDispatchSharesAReadonlyConfigurationSnapshot",
            "guestServeRejectsUncheckedDispatcherMethods",
            "acceptTimingSeparatesWaitingConsumerFromQueuedRequest",
        },
    ),
}
for name, (minimum_count, required_cases) in suites.items():
    suite = ElementTree.parse(reports / f"TEST-dev.oreslang.{name}.xml").getroot()
    if any(suite.attrib[key] != "0" for key in ("errors", "failures", "skipped")):
        sys.exit(f"{name} reported errors, failures, or skipped tests")
    # Surefire appends the invocation index and arguments to parameterized tests.
    cases = suite.findall("testcase")
    executed = {case.attrib["name"].split("(", 1)[0].split("[", 1)[0] for case in cases}
    if len(cases) != int(suite.attrib["tests"]):
        sys.exit(f"{name} reported an inconsistent test count")
    if int(suite.attrib["tests"]) < minimum_count or not required_cases <= executed:
        sys.exit(f"{name} did not execute the required tests")
    print(f"Compiler regression suite passed: {name} ({suite.attrib['tests']} tests)")
print("SPIN_SCALAR_REGISTERED_JVM_GUEST_PASS")
PY
fi
[[ -f "$src/target/classes/dev/oreslang/launcher/OresMain.class" && -s "$src/target/classpath.txt" ]] || exit 69
printf 'GUEST_RUNTIME=atto-source.graal\nSPEC_TARGET_HEAD=%s\nSPIN_TREE=%s\nCOMPILER_TREE=%s\n' "$spec" "$(git rev-parse 'HEAD^{tree}')" "$(git -C "$src" rev-parse 'HEAD^{tree}')"
"$java_bin" -version
mvn -version
sha256sum "$src/target/classes/dev/oreslang/launcher/OresMain.class" "$src/target/classpath.txt"
export SPIN_JAVA_CHECKOUT="$src" SPIN_JAVA_SHA="$pin" SPIN_JAVA_BIN="$java_bin"
exec bash "$root/scripts/check-portable-server.sh" java "$spin_sha" "$src" "$pin" "$root/scripts/adapters/java-candidate.sh"
