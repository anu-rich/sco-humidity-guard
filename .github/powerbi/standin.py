# -*- coding: utf-8 -*-
"""Answers like the installed application at http://localhost:52773: the recorded answers of its REST API, behind the same login.

A Windows machine of GitHub Actions cannot run the Linux containers, so the job "install" runs them on a Linux machine as the
main README says and records the answers (record.py); this program serves them where Power BI Desktop runs.

python standin.py <answers.json> [port]      (the user and password come from SCO_USER and SCO_PASSWORD)
"""
import base64
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qsl, quote, urlsplit


def key(path):
    """a path whose query parameters are in a fixed order"""
    u = urlsplit(path)
    return quote(u.path, safe="/%") + "?" + "&".join(f"{a}={b}" for a, b in sorted(parse_qsl(u.query, keep_blank_values=True)))


with open(sys.argv[1], encoding="utf-8") as f:
    ANSWERS = {key(p): a for p, a in json.load(f).items()}
LOGIN = "Basic " + base64.b64encode(f"{os.environ['SCO_USER']}:{os.environ['SCO_PASSWORD']}".encode()).decode()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def answer(self, status, body, **headers):
        b = body.encode("utf-8")
        self.send_response(status)
        for k, v in {"Content-Type": "application/json; charset=utf-8", "Content-Length": str(len(b)), **headers}.items():
            self.send_header(k.replace("_", "-"), v)
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        if self.headers.get("Authorization") != LOGIN:
            return self.answer(401, '{"error":"login needed"}', WWW_Authenticate='Basic realm="SCO"')
        a = ANSWERS.get(key(self.path))
        if a is None:
            print("not recorded:", self.path, flush=True)
            return self.answer(404, '{"error":"not recorded"}')
        self.answer(a["status"], a["body"])

    def log_message(self, f, *a):
        print(self.command, self.path, a[1] if len(a) > 1 else "", flush=True)


ThreadingHTTPServer.allow_reuse_address = False        # on Windows two programs could otherwise share the port
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[2]) if len(sys.argv) > 2 else 52773), Handler).serve_forever()
