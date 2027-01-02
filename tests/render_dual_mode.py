#!/usr/bin/env python3
"""Black-box candidate test: execute the real dual-mode HTML example, not a mock."""
import concurrent.futures
import html
import http.client
import os
from pathlib import Path
import queue
import subprocess
import tempfile
import threading
import urllib.parse

ROOT = Path(__file__).resolve().parents[1]


def expect(ok, why):
    if not ok:
        raise AssertionError(why)


def run():
    compiler = os.environ["ORESLANG_COMPILER"]
    with tempfile.TemporaryFile(mode="w+t") as errors:
        proc = subprocess.Popen(
            [compiler, "--platform=server", "--allow-net=127.0.0.1:0",
             str(ROOT / "examples/render.atto")],
            cwd=ROOT, text=True, stdout=subprocess.PIPE, stderr=errors)
        lines = queue.Queue()
        def read_stdout():
            for line in proc.stdout:
                lines.put(line.strip())
            lines.put(None)
        reader = threading.Thread(target=read_stdout, daemon=True)
        reader.start()
        try:
            expect(lines.get(timeout=int(os.environ.get("SPIN_GUEST_STARTUP_SECONDS", "30"))) == "SPIN_RENDER_READY", "guest readiness marker absent")
            announced_port = lines.get(timeout=5)
            expect(announced_port is not None and announced_port.isdecimal(), "guest listener port absent")
            port = int(announced_port)
            expect(0 < port <= 65535, "guest listener port out of range")
            expect(proc.poll() is None, "guest exited after readiness")
            def request(case):
                mode, name = case
                route = "/page" if mode == "isolated" else "/page/shared"
                query = urllib.parse.urlencode({"name": name})
                connection = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
                try:
                    connection.request("GET", route + "?" + query)
                    response = connection.getresponse()
                    body = response.read()
                    escaped = html.escape(name, quote=True).replace("&#x27;", "&#39;")
                    expected = ("<!doctype html><html><head><title>Spin SSR</title></head>"
                                "<body><main><h1>Hello from AttoLang</h1><p>" + escaped +
                                "</p></main></body></html>").encode("utf-8")
                    expect(response.status == 200, f"{mode}: non-200 status")
                    expect(response.getheader("X-Actor-Mode") == mode, f"{mode}: wrong actor mode")
                    expect(response.getheader("Content-Type") == "text/html; charset=utf-8",
                           f"{mode}: wrong content type")
                    expect(response.getheader("X-Content-Type-Options") == "nosniff",
                           f"{mode}: nosniff missing")
                    expect(body == expected, f"{mode}: escaped page or request identity differs")
                finally:
                    connection.close()
            cases = [(mode, f"{i} <script>&\"' é😀中 &amp;")
                     for i in range(16) for mode in ("shared", "isolated")]
            with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
                list(pool.map(request, cases))
            expect(proc.poll() is None, "guest exited during requests")
            print("SPIN_DUAL_RENDER_GUEST_PASS shared=16 isolated=16 exact_pages=32")
        except BaseException:
            errors.seek(0)
            print(errors.read())
            raise
        finally:
            # The example is an open-ended demo. This test does not claim
            # graceful retirement or state migration; it owns its subprocess.
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=5)
            reader.join(timeout=2)


if __name__ == "__main__":
    run()
