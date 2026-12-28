"""Run on Linux with OpenSSL and the Swift toolchain. All keys are disposable."""
import http.server
import pathlib
import ssl
import subprocess
import tempfile
import threading
from contextlib import contextmanager

root = pathlib.Path(__file__).resolve().parents[1]


class Server(http.server.HTTPServer):
    attempts = requests = handshakes = 0

    def get_request(self):
        stream, address = super().get_request()
        self.attempts += 1
        if self.tls:
            stream = self.tls.wrap_socket(stream, server_side=True)
            self.handshakes += 1
        return stream, address


class Reply(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        self.server.requests += 1
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.headers.get("Authorization") != "test-only" or body != b"sample":
            self.send_error(400)
            return
        self.send_response(302 if self.server.location else 200)
        self.send_header("Content-Length", str(len(body)))
        if self.server.location:
            self.send_header("Location", self.server.location)
        self.end_headers()
        self.wfile.write(body)


@contextmanager
def endpoint(tls=None, location=None):
    with Server(("127.0.0.1", 0), Reply) as server:
        server.tls = tls
        server.location = location
        thread = threading.Thread(target=server.serve_forever, args=(0.02,))
        thread.start()
        try:
            yield server
        finally:
            server.shutdown()
            thread.join()


def certificate(folder, name):
    cert = folder / "cert.pem"
    key = folder / "key.pem"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                    "-subj", "/CN=" + name, "-keyout", key, "-out", cert],
                   check=True, stderr=subprocess.DEVNULL)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(cert, key)
    return ctx, ssl.PEM_cert_to_DER_cert(cert.read_text())


def check(server, result):
    url = ("https" if server.tls else "http") + f"://127.0.0.1:{server.server_port}/"
    output = subprocess.check_output([binary, url, pin], text=True, timeout=10).strip()
    if output != result:
        raise RuntimeError(f"Expected {result}, got {output}")
    print("PASS", output.replace("\n", " "))


subprocess.run(["swift", "build", "--product", "pin-check", "-j", "6"], cwd=root, check=True)
binary = root / ".build/debug/pin-check"
with tempfile.TemporaryDirectory() as directory:
    folder = pathlib.Path(directory)
    good, expected = certificate(folder, "example.test")
    pin = folder / "leaf.der"
    pin.write_bytes(expected)
    with endpoint(good) as server:
        check(server, "200")
        assert server.requests == 1
    for name in ("different.test", "example.test"):
        with endpoint(certificate(folder, name)[0]) as server:
            check(server, "rejected")
            assert server.attempts == 1 and server.handshakes == 0 and server.requests == 0
    with endpoint(good) as target, endpoint(good, f"https://localhost:{target.server_port}/") as origin:
        check(origin, "veto\n302")
        assert origin.requests == 1 and target.attempts == 0
    with endpoint() as server:
        check(server, "invalid")
        assert server.attempts == 0
