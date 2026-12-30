"""Compile a real Spin call and three single-change negative controls."""
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CALL = 'spin.text(take! request, 200, body);'


def check(adapter, path, source, expected=None):
    path.write_text(source, encoding="utf-8")
    result = subprocess.run(
        [adapter, "--check", "--platform=server", str(path)],
        capture_output=True, text=True, timeout=90
    )
    if expected is None:
        if result.returncode:
            raise RuntimeError(f"valid transfer rejected\n{result.stderr}")
    elif result.returncode != 1 or not re.search(expected, result.stderr):
        raise RuntimeError(f"expected {expected!r}, got exit {result.returncode}\n{result.stderr}")


def main(adapter):
    original = (ROOT / "examples/mixed.atto").read_text(encoding="utf-8")
    if original.count(CALL) != 1:
        raise RuntimeError("expected one isolated echo response transfer")
    # Mutate a private copy, keeping the original checkout clean. Check the
    # positive control on this same package graph before checking diagnostics.
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp).resolve()
        for package in (Path("."), Path("dependencies/http-routing"), Path("dependencies/otel")):
            target = root / package
            target.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / package / ".atto.pkg.toml", target)
            shutil.copytree(ROOT / package / "src", target / "src")
        path = root / "examples/mixed.atto"
        path.parent.mkdir()
        check(adapter, path, original)
        check(adapter, path, original.replace(CALL, CALL.replace("take!", "mut")),
              r"\bE_CALLSITE_MUT_REQUIRES_BORROW\b")
        check(adapter, path, original.replace(CALL, CALL.replace("take!", "borrow!")),
              r"cannot consume (?:an exclusive loan|a borrowed value)|NET_NOMINAL_OWNERSHIP: .*consuming position requires")
        check(adapter, path, original.replace(CALL, CALL + '\n    request.set_header("X-Late", "invalid");'),
              r"E_MOVED: use of moved value 'request'|use after move: request\b|NET_NOMINAL_MOVED: .*owner request has already moved")
    print("SPIN_RESPONSE_OWNERSHIP_PASS transferred=1 borrowed_rejected=1 reuse_rejected=1 callsite_mut_rejected=1")


if __name__ == "__main__":
    main(sys.argv[1])
