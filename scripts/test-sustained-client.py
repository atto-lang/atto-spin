#!/usr/bin/env python3
import asyncio
import argparse
import importlib.machinery
from pathlib import Path
import unittest

client=importlib.machinery.SourceFileLoader("spin_sustained",str(Path(__file__).with_name("sustained-client.py"))).load_module()

class SustainedTests(unittest.IsolatedAsyncioTestCase):
    def test_nearest_rank_tail(self):
        values = list(range(1, 1001))
        self.assertEqual(client.quantile(values, .99), 990)
        self.assertEqual(client.quantile(values, .999), 999)
        self.assertEqual(client.quantile([7], .999), 7)
        self.assertIsNone(client.quantile([], .999))

    async def test_keep_alive_validates_many_responses_without_reconnecting(self):
        sockets=0
        calls=0
        async def serve(reader,writer):
            nonlocal sockets,calls
            sockets+=1
            try:
                while True:
                    try:await reader.readuntil(b"\r\n\r\n")
                    except asyncio.IncompleteReadError:break
                    calls+=1
                    writer.write(b"HTTP/1.1 200 OK\r\nContent-Length: 3\r\nX-Actor-Mode: shared\r\nX-Work-Verified: 1\r\n\r\nok\n")
                    await writer.drain()
            finally:
                writer.close()
        server=await asyncio.start_server(serve,"127.0.0.1",0)
        try:
            args=argparse.Namespace(host="127.0.0.1",port=server.sockets[0].getsockname()[1],
                                    path="/shared",mode="shared",concurrency=3,duration=0.25,warmup=0.1,timeout=2)
            result=await client.benchmark(args)
            self.assertEqual(result["errors"],{})
            self.assertEqual(result["successes"] + result["warmup"]["successes"],calls)
            self.assertEqual(result["attempts"],result["successes"])
            self.assertEqual(result["latency_samples"], result["successes"])
            self.assertEqual(result["latency_quantile_method"], "nearest_rank")
            self.assertLessEqual(result["p99_ms"], result["p999_ms"])
            self.assertGreater(result["warmup"]["successes"],0)
            self.assertEqual(result["warmup"]["attempts"],result["warmup"]["successes"])
            self.assertEqual(result["connections"],0)
            self.assertGreater(calls,3)
            self.assertEqual(sockets,3)
            self.assertGreater(result["reused_connections"],0)
        finally:
            server.close();await server.wait_closed()

if __name__=="__main__":unittest.main()
