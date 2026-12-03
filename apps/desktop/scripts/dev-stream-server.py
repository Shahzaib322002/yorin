#!/usr/bin/env python3
"""Dev-only stream server for the player spike (`/dev/player`). Not shipped, not used by the app at runtime.

  python3 scripts/dev-stream-server.py [--port 8765] [--files DIR]

  /mux/<path>    proxies https://test-streams.mux.dev/<path>
  /apple/<path>  proxies https://devstreaming-cdn.apple.com/videos/streaming/examples/<path>
  /blender/<path> proxies https://download.blender.org/<path> (Range requests pass through)
  /files/<name>  serves DIR/<name> (default: scripts/dev-media), e.g. the test subtitles

Every proxied request must carry `X-Yorin-Test: spike`, or it gets 403. Each request is logged with whether the
header, the User-Agent and the Referer arrived, which is how the spike proves that per-stream headers reach every
playlist, segment and subtitle request.
"""

import argparse
import http.server
import os
import sys
import urllib.error
import urllib.request

UPSTREAMS = {
    "mux": "https://test-streams.mux.dev/",
    "apple": "https://devstreaming-cdn.apple.com/videos/streaming/examples/",
    "blender": "https://download.blender.org/",
}
REQUIRED = ("X-Yorin-Test", "spike")
PASS_HEADERS = ("Range", "Accept", "Accept-Encoding")
COPY_BACK = ("Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified", "ETag")


class Handler(http.server.BaseHTTPRequestHandler):
    files_dir = "."
    protocol_version = "HTTP/1.1"

    def log_request(self, code="-", size="-"):
        ok = self.headers.get(REQUIRED[0]) == REQUIRED[1]
        sys.stderr.write(
            f"{code} {self.command} {self.path[:90]}  header={'yes' if ok else 'NO'}"
            f"  ua={self.headers.get('User-Agent', '-')[:40]!r}  referer={self.headers.get('Referer', '-')!r}\n"
        )

    def cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "X-Yorin-Test, Range")
        self.send_header("Access-Control-Expose-Headers", "Content-Length, Content-Range")

    def do_OPTIONS(self):
        self.send_response(204)
        self.cors()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_HEAD(self):
        self.do_GET(head=True)

    def do_GET(self, head=False):
        parts = self.path.lstrip("/").split("/", 1)
        if len(parts) != 2:
            return self.fail(404)
        prefix, rest = parts
        if prefix == "files":
            return self.serve_file(rest.split("?")[0], head)
        if prefix not in UPSTREAMS:
            return self.fail(404)
        if self.headers.get(REQUIRED[0]) != REQUIRED[1]:
            return self.fail(403)
        req = urllib.request.Request(UPSTREAMS[prefix] + rest, method="HEAD" if head else "GET")
        for h in PASS_HEADERS:
            if self.headers.get(h):
                req.add_header(h, self.headers[h])
        req.add_header("User-Agent", "yorin-dev-stream-server")
        try:
            upstream = urllib.request.urlopen(req, timeout=30)
        except urllib.error.HTTPError as e:
            upstream = e
        except Exception:  # noqa: BLE001 - dev tool: any upstream failure is a 502
            return self.fail(502)
        with upstream:
            self.send_response(upstream.status)
            for h in COPY_BACK:
                if upstream.headers.get(h):
                    self.send_header(h, upstream.headers[h])
            if not upstream.headers.get("Content-Length"):
                self.send_header("Connection", "close")
                self.close_connection = True
            self.cors()
            self.end_headers()
            if head:
                return
            try:
                while chunk := upstream.read(64 * 1024):
                    self.wfile.write(chunk)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def serve_file(self, name, head):
        path = os.path.realpath(os.path.join(self.files_dir, name))
        if not path.startswith(os.path.realpath(self.files_dir) + os.sep) or not os.path.isfile(path):
            return self.fail(404)
        data = open(path, "rb").read()
        self.send_response(200)
        ctype = {"vtt": "text/vtt", "srt": "application/x-subrip"}.get(name.rsplit(".", 1)[-1], "application/octet-stream")
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.cors()
        self.end_headers()
        if not head:
            self.wfile.write(data)

    def fail(self, code):
        self.send_response(code)
        self.cors()
        self.send_header("Content-Length", "0")
        self.end_headers()


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--files", default=os.path.join(here, "dev-media"))
    args = ap.parse_args()
    Handler.files_dir = args.files
    server = http.server.ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    sys.stderr.write(f"dev stream server on http://127.0.0.1:{args.port} (files from {args.files})\n")
    server.serve_forever()


if __name__ == "__main__":
    main()
