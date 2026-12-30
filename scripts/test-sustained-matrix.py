#!/usr/bin/env python3
"""Fail-closed parser and guest-receipt checks; not a substitute for live load."""
from importlib.machinery import SourceFileLoader
from pathlib import Path
import unittest

bench = SourceFileLoader("spin_matrix", str(Path(__file__).with_name("sustained-matrix.py"))).load_module()

class BenchContracts(unittest.TestCase):
    def test_canonical_fixture_has_two_pools_and_one_admission(self):
        self.assertEqual(bench.declared_limits(bench.FIXTURE.read_text()), (100, 10000))

    def test_reject_missing_or_unequal_pool_settings(self):
        with self.assertRaises(ValueError):
            bench.declared_limits("/* BENCHMARK_POOL */ 100")
        with self.assertRaises(ValueError):
            bench.declared_limits("/* BENCHMARK_POOL */ 100 /* BENCHMARK_POOL */ 128 /* BENCHMARK_ADMISSION */ 10000")

    def test_guest_counter_decoding(self):
        lines = ["9182", "POOL_COUNTERS", "2", "100", "101", "101", "0", "0",
                 "POOL_ROUTE_COUNTERS_V1", "2", "100", "0", "0", "101", "101", "0", "0"]
        self.assertEqual(bench.read_runtime_counters(lines), dict(
            created_shared=2, reused_shared=100, created_isolated=0, reused_isolated=0, accepted=101,
            completed=101, rejected=0, active_after_shutdown=0))
        with self.assertRaisesRegex(ValueError, "truncated"):
            bench.read_runtime_counters(lines[:-1])
        with self.assertRaisesRegex(ValueError, "duplicated"):
            bench.read_runtime_counters(lines + ["POOL_COUNTERS"])
        with self.assertRaisesRegex(ValueError, "duplicated"):
            bench.read_runtime_counters(lines + ["POOL_ROUTE_COUNTERS_V1"])
        bad = lines.copy()
        bad[2] = "3"
        with self.assertRaisesRegex(ValueError, "mismatch"):
            bench.read_runtime_counters(bad)
        with self.assertRaisesRegex(ValueError, "truncated"):
            bench.read_runtime_counters(lines[:8])

    def test_accept_exact_success_and_reuse(self):
        result = dict(attempts=100, successes=100, status={"200": 100},
                      errors={}, reused_connections=95, latency_samples=100,
                      latency_quantile_method="nearest_rank", p50_ms=1, p95_ms=2,
                      p99_ms=3, p999_ms=4)
        runtime = dict(created_shared=2, reused_shared=98, created_isolated=0, reused_isolated=0, accepted=101,
                       completed=101, rejected=0, active_after_shutdown=0)
        self.assertEqual(bench.violations(result, runtime, 100, "shared"), [])
        self.assertTrue(bench.violations({**result, "successes": 99}, runtime, 100, "shared"))
        for invalid in ({"latency_samples": 99}, {"latency_samples": True},
                        {"p999_ms": None}, {"p999_ms": float("nan")},
                        {"p999_ms": float("inf")}, {"p999_ms": 2},
                        {"p50_ms": -1}, {"latency_quantile_method": "unknown"}):
            self.assertTrue(bench.violations({**result, **invalid}, runtime, 100, "shared"), invalid)
        missing = {k: v for k, v in result.items() if k != "p999_ms"}
        self.assertTrue(bench.violations(missing, runtime, 100, "shared"))
        self.assertTrue(bench.violations({**result, "status": {"503": 100}}, runtime, 100, "shared"))
        self.assertTrue(bench.violations({**result, "reused_connections": 0}, runtime, 100, "shared"))
        for issue in ("reused_shared", "rejected", "active_after_shutdown"):
            changed = {**runtime, issue: 1 if issue != "reused_shared" else 0}
            self.assertTrue(bench.violations(result, changed, 100, "shared"), issue)
        self.assertTrue(bench.violations(result, {**runtime, "created_shared": 101}, 100, "shared"))
        self.assertTrue(bench.violations(result, {**runtime, "created_isolated": 1}, 100, "shared"))
        self.assertTrue(bench.violations(result, {**runtime, "completed": 100}, 100, "shared"))
        self.assertTrue(bench.violations(result, {**runtime, "reused_shared": 99}, 100, "shared"))
        self.assertTrue(bench.violations(result, {**runtime, "accepted": 102}, 100, "shared"))
        isolated = dict(runtime, created_shared=0, reused_shared=0, created_isolated=2, reused_isolated=98)
        self.assertEqual(bench.violations(result, isolated, 100, "isolated"), [])
        warmed = {**result, "warmup_requested_s": 1,
                  "warmup": dict(attempts=5, successes=5, errors={}, status={"200": 5})}
        lifetime = {**runtime, "accepted": 106, "completed": 106, "reused_shared": 103}
        self.assertEqual(bench.violations(warmed, lifetime, 100, "shared"), [])
        self.assertTrue(bench.violations(warmed, runtime, 100, "shared"))
        failed_warmup = {**warmed, "warmup": {**warmed["warmup"], "errors": {"TimeoutError": 1}}}
        self.assertTrue(bench.violations(failed_warmup, lifetime, 100, "shared"))

if __name__ == "__main__":
    unittest.main()
