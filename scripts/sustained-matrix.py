#!/usr/bin/env python3
"""Execute real sustained HTTP/1.1 pooled-actor trials on one pinned Spin tree.

No generated or untracked Atto source: compile the canonical tracked fixture,
so the source checkout remains clean under Spin's fail-closed pin policy.
"""
import argparse
import asyncio
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import queue
import re
import subprocess
import sys
import threading
import time
from importlib.machinery import SourceFileLoader

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests/sustained-pool-server.atto"
sys.path.insert(0, str(ROOT / "scripts"))
client = SourceFileLoader("spin_sustained_client", str(ROOT / "scripts/sustained-client.py")).load_module()
from process_resources import ProcessSampler


def declared_limits(source):
    """Read *committed* capacities; reject missing/duplicated markers."""
    pools = re.findall(r"/\* BENCHMARK_POOL \*/\s*(\d+)", source)
    caps = re.findall(r"/\* BENCHMARK_ADMISSION \*/\s*(\d+)", source)
    if len(pools) != 2 or len(caps) != 1 or pools[0] != pools[1]:
        raise ValueError("canonical Atto fixture must contain two equal pools and one admission capacity")
    return int(pools[0]), int(caps[0])


def read_runtime_counters(output):
    """Validate distinct legacy and per-route receipts from one shutdown."""
    def receipt(marker, count):
        markers = [i for i, line in enumerate(output) if line == marker]
        if len(markers) != 1 or len(output) < markers[0] + count + 1:
            raise ValueError("missing, duplicated or truncated " + marker)
        values = output[markers[0] + 1:markers[0] + count + 1]
        if any(not re.fullmatch(r"[0-9]+", x) for x in values):
            raise ValueError("malformed numeric " + marker)
        return markers[0], list(map(int, values))
    old_pos, old = receipt("POOL_COUNTERS", 6)
    new_pos, values = receipt("POOL_ROUTE_COUNTERS_V1", 8)
    if new_pos != old_pos + 7:
        raise ValueError("unexpected receipt ordering")
    if old != [values[0] + values[2], values[1] + values[3], *values[4:]]:
        raise ValueError("aggregate/route receipt mismatch")
    keys = ("created_shared", "reused_shared", "created_isolated", "reused_isolated", "accepted", "completed", "rejected", "active_after_shutdown")
    return dict(zip(keys, values))

def violations(result, runtime, pool_size, mode):
    """Fail on actual HTTP errors, dishonest counting, or absent actor reuse."""
    failures = []
    if result.get("attempts", 0) < 2 or result["successes"] != result["attempts"]:
        failures.append("attempts and successes differ or too few requests")
    if result.get("errors") or result.get("status") != {"200": result["successes"]}:
        failures.append("invalid responses or non-200 HTTP status")
    # Latencies describe only successful measured responses, never warmup.
    samples = result.get("latency_samples")
    percentiles = [result.get(key) for key in ("p50_ms", "p95_ms", "p99_ms", "p999_ms")]
    if (type(samples) is not int or samples != result.get("successes")
            or result.get("latency_quantile_method") != "nearest_rank"
            or any(type(value) not in (int, float) or not math.isfinite(value) or value < 0
                   for value in percentiles)
            or percentiles != sorted(percentiles)):
        failures.append("missing or inconsistent measured latency receipt")
    warmup = result.get("warmup", {})
    warmup_successes = warmup.get("successes", 0)
    if ((result.get("warmup_requested_s", 0) and not warmup_successes)
            or warmup.get("attempts", 0) != warmup_successes or warmup.get("errors")
            or (warmup_successes and warmup.get("status") != {"200": warmup_successes})):
        failures.append("invalid warmup responses or non-200 HTTP status")
    if result.get("reused_connections", 0) <= 0:
        failures.append("no HTTP connection reuse measured")
    if runtime["active_after_shutdown"] != 0:
        failures.append("server retained active HTTP exchanges after shutdown")
    if runtime["rejected"] != 0:
        failures.append("server rejected HTTP admissions")
    # The fixture registers two separate handler pools. Only one is exercised
    # per trial; reject attributed reuse from the wrong actor kind.
    if not 1 <= runtime["created_" + mode] <= pool_size:
        failures.append("pooled actor creation out of bound for " + mode)
    if runtime["reused_" + mode] <= 0:
        failures.append("no guest pooled actor reuse observed for " + mode)
    other = "isolated" if mode == "shared" else "shared"
    if runtime["created_" + other] != 0 or runtime["reused_" + other] != 0:
        failures.append("unexercised actor pool unexpectedly received work")
    total_successes = warmup_successes + result["successes"]
    if runtime["accepted"] != total_successes + 1 or runtime["completed"] != runtime["accepted"]:
        failures.append("accepted/completed must account for every verified request and one stop exchange")
    if runtime["created_" + mode] + runtime["reused_" + mode] != total_successes:
        failures.append("actor creation and reuse must account for every verified request")
    return failures


def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args], text=True).strip()


def clean_checkout(path, expected):
    if Path(git(path, "rev-parse", "--show-toplevel")).resolve() != path.resolve():
        raise ValueError("checkout root required")
    if git(path, "rev-parse", "HEAD") != expected:
        raise ValueError("unexpected checkout HEAD")
    if git(path, "status", "--porcelain", "--untracked-files=all", "--ignore-submodules=none"):
        raise ValueError("dirty checkout")
    if any(line and not line.startswith(" ") for line in
           subprocess.check_output(["git", "-C", str(path), "submodule", "status", "--recursive"], text=True).splitlines()):
        raise ValueError("uninitialized or mismatched submodule")


def verify_sources(candidate=False, backend=None):
    """Select an explicit pin contract; never fall back after a failed check."""
    if backend:
        name, root, head, adapter = backend
        root = Path(root).resolve(strict=True)
        adapter = Path(adapter).resolve(strict=True)
        if not re.fullmatch(r"[0-9a-f]{40}", head):
            raise ValueError("full compiler revision required")
        clean_checkout(ROOT, git(ROOT, "rev-parse", "HEAD"))
        clean_checkout(root, head)
        if not adapter.is_file() or not os.access(adapter, os.X_OK):
            raise ValueError("reviewed executable server adapter required")
        return {
            "pin_contract": "explicit reviewed compiler and adapter",
            "backend": name,
            "spin_head": git(ROOT, "rev-parse", "HEAD"),
            "spin_tree": git(ROOT, "rev-parse", "HEAD^{tree}"),
            "compiler_head": head,
            "compiler_tree": git(root, "rev-parse", "HEAD^{tree}"),
            "adapter_sha256": hashlib.sha256(adapter.read_bytes()).hexdigest(),
            "router_head": git(ROOT / "dependencies/http-routing", "rev-parse", "HEAD"),
            "otel_head": git(ROOT / "dependencies/otel", "rev-parse", "HEAD"),
        }
    if candidate:
        java_dir = Path(os.environ["SPIN_JAVA_CHECKOUT"]).resolve(strict=True)
        pinfile = ROOT / "JAVA_SPEC_TIP_REF"
        if pinfile.is_symlink() or not pinfile.is_file():
            raise ValueError("invalid candidate pin file")
        pin = git(ROOT, "show", "HEAD:JAVA_SPEC_TIP_REF")
        if not re.fullmatch(r"[0-9a-f]{40}", pin) or os.environ["SPIN_JAVA_SHA"] != pin:
            raise ValueError("candidate compiler pin mismatch")
        blob = git(ROOT, "rev-parse", "HEAD:JAVA_SPEC_TIP_REF")
        if git(ROOT, "rev-parse", ":JAVA_SPEC_TIP_REF") != blob or git(ROOT, "hash-object", "--no-filters", str(pinfile)) != blob:
            raise ValueError("candidate pin differs from committed bytes")
        clean_checkout(ROOT, git(ROOT, "rev-parse", "HEAD"))
        clean_checkout(java_dir, pin)
        router = ROOT / "dependencies/http-routing"
        clean_checkout(router, git(ROOT, "rev-parse", "HEAD:dependencies/http-routing"))
        adapter = ROOT / "scripts/adapters/java-candidate.sh"
        if adapter.is_symlink() or not adapter.is_file() or not os.access(adapter, os.X_OK):
            raise ValueError("invalid candidate adapter")
        if git(ROOT, "hash-object", "--no-filters", str(adapter)) != git(ROOT, "rev-parse", "HEAD:scripts/adapters/java-candidate.sh"):
            raise ValueError("candidate adapter differs from committed bytes")
        if not (java_dir / "target/classes/dev/oreslang/launcher/OresMain.class").is_file() or not (java_dir / "target/classpath.txt").is_file():
            raise ValueError("candidate compiler must be built first")
    else:
        subprocess.run(["bash", str(ROOT / "scripts/check-pins.sh")], cwd=ROOT, check=True)
        java_dir = Path(os.environ["ORESLANG_SOURCE_DIR"]).resolve(strict=True)
    return {
        "pin_contract": "JAVA_SPEC_TIP_REF" if candidate else "SOURCE_REF",
        "spin_head": git(ROOT, "rev-parse", "HEAD"),
        "spin_tree": git(ROOT, "rev-parse", "HEAD^{tree}"),
        "java_head": git(java_dir, "rev-parse", "HEAD"),
        "router_head": git(ROOT / "dependencies/http-routing", "rev-parse", "HEAD"),
    }


async def stop_server(port):
    reader, writer = await asyncio.wait_for(
        asyncio.open_connection("127.0.0.1", port), timeout=5)
    try:
        writer.write(b"GET /__stop HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n")
        await asyncio.wait_for(writer.drain(), timeout=5)
        raw = await asyncio.wait_for(reader.read(), timeout=15)
        if not raw.startswith(b"HTTP/1.1 200"):
            raise RuntimeError("server graceful-stop HTTP reply was not 200")
    finally:
        writer.close()
        await writer.wait_closed()


def run_trial(args, concurrency, mode, env, output):
    tag = f"c{concurrency}-{mode}-pool{args.pool_size}"
    process = None
    lines = queue.Queue()
    stdout = []
    with (output / (tag + ".stderr.log")).open("w") as stderr:
        try:
            adapter = (args.backend[3] if args.backend else
                       str(ROOT / ("scripts/adapters/java-candidate.sh" if args.candidate_java else "scripts/compiler.sh")))
            startup_begin = time.monotonic()
            process = subprocess.Popen(
                [adapter, "--platform=server",
                 "--allow-net=127.0.0.1:0", str(FIXTURE)],
                cwd=ROOT, env=env, text=True, bufsize=1,
                stdout=subprocess.PIPE, stderr=stderr)
            def capture_stdout():
                for line in process.stdout:
                    item = line.strip()
                    stdout.append(item)
                    lines.put(item)
            thread = threading.Thread(target=capture_stdout, daemon=True)
            thread.start()
            deadline = time.monotonic() + 45
            while True:
                if time.monotonic() >= deadline:
                    raise TimeoutError("guest did not advertise port within 45s")
                try:
                    msg = lines.get(timeout=.5)
                    if re.fullmatch(r"\d+", msg):
                        port = int(msg)
                        if not 1 <= port <= 65535:
                            raise RuntimeError("guest advertised invalid TCP port")
                        break
                except queue.Empty:
                    if process.poll() is not None:
                        raise RuntimeError("guest exited before port announcement")
                    if time.monotonic() >= deadline:
                        raise TimeoutError("guest did not advertise port within 45s")
            startup_s = time.monotonic() - startup_begin
            async def measure():
                sampler = ProcessSampler(process.pid, interval_s=2.0)
                sampler.start()
                try:
                    options = argparse.Namespace(
                        host="127.0.0.1", port=port, path="/pooled/" + mode,
                        mode=mode, concurrency=concurrency,
                        duration=args.duration, warmup=args.warmup, timeout=30)
                    result = await client.benchmark(options)
                finally:
                    resources = sampler.finish()
                    (output / (tag + ".resources.json")).write_text(json.dumps(resources, indent=2) + "\n")
                result["startup_s"] = startup_s
                (output / (tag + ".json")).write_text(json.dumps(result, indent=2) + "\n")
                await stop_server(port)
                return result
            result = asyncio.run(measure())
            process.wait(timeout=30)
            thread.join(timeout=3)
            if process.returncode != 0:
                raise RuntimeError(f"guest exited {process.returncode}")
            if not args.backend or args.backend[0] == "java":
                stderr.flush()
                log = (output / (tag + ".stderr.log")).read_text(errors="replace")
                if "fallback runtime that does not support runtime compilation" in log:
                    raise RuntimeError("Java trial used Truffle interpreter fallback")
            runtime = read_runtime_counters(stdout)
            (output / (tag + ".runtime.json")).write_text(json.dumps(runtime, indent=2) + "\n")
            failed = violations(result, runtime, args.pool_size, mode)
            if failed:
                raise AssertionError("; ".join(failed))
            print(json.dumps({"tag": tag, "result": "PASS", "attempts": result["attempts"],
                              "successes": result["successes"], "warmup": result["warmup"],
                              "successful_rps": result["successful_rps"], "p50_ms": result["p50_ms"],
                              "p95_ms": result["p95_ms"], "p99_ms": result["p99_ms"],
                              "p999_ms": result["p999_ms"], "latency_samples": result["latency_samples"],
                              "startup_s": result["startup_s"],
                              "runtime": runtime}), flush=True)
        finally:
            (output / (tag + ".stdout.log")).write_text("\n".join(stdout) + "\n")
            if process and process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--concurrency", default="100,1000,10000")
    parser.add_argument("--modes", nargs="+", choices=("shared", "isolated"), default=["shared", "isolated"])
    parser.add_argument("--duration", type=float, default=180.0)
    parser.add_argument("--warmup", type=float, default=0.0)
    parser.add_argument("--pool-size", type=int, default=100)
    parser.add_argument("--capacity", type=int, default=10000)
    backend_mode = parser.add_mutually_exclusive_group()
    backend_mode.add_argument("--candidate-java", action="store_true", help="use the separately pinned Java candidate adapter, not historical SOURCE_REF")
    backend_mode.add_argument("--backend", nargs=4, metavar=("NAME", "ROOT", "SHA", "ADAPTER"),
                              help="run a reviewed portable server adapter for an exact compiler revision")
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    try:
        concurrencies = [int(x) for x in args.concurrency.split(",")]
    except ValueError:
        parser.error("concurrency must be a comma-separated list of integers")
    if not math.isfinite(args.duration) or args.duration <= 0 or not concurrencies or len(set(concurrencies)) != len(concurrencies):
        parser.error("duration and unique concurrency values are required")
    if not math.isfinite(args.warmup) or args.warmup < 0:
        parser.error("warmup must be finite and nonnegative")
    if any(n < 1 or n > 10000 or n > args.capacity for n in concurrencies):
        parser.error("concurrency must be 1..10000 and no greater than admission capacity")
    if args.out.resolve().is_relative_to(ROOT.resolve()):
        parser.error("outputs must be outside source Git checkout")
    pool, capacity = declared_limits(FIXTURE.read_text())
    if args.pool_size != pool or args.capacity != capacity:
        parser.error("options must match tracked Atto fixture; edit/commit fixture and rerun exact-head CI to change limits")
    if args.backend:
        name, root, sha, adapter = args.backend
        if name not in {"java", "llvm", "net", "cranelift"}:
            parser.error("unknown parity backend")
        args.backend = (name, str(Path(root).resolve()), sha, str(Path(adapter).resolve()))
    pins = verify_sources(args.candidate_java, args.backend)
    args.out.mkdir(parents=True, exist_ok=False)
    env = os.environ.copy()
    java_bin = env.get("SPIN_JAVA_BIN" if args.candidate_java or args.backend else "ORES_JAVA", "java")
    java_trial = not args.backend or args.backend[0] == "java"
    if java_trial:
        env["JAVA_TOOL_OPTIONS"] = env.get("JAVA_TOOL_OPTIONS", "") + \
            " -Xms256m -Xmx3g -Djdk.httpserver.maxConnections=20000 -Dsun.net.httpserver.maxIdleConnections=20000"
    metadata = {
        **pins,
        "fixture_sha256": hashlib.sha256(FIXTURE.read_bytes()).hexdigest(),
        "client_sha256": hashlib.sha256((ROOT / "scripts/sustained-client.py").read_bytes()).hexdigest(),
        "config": {"duration_s": args.duration, "warmup_s": args.warmup, "concurrencies": concurrencies,
                   "modes": args.modes, "pool_size": pool, "capacity": capacity},
        "host": {"os": platform.system(), "release": platform.release(), "arch": platform.machine()},
        "scope": "pinned compiled guest and closed-loop verifier on one host",
        "java_version": subprocess.check_output(
            [java_bin, "-version"], stderr=subprocess.STDOUT, text=True
        ).strip() if java_trial else None,
        "java_options": env.get("JAVA_TOOL_OPTIONS") if java_trial else None
    }
    (args.out / "metadata.json").write_text(json.dumps(metadata, indent=2) + "\n")
    failed = []
    for concurrency in concurrencies:
        for mode in args.modes:
            try:
                run_trial(args, concurrency, mode, env, args.out)
            except Exception as exc:
                failed.append(f"c{concurrency}-{mode}: {type(exc).__name__}: {exc}")
                print(failed[-1], file=sys.stderr, flush=True)
    if verify_sources(args.candidate_java, args.backend) != pins:
        failed.append("source provenance changed during trials")
    (args.out / "validation.json").write_text(json.dumps({"pass": not failed, "violations": failed}, indent=2) + "\n")
    if failed:
        raise SystemExit(1)
    print("SPIN_SUSTAINED_REAL_GUEST_PASS", flush=True)


if __name__ == "__main__":
    main()
