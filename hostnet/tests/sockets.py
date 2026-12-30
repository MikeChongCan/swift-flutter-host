"""Exercise the Swift TCP and RFC 6455 client against independent loopback peers."""
import base64
import hashlib
import os
from pathlib import Path
import socketserver
import ssl
import struct
import subprocess
import sys
import tempfile
import threading


def exact(stream, size):
    data = stream.read(size)
    if len(data) != size:
        raise EOFError()
    return data


def client_frame(stream):
    kind, part = exact(stream, 2)
    assert kind & 0x80 and part & 0x80, "client frame must be final and masked"
    size = part & 0x7F
    if size == 126:
        size, = struct.unpack("!H", exact(stream, 2))
    elif size == 127:
        size, = struct.unpack("!Q", exact(stream, 8))
    mask = exact(stream, 4)
    return kind & 0x0F, bytes(byte ^ mask[i % 4] for i, byte in enumerate(exact(stream, size)))


def frame(stream, kind, payload, final=True):
    wire = bytes([(0x80 if final else 0) | kind])
    if len(payload) < 126:
        wire += bytes([len(payload)])
    elif len(payload) < 65_536:
        wire += b"\x7e" + struct.pack("!H", len(payload))
    else:
        wire += b"\x7f" + struct.pack("!Q", len(payload))
    stream.write(wire + payload)


class Server(socketserver.ThreadingTCPServer):
    daemon_threads = True

    def get_request(self):
        connection, peer = super().get_request()
        if self.tls is not None:
            connection.settimeout(3)
            connection = self.tls.wrap_socket(connection, server_side=True)
        return connection, peer


class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        first = self.rfile.readline()
        if not first.startswith(b"GET /socket "):
            while first:
                self.wfile.write(first)
                first = self.rfile.readline()
            return

        headers = {}
        while True:
            line = self.rfile.readline()
            if line in (b"\r\n", b""):
                break
            name, value = line.strip().split(b":", 1)
            headers[name.lower()] = value.strip()
        assert headers[b"connection"] == b"Upgrade"
        assert headers[b"upgrade"] == b"websocket"
        key = headers[b"sec-websocket-key"]
        accept = base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
        self.wfile.write(b"HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n"
                         b"Sec-WebSocket-Accept: " + accept + b"\r\n")
        if b"sec-websocket-protocol" in headers:
            assert headers[b"sec-websocket-protocol"] == b"swift-host-check"
            self.wfile.write(b"Sec-WebSocket-Protocol: swift-host-check\r\n")
        self.wfile.write(b"\r\n")
        hello = "hello 你".encode()
        frame(self.wfile, 1, hello[:-1], final=False)
        frame(self.wfile, 9, b"server-ping")
        frame(self.wfile, 0, hello[-1:])
        try:
            assert client_frame(self.rfile) == (10, b"server-ping")
            while True:
                kind, payload = client_frame(self.rfile)
                frame(self.wfile, 10 if kind == 9 else kind, payload)
                if kind == 8:
                    return
        except (EOFError, ConnectionError):
            return


def main():
    with tempfile.TemporaryDirectory(prefix="hostnet-sockets-") as folder:
        cert = str(Path(folder) / "cert.pem")
        key = str(Path(folder) / "key.pem")
        subprocess.run(["openssl", "req", "-x509", "-nodes", "-newkey", "rsa:2048", "-days", "1",
                        "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost",
                        "-keyout", key, "-out", cert], check=True, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL)
        plain = Server(("127.0.0.1", 0), Handler)
        secure = Server(("127.0.0.1", 0), Handler)
        plain.tls = None
        secure.tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        secure.tls.load_cert_chain(cert, key)
        for server in (plain, secure):
            threading.Thread(target=server.serve_forever, daemon=True).start()
        subprocess.run([sys.argv[1], str(plain.server_address[1]), f"socketTLS={secure.server_address[1]}",
                        "only=websocket,websocket-tls,socket,socket-cancel"],
                       env={**os.environ, "SSL_CERT_FILE": cert}, check=True, timeout=35)


if __name__ == "__main__":
    main()
