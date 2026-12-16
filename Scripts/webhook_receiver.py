#!/usr/bin/env python3
"""Demo webhook subscriber: prints each event and whether its signature checks out.

Usage: Scripts/webhook_receiver.py [port] [secret]
Point Server/webhooks.json at http://localhost:<port>/hook with the same secret.
"""
import hashlib
import hmac
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 9000
SECRET = sys.argv[2] if len(sys.argv) > 2 else "demo-secret"


class Hook(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        expected = "sha256=" + hmac.new(SECRET.encode(), body, hashlib.sha256).hexdigest()
        valid = hmac.compare_digest(expected, self.headers.get("X-QRDemo-Signature", ""))
        event = json.loads(body)
        print(f"{'OK ' if valid else 'BAD SIGNATURE'} {event['type']:<10} link={event['link_id']} install={event['install_id']}", flush=True)
        self.send_response(204 if valid else 401)
        self.end_headers()


if __name__ == "__main__":
    print(f"Listening for webhooks on http://localhost:{PORT}/hook")
    HTTPServer(("127.0.0.1", PORT), Hook).serve_forever()
