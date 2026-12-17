"""Local test server for the Veloscape HD-2D web build (release/web), 127.0.0.1 only.

    .venv\\Scripts\\python.exe -I tools\\serve_web.py [--port 8060] [--dir release\\web]

Then open http://127.0.0.1:8060/ in Chrome or Edge. Sends the headers a Godot web export needs:
Cross-Origin-Opener-Policy: same-origin and Cross-Origin-Embedder-Policy: require-corp (cross-origin
isolation: only the threads build needs them, the no-threads build ignores them), the .wasm MIME type, and
no-cache so a new export is always picked up. Supports Range requests (big vdata.zip). Never listens on
anything but this PC.
"""
import argparse
import http.server
import os
import pathlib
import re
import socketserver

TYPES = {".wasm": "application/wasm", ".js": "application/javascript", ".pck": "application/octet-stream",
         ".zip": "application/zip", ".json": "application/json", ".html": "text/html", ".png": "image/png"}


class Handler(http.server.SimpleHTTPRequestHandler):
    def guess_type(self, path):
        return TYPES.get(pathlib.Path(path).suffix.lower()) or super().guess_type(path)

    def end_headers(self):
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        self.send_header("Cross-Origin-Resource-Policy", "same-origin")
        self.send_header("Cache-Control", "no-cache")
        super().end_headers()

    log_file = None

    def do_POST(self):
        # testing: the page sends its console here when opened with ?log=1 (tools/web/veloscape_shell.html)
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(min(n, 1 << 20)).decode("utf-8", "replace")
        if self.path.split("?")[0].endswith("/log") and Handler.log_file:
            with open(Handler.log_file, "a", encoding="utf-8") as f:
                f.write(body.rstrip("\n") + "\n")
        self.send_response(204)
        self.end_headers()

    def send_head(self):
        rng = self.headers.get("Range")
        path = self.translate_path(self.path)
        m = re.match(r"bytes=(\d+)-(\d*)$", rng or "")
        if not m or not os.path.isfile(path):
            return super().send_head()
        size = os.path.getsize(path)
        a = int(m.group(1))
        b = int(m.group(2)) if m.group(2) else size - 1
        if a >= size:
            self.send_error(416)
            return None
        b = min(b, size - 1)
        f = open(path, "rb")
        f.seek(a)
        self.send_response(206)
        self.send_header("Content-Type", self.guess_type(path))
        self.send_header("Content-Range", "bytes %d-%d/%d" % (a, b, size))
        self.send_header("Content-Length", str(b - a + 1))
        self.send_header("Accept-Ranges", "bytes")
        self.end_headers()
        self._left = b - a + 1
        return f

    def copyfile(self, source, outputfile):
        left = getattr(self, "_left", None)
        if left is None:
            return super().copyfile(source, outputfile)
        while left > 0:
            buf = source.read(min(1 << 20, left))
            if not buf:
                break
            outputfile.write(buf)
            left -= len(buf)


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main():
    root = pathlib.Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8060)
    ap.add_argument("--dir", default=str(root / "release" / "web"))
    ap.add_argument("--log", default="", help="append the page's console here (page opened with ?log=1)")
    a = ap.parse_args()
    if a.log:
        Handler.log_file = os.path.abspath(a.log)
    os.chdir(a.dir)
    with Server(("127.0.0.1", a.port), Handler) as httpd:
        print("Serving %s on http://127.0.0.1:%d/ (Ctrl+C stops)" % (a.dir, a.port), flush=True)
        httpd.serve_forever()


if __name__ == "__main__":
    main()
