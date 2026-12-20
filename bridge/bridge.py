#!/usr/bin/env python3
"""Mascot Agent bridge — runs on the Muse VM (stage 1).

Polls the phone's conversation API for user utterances and posts replies.

    GET  /inbox?timeout=25   (long-poll)  -> {"utterances": [...]}
    POST /reply                           -> {"segments": [...], "detail": "..."}
    GET  /health

Config (CLI flags win over env vars):
    MASCOT_PHONE_HOST   phone's tailnet name or 100.x address
    MASCOT_PHONE_PORT   default 8765
    MASCOT_TOKEN        Bearer token shared with the Android app
    MASCOT_PROXY        HTTP proxy URL, see below

Tailscale note (per the tailscale connector doc for this VM):
    Ordinary networking from this VM does NOT reach the tailnet. Tailscale
    traffic must go through the runtime proxy with its port changed to
    3130, e.g.  --proxy http://127.0.0.1:3130  (take the host from
    $HTTPS_PROXY and replace only the port). The first request to each
    exact address needs its own user approval; keep using one address
    form (name OR IP, don't mix). For the local mock test, omit --proxy.

Usage:
    python3 bridge.py --demo --once --host 127.0.0.1 --port 8765 --token dev-token
    python3 bridge.py            # poll forever, print utterances (no replies)
    python3 bridge.py --demo     # poll forever, answer with the canned reply

Stdlib only.
"""
import argparse
import json
import os
import sys
import time
import urllib.request

CANNED_SEGMENTS = [
    {"text": "こんばんは、届いてるよ。", "expression": "smile", "motion": "wave"},
    {"text": "ブリッジのテストだよ。", "expression": "default", "motion": "nod"},
]


class PhoneClient:
    def __init__(self, host, port, token, proxy=None):
        self.base = f"http://{host}:{port}"
        self.token = token
        handlers = []
        if proxy:
            handlers.append(urllib.request.ProxyHandler({"http": proxy, "https": proxy}))
        self.opener = urllib.request.build_opener(*handlers)

    def _request(self, method, path, body=None, timeout=40):
        data = json.dumps(body).encode("utf-8") if body is not None else None
        req = urllib.request.Request(self.base + path, data=data, method=method)
        req.add_header("Authorization", f"Bearer {self.token}")
        if data is not None:
            req.add_header("Content-Type", "application/json; charset=utf-8")
        with self.opener.open(req, timeout=timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))

    def health(self):
        req = urllib.request.Request(self.base + "/health", method="GET")
        with self.opener.open(req, timeout=10) as resp:
            return json.loads(resp.read().decode("utf-8"))

    def poll_inbox(self, timeout_s=25):
        return self._request("GET", f"/inbox?timeout={timeout_s}",
                             timeout=timeout_s + 15)

    def reply(self, in_reply_to, segments, detail):
        return self._request("POST", "/reply", {
            "in_reply_to": in_reply_to,
            "segments": segments,
            "detail": detail,
        })


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--host", default=os.environ.get("MASCOT_PHONE_HOST", "127.0.0.1"))
    p.add_argument("--port", type=int,
                   default=int(os.environ.get("MASCOT_PHONE_PORT", "8765")))
    p.add_argument("--token", default=os.environ.get("MASCOT_TOKEN", "dev-token"))
    p.add_argument("--proxy", default=os.environ.get("MASCOT_PROXY"),
                   help="runtime proxy for Tailscale, e.g. http://127.0.0.1:3130")
    p.add_argument("--demo", action="store_true",
                   help="answer each utterance with a canned segments/detail reply")
    p.add_argument("--once", action="store_true",
                   help="handle one utterance (or one empty poll) and exit")
    args = p.parse_args(argv)

    client = PhoneClient(args.host, args.port, args.token, args.proxy)
    print(f"health: {client.health()}", flush=True)

    while True:
        inbox = client.poll_inbox()
        utterances = inbox.get("utterances", [])
        if not utterances:
            print("(no utterance)", flush=True)
            if args.once:
                return 0
            continue
        for u in utterances:
            print(f"utterance {u.get('id')}: {u.get('text')}", flush=True)
            if args.demo:
                detail = (f"ブリッジのデモ返事です。受け取った発言: "
                          f"「{u.get('text', '')}」 (id={u.get('id')})")
                result = client.reply(u.get("id"), CANNED_SEGMENTS, detail)
                print(f"reply accepted: {result}", flush=True)
            if args.once:
                return 0
        time.sleep(0.2)


if __name__ == "__main__":
    sys.exit(main())
