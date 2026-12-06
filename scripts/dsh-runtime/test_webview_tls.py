#!/usr/bin/env python3
"""Run a real WKWebView TLS check using an ephemeral loopback fixture, without XCTest."""
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import ssl
import subprocess
import sys
import tempfile
from threading import Thread


HERE = Path(__file__).resolve().parent
PAGE = b"""<!doctype html><title>workbench</title><script>
Promise.all([
  fetch('/asset').then(r => r.text()).then(body => {
    if (body !== 'fixture') throw Error('fetch');
  }),
  new Promise((ok, bad) => {
    const ws = new WebSocket('wss://' + location.host + '/ws');
    ws.onerror = () => { document.title = 'wss-failed'; bad(Error('wss')); };
    ws.onmessage = event => event.data === 'fixture' ? ok() : bad(Error('message'));
  })
]).then(() => { document.title = 'dsh-https-fetch-and-wss-ok'; },
        () => { document.title = 'transport-failed'; });
</script>"""


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path == "/ws":
            key = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(key.encode()).digest()).decode())
            self.end_headers()
            self.wfile.write(b"\x81\x07fixture\x88\x00")
            self.close_connection = True
            return
        body = PAGE if self.path == "/" else b"fixture"
        self.send_response(200)
        self.send_header("Content-Type", "text/html" if self.path == "/" else "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def main():
    with tempfile.TemporaryDirectory(prefix="safarier-dsh-web-tls-") as path:
        root = Path(path)
        probe = root / "webview-tls-probe"
        source = HERE.parent.parent / "Sources/Safarier/ManagerGUI"
        subprocess.run(["/usr/bin/xcrun", "swiftc", source / "DshTLSFiles.swift",
                        source / "DshWebNavigation.swift", HERE / "DshWebTLSProbe.swift",
                        "-o", probe], check=True, timeout=60)
        home, other = root / "home", root / "other"
        for directory in (home, other):
            directory.mkdir(mode=0o700)
            subprocess.run([sys.executable, HERE / "generate-local-tls.py", "--home", directory, "192.168.0.10"],
                           check=True, stdout=subprocess.DEVNULL, timeout=20)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(home / "tls/cert.pem", home / "tls/key.pem")
        with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
            server.socket = context.wrap_socket(server.socket, server_side=True)
            thread = Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                endpoint = f"https://127.0.0.1:{server.server_port}/"
                for mode in ("trusted", "default", "wrong-ca", "other-port", "other-host"):
                    subprocess.run([probe, endpoint, home, other, mode], check=True, timeout=15)
                ca = home / "tls/ca.pem"
                ca.chmod(0o664)
                subprocess.run([probe, endpoint, home, other, "unsafe-ca"], check=True, timeout=15)
                backup = ca.with_name("ca-backup.pem")
                ca.rename(backup)
                backup.chmod(0o644)
                ca.symlink_to(backup)
                subprocess.run([probe, endpoint, home, other, "symlink-ca"], check=True, timeout=15)
            finally:
                server.shutdown()
                thread.join()


if __name__ == "__main__":
    main()
