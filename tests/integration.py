#!/usr/bin/env python3
"""Black-box HTTP checks against native Oreslang actors; no simulated compiler."""
import argparse, contextlib, concurrent.futures, http.client, json, os, pathlib, queue, socket, subprocess, tempfile, threading, time
import transport_security

ROOT = pathlib.Path(__file__).resolve().parents[1]
COMPILER = os.environ.get('ORESLANG_COMPILER', 'oreslang-compiler')

# Exact expected acceptance receipt after the independently merged terminal
# middleware tests on merged Spin #35 (116 functional, 8 original wire), plus PR #41's 3 outcome checks
# and 7 dot-segment checks; 25 expanded wire.
EXPECTED_FUNCTIONAL_CHECKS = 126
EXPECTED_RAW_WIRE_CHECKS = 25

def require_condition(ok, label):
    if not ok: raise AssertionError(label)

def verify_guest_receipt(total_checks, raw_wire_checks):
    if raw_wire_checks != EXPECTED_RAW_WIRE_CHECKS:
        raise AssertionError(f'raw-wire checks {raw_wire_checks} != {EXPECTED_RAW_WIRE_CHECKS}')
    functional_checks = total_checks - raw_wire_checks
    if functional_checks != EXPECTED_FUNCTIONAL_CHECKS:
        raise AssertionError(f'functional checks {functional_checks} != {EXPECTED_FUNCTIONAL_CHECKS}')
    return {'checks': total_checks, 'functional_checks': functional_checks,
            'raw_wire_checks': raw_wire_checks}

def main():
    subprocess.run([COMPILER, '--check', '--platform=server', str(ROOT/'tests/server.atto')], check=True, cwd=ROOT)
    with subprocess.Popen([COMPILER, '--platform=server', '--allow-net=127.0.0.1:0', str(ROOT/'tests/server.atto')], cwd=ROOT,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as server:
        lines, errors = queue.Queue(), []
        threading.Thread(target=lambda: [lines.put(line.strip()) for line in server.stdout], daemon=True).start()
        threading.Thread(target=lambda: [errors.append(line) for line in server.stderr], daemon=True).start()
        try:
            if lines.get(timeout=int(os.environ.get("SPIN_GUEST_STARTUP_SECONDS", "15"))) != 'true':
                raise AssertionError('builder must reject a second build')
            port = int(lines.get(timeout=5))
            def req(path, method='GET', body=None, headers=None, connection=None):
                conn = connection or http.client.HTTPConnection('127.0.0.1', port, timeout=8)
                try:
                    conn.request(method, path, body=body, headers=headers or {})
                    response = conn.getresponse()
                    return response.status, dict((k.lower(), v) for k,v in response.getheaders()), response.read()
                finally:
                    if connection is None: conn.close()
            checks = 0
            def check(ok, label):
                nonlocal checks
                require_condition(ok, label)
                checks += 1
            status, headers, body = req('/shared')
            check((status, body, headers['x-actor-mode']) == (200,b'shared','shared'), 'shared route')
            check(headers['x-spin'] == 'test' and len(headers['x-request-id']) == 36, 'middleware and request ID')
            check(headers.get('x-spin-second-hook') == 'yes', 'normal request reaches second middleware')
            status, headers, body = req('/private')
            check((status, body, headers.get('x-actor-mode')) == (200, b'private', 'isolated'), 'isolated route and mode')
            check(req('/echo', 'POST', 'private-body')[2] == b'private-body', 'body and helper Future flattening')
            check(req('/binary', 'POST', bytes(range(256)))[2] == bytes(range(256)), 'binary body and response streaming')
            check(req('/users/a%2Fb?q=a+b', headers={'Cookie':'session=abc'})[2] == b'a/b|a b|abc', 'captures/query/cookies')
            check(req('/files/a%2Fb/c')[2] == b'a/b|c', 'wildcard preserves encoded slash')
            check(req('/shared/')[0] == 404, 'strict trailing slash')
            check(req('/shared//')[0] == 404, 'strict repeated slash')
            check(req('/missing')[0] == 404, 'not found')
            check(req('/missing')[1].get('x-route-outcome') == 'spin.404',
                  '404 outcome is available before middleware')
            check(req('/shared', 'POST')[1].get('x-route-outcome') == 'spin.405',
                  '405 outcome is available before middleware')
            check(req('/shared', 'OPTIONS')[1].get('x-route-outcome') == 'spin.204',
                  'automatic OPTIONS outcome is available before middleware')
            for method in ('GET','POST','OPTIONS'):
                path = '/missing' if method == 'GET' else '/shared'
                check(req(path, method)[1].get('x-spin-responder') == 'actor', 'framework reply owns exchange in actor')
            for value in ('first','second','first'):
                response = req('/users/alice?q='+value, headers={'Cookie':'session='+value})
                check(response[2] == ('alice|'+value+'|'+value).encode(), 'repeated route retains no request query/cookie state')
            for index in range(40):
                check(req('/users/user'+str(index)+'?q=q', headers={'Cookie':'session=v'})[2] == ('user'+str(index)+'|q|v').encode(), 'distinct requests preserve path captures')
            check(req('/shared')[0] == 200, 'literal route still responds after dynamic requests')
            check(req('/shared', headers={'X-Fail':'yes'})[0] == 500, 'middleware failure contained')
            check(req('/shared')[0] == 200, 'supervisor survives middleware failure')
            # A middleware return value does not restore an already moved
            # exchange capability. Terminal paths must not invoke later hooks.
            status, headers, body = req('/shared', headers={'X-Stop-Without-Response':'yes'})
            check(status == 500 and body == b'Internal Server Error' and
                  headers.get('x-spin-responder') == 'actor' and
                  'x-spin-second-hook' not in headers,
                  'abandoned middleware fails closed without running later hooks')
            check(req('/missing', headers={'X-Stop-Without-Response':'yes'})[0] == 500,
                  'unmatched route cannot be stranded by middleware')
            for path, method in (('/shared', 'GET'), ('/missing', 'GET'),
                                 ('/shared', 'POST'), ('/shared', 'OPTIONS'),
                                 ('/auth', 'GET')):
                status, headers, body = req(path, method, headers={'X-Respond-And-Continue':'yes'})
                check(status == 403 and body == b'middleware response' and
                      headers.get('x-spin-responder') != 'actor' and
                      'x-spin-second-hook' not in headers,
                      'middleware transfer terminates dispatch for '+method+' '+path)
            for method in ('POST', 'OPTIONS'):
                status, headers, body = req('/shared', method, headers={'X-Stop-Without-Response':'yes'})
                check(status == 500 and body == b'Internal Server Error' and
                      headers.get('x-spin-responder') == 'actor' and
                      'x-spin-second-hook' not in headers,
                      'abandoned middleware blocks method fallback: '+method)
            status, headers, body = req('/shared', 'HEAD',
                                        headers={'X-Stop-Without-Response':'yes'})
            check(status == 500 and body == b'' and headers.get('x-spin-responder') == 'actor' and
                  'x-spin-second-hook' not in headers,
                  'abandoned HEAD request suppresses response body')
            with contextlib.closing(http.client.HTTPConnection('127.0.0.1', port, timeout=8)) as conn:
                check(req('/shared', headers={'X-Respond-And-Continue':'yes'}, connection=conn)[0] == 403,
                      'middleware transfer on keepalive connection')
                check(req('/shared', connection=conn)[0] == 200,
                      'same keepalive connection remains usable afterward')
            check(req('/shared')[0] == 200, 'supervisor recovers after terminal middleware paths')
            status, headers, _ = req('/shared', 'POST')
            check(status == 405 and headers['allow'] == 'GET, HEAD, OPTIONS', 'method not allowed')
            status, headers, body = req('/shared', 'HEAD')
            check(status == 200 and body == b'' and headers['content-length'] == '6', 'HEAD suppression')
            status, headers, body = req('/shared', 'OPTIONS', headers={'Origin':'https://example.test'})
            check(status == 204 and headers['allow'] == 'GET, HEAD, OPTIONS' and headers['access-control-allow-origin'] == 'https://example.test', 'OPTIONS and middleware')
            unauthorized_status, unauthorized_headers, _ = req('/auth')
            authorized_status, authorized_headers, _ = req('/auth', headers={'Authorization':'Bearer test'})
            check(unauthorized_status == 401 and 'x-spin-second-hook' not in unauthorized_headers and
                  authorized_status == 200 and authorized_headers.get('x-spin-second-hook') == 'yes',
                  'terminal auth denial skips subsequent hook, accepted auth reaches it')
            check(req('/stream')[2] == b'data: one\n\ndata: two\n\n', 'response streaming')
            check(req('/stream', 'HEAD')[2] == b'', 'HEAD suppresses streamed writes')
            check(req('/echo', 'POST', 'x'*2048)[0] == 413, 'body limit')
            check(req('/echo', 'POST', iter([b'a'*600,b'b'*600]))[0] == 413, 'chunked body limit')
            check(req('/users/%C0%AF')[0] == 400, 'invalid UTF-8 path')
            # Every backend refuses decoded dot segments before middleware or
            # a handler sees them, whether its transport or Spin does it.
            for path in ('/users/..', '/users/%2e%2e', '/users/.%2E', '/files/a/%2E%2E/b', '/./shared', '/shared/%2e'):
                status, headers, body = req(path)
                check(status == 400 and 'x-spin' not in headers and 'x-actor-mode' not in headers,
                      'decoded dot segment is refused before middleware: '+path)
            check(req('/users/...?q=q', headers={'Cookie':'session=v'})[2] == b'...|q|v', 'three dots are an ordinary segment')
            raw_wire_checks = transport_security.run(port)
            checks += raw_wire_checks  # actual socket probes, not simulated compiler
            check(req('/crash')[0] == 500, 'actor crash cleanup')
            check(req('/startup-failure')[0] == 500, 'actor startup failure cleanup')
            check(req('/timeout')[0] == 504, 'deadline cleanup')
            with contextlib.closing(http.client.HTTPConnection('127.0.0.1', port, timeout=8)) as conn:
                for path in ['/shared','/private','/shared']:
                    check(req(path, connection=conn)[0] == 200, 'keep-alive across actor kinds')
            with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
                results = list(pool.map(lambda i: req('/shared' if i%2 == 0 else '/private'), range(80)))
            check(all(r[0] == 200 for r in results), 'concurrent mixed actor requests')
            ids = [r[1]['x-request-id'] for r in results if 'x-request-id' in r[1]]
            check(len(ids) == len(set(ids)), 'fresh request actor identities')
            # Hold all admission slots with live actors. Additional requests must fail promptly.
            with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
                held = [pool.submit(req, '/timeout') for _ in range(16)]
                time.sleep(0.2)
                check(req('/shared')[0] == 503, 'bounded overload')
                check(all(f.result()[0] == 504 for f in held), 'deadline releases every admission slot')
            check(req('/shared')[0] == 200, 'recovery after overload')
            for _ in range(16): check(req('/linger')[0] == 200, 'response before actor end')
            check(req('/shared')[0] == 503, 'completed response retains actor admission')
            time.sleep(2.1)
            check(req('/shared')[0] == 200, 'deadline retires actors that omit self.end')
            # Client disconnect must not poison the listener; deadline closes abandoned work.
            abandoned = socket.create_connection(('127.0.0.1',port))
            abandoned.sendall(b'POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 100\r\n\r\nx')
            abandoned.close()
            check(req('/shared')[0] == 200, 'recovery after disconnect')
            check(req('/linger')[0] == 200, 'live actor before shutdown')
            check(req('/__stop')[0] == 200, 'graceful shutdown request')
            server.wait(timeout=10)
            check(server.returncode == 0, 'clean process exit: '+''.join(errors[-20:]))
            check(lines.get(timeout=5) == '0', 'zero active exchanges after shutdown')
            receipt = verify_guest_receipt(checks, raw_wire_checks)
            print(json.dumps({**receipt, 'result':'PASS'}))
        except Exception:
            print(''.join(errors[-50:]))
            raise
        finally:
            if server.poll() is None:
                server.terminate()
                try: server.wait(timeout=5)
                except subprocess.TimeoutExpired: server.kill(); server.wait()

def concurrent_profile():
    fixture = ROOT / 'tests/profiled-concurrent-server.atto'
    command = [COMPILER, '--platform=server', '--allow-net=127.0.0.1:0', str(fixture)]
    with tempfile.TemporaryFile(mode='w+') as errors, subprocess.Popen(
            command, cwd=ROOT, stdout=subprocess.PIPE, stderr=errors, text=True) as server:
        lines, port_line = [], queue.Queue()

        def collect():
            for line in server.stdout:
                lines.append(line.strip())
                if len(lines) == 1:
                    port_line.put(lines[0])
            if not lines:
                port_line.put(None)

        reader = threading.Thread(target=collect, daemon=True)
        reader.start()
        try:
            port = int(port_line.get(timeout=int(os.environ.get("SPIN_GUEST_STARTUP_SECONDS", "20"))))

            def request(path):
                with contextlib.closing(http.client.HTTPConnection('127.0.0.1', port, timeout=8)) as conn:
                    conn.request('GET', path, headers={'X-Profile': 'yes'})
                    response = conn.getresponse()
                    return response.status, response.getheader('X-Actor-Mode'), response.read()

            modes = ['shared', 'isolated'] * 16
            with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
                replies = list(pool.map(request, ['/' + mode for mode in modes]))
            for mode, reply in zip(modes, replies):
                if reply != (200, mode, b'ok\n'):
                    raise AssertionError(f'unexpected {mode} response {reply!r}')
            if request('/__stop') != (200, None, b'stop'):
                raise AssertionError('concurrent fixture did not acknowledge shutdown')
            if server.wait(timeout=12) != 0:
                raise AssertionError(f'concurrent fixture exited with {server.returncode}')
            reader.join(timeout=2)
            start = lines.index('SERVER_COUNTERS') + 1
            counters = tuple(map(int, lines[start:start + 5]))
            accepted, rejected, completed, active, peak = counters
            expected = len(modes) + 1  # Include the shutdown exchange.
            if counters[:4] != (expected, 0, expected, 0) or not 2 <= peak <= accepted:
                raise AssertionError(f'unexpected concurrent fixture counters {counters}')
            records = [json.loads(line) for line in lines if line.startswith('{')]
            routed = sum(record.get('name') == 'routing.dispatch' for record in records)
            if routed != len(modes):
                raise AssertionError(f'expected {len(modes)} routing samples, got {routed}')
            print(json.dumps({'fixture': fixture.name, 'shared': modes.count('shared'),
                              'isolated': modes.count('isolated'),
                              'accepted': accepted, 'completed': completed, 'active': active,
                              'peak_active': peak, 'routing_samples': routed, 'result': 'PASS'}))
        except Exception:
            errors.seek(0)
            print(errors.read()[-16000:])
            raise
        finally:
            if server.poll() is None:
                server.terminate()
                try:
                    server.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--concurrent-profile', action='store_true')
    args = parser.parse_args()
    if args.concurrent_profile:
        concurrent_profile()
    else:
        main()
