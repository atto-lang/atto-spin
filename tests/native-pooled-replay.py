#!/usr/bin/env python3
"""Fixed-workload socket checks for the actual profiled and sustained actor pools."""
import concurrent.futures
import contextlib
import http.client
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
COMPILER = os.environ['ORESLANG_COMPILER']


def request(port, path, *, profile=False):
    with contextlib.closing(http.client.HTTPConnection('127.0.0.1', port, timeout=15)) as connection:
        connection.request('GET', path, headers={'X-Profile': 'yes'} if profile else {})
        response = connection.getresponse()
        return response.status, dict((name.lower(), value) for name, value in response.getheaders()), response.read()


def counters(lines, marker, count):
    if lines.count(marker) != 1:
        raise AssertionError(f'Expected exactly one {marker} receipt')
    start = lines.index(marker) + 1
    return tuple(map(int, lines[start:start + count]))


@contextlib.contextmanager
def fixture(name):
    with tempfile.TemporaryDirectory(prefix='spin-native-pool-') as temp:
        folder = Path(temp)
        stdout = folder / 'stdout.log'
        stderr = folder / 'stderr.log'
        command = [COMPILER, '--platform=server', '--allow-net=127.0.0.1:0', str(ROOT / 'tests' / name)]
        with stdout.open('w') as output, stderr.open('w') as errors:
            guest = subprocess.Popen(command, cwd=ROOT, stdout=output, stderr=errors, text=True)
            try:
                deadline = time.monotonic() + 45
                while True:
                    # Wait for the newline: a prefix of the port is also digits.
                    first, newline, _ = stdout.read_text().partition('\n')
                    if newline and first.strip().isdigit():
                        port = int(first)
                        if not 0 < port <= 65535:
                            raise AssertionError('Invalid guest listener port')
                        break
                    if guest.poll() is not None or time.monotonic() >= deadline:
                        raise AssertionError(f'Guest listener did not start: {name}')
                    time.sleep(0.05)
                yield guest, folder, port
            except Exception:
                print(stdout.read_text()[-12000:])
                print(stderr.read_text()[-12000:])
                raise
            finally:
                if guest.poll() is None:
                    guest.terminate()
                    try:
                        guest.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        guest.kill()
                        guest.wait(timeout=5)


def complete(guest, folder, port):
    status, _, body = request(port, '/__stop')
    if (status, body) != (200, b'stop') or guest.wait(timeout=20) != 0:
        raise AssertionError('Guest did not acknowledge and complete shutdown')
    return (folder / 'stdout.log').read_text().splitlines()


def profile_pool():
    with fixture('profiled-pooled-server.atto') as (guest, folder, port):
        # Twice the pool size per mode, so fresh actors per request would show
        # 64 identities and exceed the bound of 32.
        per_mode = 64
        modes = ['shared', 'isolated'] * per_mode
        with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
            responses = list(pool.map(lambda mode: request(port, '/' + mode, profile=True), modes))
        workers = {mode: set() for mode in set(modes)}
        first_uses = dict.fromkeys(workers, 0)
        for mode, (status, headers, body) in zip(modes, responses):
            if (status, headers.get('x-actor-mode'), body) != (200, mode, b'ok\n'):
                raise AssertionError(f'Unexpected profiled {mode} response')
            worker = headers.get('x-worker')
            if not worker or headers.get('x-reused') not in ('yes', 'no'):
                raise AssertionError('Missing actual pooled actor identity or reuse flag')
            workers[mode].add(worker)
            first_uses[mode] += headers['x-reused'] == 'no'
        if any(not 1 <= len(identities) <= 32 for identities in workers.values()):
            raise AssertionError('Profiled actor pool exceeded its configured ownership bound')
        if any(first_uses[mode] != len(identities) for mode, identities in workers.items()):
            raise AssertionError('Each pooled actor must report exactly one first use')
        if workers['shared'] & workers['isolated']:
            raise AssertionError('Cross-domain pooled actor identity collision')
        lines = complete(guest, folder, port)
        accepted, rejected, completed, active, peak = counters(lines, 'SERVER_COUNTERS', 5)
        if (accepted, rejected, completed, active) != (len(modes) + 1, 0, len(modes) + 1, 0) or not 2 <= peak <= accepted:
            raise AssertionError('Unexpected profiled pool retirement counters')
        # Reuse the original telemetry oracle: every sampled request must have
        # all 11 timing phases and the exact pre-dispatch timing decomposition.
        (folder / 'result.json').write_text(json.dumps({'sampled_requests': len(modes), 'profile_schema': 2}))
        spec = importlib.util.spec_from_file_location('spin_profile', ROOT / 'scripts/summarize-profile.py')
        summary = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(summary)
        phases = summary.summarize(folder)
        for phase in ('routing.dispatch', 'actor.prepare', 'response.await'):
            if phases['warm.' + phase]['count'] != len(modes):
                raise AssertionError(f'Incomplete {phase} samples')
        print(json.dumps({'fixture': 'profiled-pooled-server.atto', 'responses': len(modes),
                          'samples': phases['warm.routing.dispatch']['count'],
                          'accepted': accepted, 'completed': completed, 'active': active, 'result': 'PASS'}))


def sustained_pool():
    with fixture('sustained-pool-server.atto') as (guest, folder, port):
        routes = ['/fresh/shared', '/pooled/shared', '/fresh/isolated', '/pooled/isolated'] * 120
        start = time.monotonic()
        with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
            responses = list(pool.map(lambda route: request(port, route), routes))
        elapsed = time.monotonic() - start
        for route, (status, headers, body) in zip(routes, responses):
            mode = route.rsplit('/', 1)[1]
            if (status, headers.get('x-work-verified'), headers.get('x-actor-mode'), body) != (200, '1', mode, b'ok\n'):
                raise AssertionError(f'Unexpected sustained {route} response')
        lines = complete(guest, folder, port)
        expected = (100, 20, 100, 20, 481, 481, 0, 0)
        actual = counters(lines, 'POOL_ROUTE_COUNTERS_V1', len(expected))
        if actual != expected:
            raise AssertionError(f'Unexpected pooled route counters {actual}, expected {expected}')
        print(json.dumps({'fixture': 'sustained-pool-server.atto', 'responses': len(routes),
                          'elapsed_seconds': elapsed, 'shared_created': actual[0], 'shared_reused': actual[1],
                          'isolated_created': actual[2], 'isolated_reused': actual[3], 'accepted': actual[4],
                          'completed': actual[5], 'rejected': actual[6], 'active': actual[7], 'result': 'PASS'}))


if __name__ == '__main__':
    profile_pool()
    sustained_pool()
