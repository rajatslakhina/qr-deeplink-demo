"""Tests for Scripts/server.py. Run: python3 -m unittest Server/test_server.py"""
import hashlib
import hmac
import importlib.util
import json
import os
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TMP = tempfile.mkdtemp()
RECEIVED = []


class Hook(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        RECEIVED.append((body, self.headers["X-QRDemo-Signature"]))
        self.send_response(204)
        self.end_headers()

    def log_message(self, *args):
        pass


hook_server = HTTPServer(("127.0.0.1", 0), Hook)
threading.Thread(target=hook_server.serve_forever, daemon=True).start()
Path(TMP, "webhooks.json").write_text(json.dumps([{"url": f"http://127.0.0.1:{hook_server.server_port}/hook", "secret": "s3cret"}]))
os.environ["QRDEMO_DB"] = str(Path(TMP, "events.db"))
os.environ["QRDEMO_WEBHOOKS"] = str(Path(TMP, "webhooks.json"))

spec = importlib.util.spec_from_file_location("server", ROOT / "Scripts" / "server.py")
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)
server.Handler.log_message = lambda *args: None
app = server.serve(0)
threading.Thread(target=app.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{app.server_port}"
INSTALL = "0b7d3c1e-9a52-4b1f-8f1e-2a6f3c9d4e10"


def get(path):
    with urllib.request.urlopen(BASE + path, timeout=5) as response:
        return response.status, response.read()


def post(body, raw=None):
    data = raw if raw is not None else json.dumps(body).encode()
    request = urllib.request.Request(BASE + "/api/events", data=data, method="POST", headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=5) as response:
            return response.status, json.loads(response.read())
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read())


def wait_for_hooks(count):
    deadline = time.time() + 5
    while len(RECEIVED) < count and time.time() < deadline:
        time.sleep(0.05)


class ServerTests(unittest.TestCase):
    def test_full_funnel_is_counted_and_matched(self):
        status, _ = get("/qr/funnel-1")
        self.assertEqual(status, 200)
        self.assertEqual(post({"type": "clip_open", "link_id": "funnel-1", "install_id": INSTALL, "props": {"device": "iPhone"}})[0], 202)
        self.assertEqual(post({"type": "install", "link_id": "funnel-1", "install_id": INSTALL.upper()})[0], 202)
        stats = json.loads(get("/api/stats")[1])
        row = next(l for l in stats["links"] if l["link_id"] == "funnel-1")
        self.assertEqual((row["scan"], row["clip_open"], row["install"], row["installs_from_clip"]), (1, 1, 1, 1))
        self.assertEqual(stats["recent"][0]["type"], "install")

    def test_install_without_clip_open_is_not_a_clip_install(self):
        post({"type": "install", "link_id": "direct-1", "install_id": "11111111-2222-3333-4444-555555555555"})
        row = next(l for l in json.loads(get("/api/stats")[1])["links"] if l["link_id"] == "direct-1")
        self.assertEqual((row["install"], row["installs_from_clip"]), (1, 0))

    def test_rejects_bad_events(self):
        cases = [
            {"type": "hack", "install_id": INSTALL},
            {"type": "open", "install_id": "not-a-uuid"},
            {"type": "open", "install_id": INSTALL, "link_id": "../etc"},
            {"type": "open", "install_id": INSTALL, "props": {"n": 1}},
            {"type": "open", "install_id": INSTALL, "props": {str(i): "v" for i in range(21)}},
            ["not", "an", "object"],
        ]
        for body in cases:
            self.assertEqual(post(body)[0], 400, body)
        self.assertEqual(post(None, raw=b"{nope")[0], 400)
        self.assertEqual(post(None, raw=b"x" * (16 * 1024 + 1))[0], 413)

    def test_long_prop_values_are_truncated(self):
        post({"type": "signup", "link_id": "trim-1", "install_id": INSTALL, "props": {"note": "x" * 1000}})
        event = next(e for e in json.loads(get("/api/stats")[1])["recent"] if e["link_id"] == "trim-1")
        self.assertEqual(len(event["props"]["note"]), 256)

    def test_webhooks_are_signed(self):
        before = len(RECEIVED)
        post({"type": "open", "link_id": "hook-1", "install_id": INSTALL})
        wait_for_hooks(before + 1)
        body, signature = next((b, s) for b, s in RECEIVED[before:] if json.loads(b)["link_id"] == "hook-1")
        self.assertEqual(signature, "sha256=" + hmac.new(b"s3cret", body, hashlib.sha256).hexdigest())
        self.assertEqual(json.loads(body)["type"], "open")

    def test_short_link_api_and_unknown_link(self):
        self.assertEqual(json.loads(get("/api/links/poster-042")[1])["src"], "poster")
        with self.assertRaises(urllib.error.HTTPError) as error:
            get("/api/links/nope")
        self.assertEqual(error.exception.code, 404)

    def test_dashboard_is_loopback_only(self):
        handler = server.Handler.__new__(server.Handler)
        handler.client_address = ("192.168.1.11", 5000)
        self.assertFalse(handler.is_local_client())
        handler.client_address = ("127.0.0.1", 5000)
        self.assertTrue(handler.is_local_client())
        self.assertEqual(get("/dashboard")[0], 200)

    def test_aasa_is_json(self):
        with urllib.request.urlopen(BASE + "/.well-known/apple-app-site-association", timeout=5) as response:
            self.assertEqual(response.headers["Content-Type"], "application/json")
            body = json.loads(response.read())
        self.assertIn("applinks", body)
        self.assertIn("appclips", body)


if __name__ == "__main__":
    unittest.main()
