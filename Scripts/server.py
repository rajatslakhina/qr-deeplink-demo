#!/usr/bin/env python3
"""Landing page, short-link, event and dashboard server for the QR demo.

Usage: Scripts/server.py [port]

  /qr/<id>                                 landing page for a short link (logs a "scan")
  /api/links/<id>                          the link's QR data as JSON (from Server/links.json)
  POST /api/events                         events from the app and App Clip (JSON)
  /dashboard, /api/stats                   scans, App Clip opens, installs per link (localhost only)
  /.well-known/apple-app-site-association  Universal Links + App Clip file, served as JSON
  anything else                            static files from Web/

Every stored event is POSTed to the webhooks in Server/webhooks.json, signed with
HMAC-SHA256 of the body (header X-QRDemo-Signature: sha256=<hex>).
"""
import hashlib
import hmac
import ipaddress
import json
import os
import re
import sqlite3
import sys
import threading
import time
import urllib.request
import uuid
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WEB = ROOT / "Web"
LINKS = ROOT / "Server" / "links.json"
DB = Path(os.environ.get("QRDEMO_DB", ROOT / "Server" / "events.db"))
WEBHOOKS = Path(os.environ.get("QRDEMO_WEBHOOKS", ROOT / "Server" / "webhooks.json"))

LINK_ID = r"([A-Za-z0-9_-]{1,64})"
PAGE = re.compile(rf"^/qr/{LINK_ID}/?$")
API = re.compile(rf"^/api/links/{LINK_ID}$")
LINK_ID_ONLY = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
INSTALL_ID = re.compile(r"^[0-9A-Fa-f-]{36}$")
APP_EVENTS = {"clip_open", "install", "open", "signup"}
MAX_BODY = 16 * 1024
MAX_PROPS = 20
MAX_VALUE = 256

_db_lock = threading.Lock()


def connect():
    conn = sqlite3.connect(DB, check_same_thread=False)
    conn.execute(
        """CREATE TABLE IF NOT EXISTS events (
            id TEXT PRIMARY KEY, ts REAL NOT NULL, type TEXT NOT NULL,
            link_id TEXT, install_id TEXT, props TEXT NOT NULL)"""
    )
    return conn


_conn = None


def db():
    global _conn
    if _conn is None:
        _conn = connect()
    return _conn


def validate_event(body):
    """Returns (event, None) or (None, error). Input comes from devices: trust nothing."""
    if not isinstance(body, dict):
        return None, "body must be a JSON object"
    kind = body.get("type")
    if kind not in APP_EVENTS:
        return None, f"type must be one of {sorted(APP_EVENTS)}"
    link_id = body.get("link_id")
    if link_id is not None and not (isinstance(link_id, str) and LINK_ID_ONLY.match(link_id)):
        return None, "bad link_id"
    install_id = body.get("install_id")
    if not (isinstance(install_id, str) and INSTALL_ID.match(install_id)):
        return None, "install_id must be a UUID"
    props = body.get("props") or {}
    if not isinstance(props, dict) or len(props) > MAX_PROPS:
        return None, f"props must be an object with at most {MAX_PROPS} keys"
    clean = {}
    for key, value in props.items():
        if not isinstance(value, str) or len(key) > 64:
            return None, "props must map short keys to strings"
        clean[key] = value[:MAX_VALUE]
    return {"type": kind, "link_id": link_id, "install_id": install_id.lower(), "props": clean}, None


def record_event(kind, link_id=None, install_id=None, props=None):
    event = {
        "id": str(uuid.uuid4()),
        "ts": time.time(),
        "type": kind,
        "link_id": link_id,
        "install_id": install_id,
        "props": props or {},
    }
    with _db_lock:
        db().execute(
            "INSERT INTO events VALUES (?, ?, ?, ?, ?, ?)",
            (event["id"], event["ts"], kind, link_id, install_id, json.dumps(event["props"])),
        )
        db().commit()
    threading.Thread(target=deliver_webhooks, args=(event,), daemon=True).start()
    return event


def sign(secret, body):
    return "sha256=" + hmac.new(secret.encode(), body, hashlib.sha256).hexdigest()


def deliver_webhooks(event):
    # shortcut: one attempt, no retry queue; a production version needs retries + a dead-letter log.
    try:
        hooks = json.loads(WEBHOOKS.read_text()) if WEBHOOKS.exists() else []
    except (OSError, ValueError):
        return
    body = json.dumps(event).encode()
    for hook in hooks:
        request = urllib.request.Request(
            hook["url"],
            data=body,
            method="POST",
            headers={"Content-Type": "application/json", "X-QRDemo-Signature": sign(hook["secret"], body)},
        )
        try:
            urllib.request.urlopen(request, timeout=5).close()
        except OSError as error:
            print(f"webhook {hook['url']} failed: {error}", file=sys.stderr)


def stats():
    with _db_lock:
        rows = db().execute("SELECT ts, type, link_id, install_id, props FROM events ORDER BY ts DESC").fetchall()
    links = {}
    for ts, kind, link_id, install_id, _ in rows:
        entry = links.setdefault(link_id or "(none)", {"scan": 0, "clip_open": 0, "install": 0, "open": 0, "signup": 0,
                                                       "clip_installs": set(), "clip_opens": set()})
        entry[kind] = entry.get(kind, 0) + 1
        if kind == "clip_open" and install_id:
            entry["clip_opens"].add(install_id)
        if kind == "install" and install_id:
            entry["clip_installs"].add(install_id)
    table = []
    for link_id, entry in sorted(links.items()):
        opens, installs = entry.pop("clip_opens"), entry.pop("clip_installs")
        # An install whose install_id first appeared in the App Clip: an exact match, no guessing.
        entry["installs_from_clip"] = len(opens & installs)
        entry["link_id"] = link_id
        table.append(entry)
    recent = [
        {"ts": ts, "type": kind, "link_id": link_id, "install_id": install_id, "props": json.loads(props)}
        for ts, kind, link_id, install_id, props in rows[:50]
    ]
    return {"links": table, "recent": recent}


class Handler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(WEB), **kwargs)

    def is_local_client(self):
        return ipaddress.ip_address(self.client_address[0]).is_loopback

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if match := API.match(path):
            return self.send_link(match[1])
        if match := PAGE.match(path):
            agent = self.headers.get("User-Agent", "")[:MAX_VALUE]
            record_event("scan", link_id=match[1], props={"user_agent": agent})
            self.path = "/index.html"
        elif path in ("/dashboard", "/api/stats"):
            if not self.is_local_client():
                return self.send_json(403, {"error": "dashboard is local only"})
            if path == "/api/stats":
                return self.send_json(200, stats())
            self.path = "/dashboard.html"
        elif path == "/dashboard.html" and not self.is_local_client():
            return self.send_json(403, {"error": "dashboard is local only"})
        super().do_GET()

    def do_POST(self):
        if self.path.split("?", 1)[0] != "/api/events":
            return self.send_json(404, {"error": "not found"})
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = -1
        if not 0 < length <= MAX_BODY:
            return self.send_json(413 if length > MAX_BODY else 400, {"error": "bad body size"})
        try:
            body = json.loads(self.rfile.read(length))
        except ValueError:
            return self.send_json(400, {"error": "body is not JSON"})
        event, error = validate_event(body)
        if error:
            return self.send_json(400, {"error": error})
        stored = record_event(event["type"], event["link_id"], event["install_id"], event["props"])
        self.send_json(202, {"id": stored["id"]})

    def send_link(self, link_id):
        # Read on every request so links.json can be edited without a restart.
        link = json.loads(LINKS.read_text()).get(link_id)
        self.send_json(200 if link is not None else 404, link if link is not None else {"error": "unknown link"})

    def send_json(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def guess_type(self, path):
        if str(path).endswith("apple-app-site-association"):
            return "application/json"
        return super().guess_type(path)


def serve(port):
    server = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    return server


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8000
    print(f"Serving {WEB}, links from {LINKS}, events in {DB} on port {port}")
    print(f"Dashboard: http://localhost:{port}/dashboard")
    serve(port).serve_forever()
