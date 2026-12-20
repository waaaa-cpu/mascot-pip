#!/usr/bin/env python3
"""Mock phone for smoke-testing bridge.py — stdlib only.

Implements the stage-1 conversation API (docs/API.md) just far enough:
  GET  /health   -> {"status":"ok",...}
  GET  /inbox    -> one canned utterance on the first poll, then empty
  POST /reply    -> prints the reply JSON, writes it to --out, exits 0

Usage:
    python3 mock_phone.py --port 8765 --token dev-token &
    python3 bridge.py --demo --once --host 127.0.0.1 --port 8765 --token dev-token
"""
import argparse
import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CANNED_UTTERANCE = {
    "id": "u-0001",
    "text": "こんばんは、聞こえる？",
    "source": "double_tap",
    "ts": "2026-11-29T13:00:00+09:00",
}


def make_handler(token, out_path, holder):
    state = {"served": False}

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):  # keep stdout clean
            sys.stderr.write("mock: " + fmt % args + "\n")

        def _send(self, status, obj):
            body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _authed(self):
            return self.headers.get("Authorization") == f"Bearer {token}"

        def do_GET(self):
            if self.path.startswith("/health"):
                self._send(200, {"status": "ok", "version": "0.1.0",
                                 "queue": 0 if state["served"] else 1})
                return
            if self.path.startswith("/inbox"):
                if not self._authed():
                    self._send(401, {"error": "unauthorized"})
                    return
                if state["served"]:
                    self._send(200, {"utterances": []})
                else:
                    state["served"] = True
                    self._send(200, {"utterances": [CANNED_UTTERANCE]})
                return
            self._send(404, {"error": "not_found"})

        def do_POST(self):
            if self.path.startswith("/reply"):
                if not self._authed():
                    self._send(401, {"error": "unauthorized"})
                    return
                length = int(self.headers.get("Content-Length", "0"))
                raw = self.rfile.read(length).decode("utf-8")
                try:
                    reply = json.loads(raw)
                except json.JSONDecodeError:
                    self._send(400, {"error": "bad_request"})
                    return
                segments = reply.get("segments", [])
                print(f"RECEIVED_REPLY {json.dumps(reply, ensure_ascii=False)}",
                      flush=True)
                if out_path:
                    with open(out_path, "w", encoding="utf-8") as f:
                        json.dump(reply, f, ensure_ascii=False, indent=2)
                self._send(200, {"accepted": True, "segments": len(segments)})
                # One reply is the whole test: shut down shortly after responding.
                threading.Timer(0.3, holder["server"].shutdown).start()
                return
            self._send(404, {"error": "not_found"})

    return Handler


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8765)
    p.add_argument("--token", default="dev-token")
    p.add_argument("--out", default=None, help="write the received reply JSON here")
    args = p.parse_args(argv)

    holder = {}
    server = ThreadingHTTPServer((args.host, args.port),
                                 make_handler(args.token, args.out, holder))
    holder["server"] = server
    print(f"mock phone listening on {args.host}:{args.port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    print("mock phone done", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
