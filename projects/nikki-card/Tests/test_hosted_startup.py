"""Run only against a local stub and synthetic credential reader."""
import base64
import hashlib
import http.server
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]


class Stub(http.server.BaseHTTPRequestHandler):
    reads = writes = 0
    intervals = []
    release_auto = threading.Event()
    manual_started = manual_closed = False
    provider = {"vehicleType": "HTTP", "subscriptionInfo": {"Upload": 10, "Download": 30, "Total": 100}}

    def log_message(self, *args):
        pass

    def respond(self, value, code=200):
        self.send_response(code)
        self.end_headers()
        self.wfile.write(json.dumps(value).encode())

    def do_GET(self):
        if self.headers.get("Authorization") != "Bearer fixture":
            return self.respond({}, 401)
        if self.path == "/stats":
            return self.respond({"reads": Stub.reads, "writes": Stub.writes,
                                 "started": Stub.manual_started, "closed": Stub.manual_closed})
        if self.path == "/release-auto":
            Stub.release_auto.set()
            return self.respond({})
        Stub.reads += 1
        if self.path == "/proxies":
            return self.respond({"proxies": {
                "test": {"type": "Selector", "all": ["Auto", "Manual"], "now": "Auto"},
                "Auto": {"type": "Vless"}, "Manual": {"type": "Vless"}}})
        if self.path.startswith("/proxies/Auto/delay?"):
            assert Stub.release_auto.wait(4)
            return self.respond({"delay": 37})
        if self.path.startswith("/proxies/Manual/delay?"):
            if Stub.manual_started:
                return self.respond({"delay": 73})
            Stub.manual_started = True
            self.connection.settimeout(4)
            try:
                Stub.manual_closed = self.connection.recv(1) == b""
            except ConnectionResetError:
                Stub.manual_closed = True
            return
        if self.path == "/providers/proxies":
            return self.respond({"providers": {"Fixture": self.provider}})
        if self.path == "/providers/proxies/Fixture":
            return self.respond(self.provider)
        if self.path.startswith("/connections?interval="):
            Stub.intervals.append(int(self.path.split("=")[1]))
            key = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
            accept = base64.b64encode(hashlib.sha1(key.encode()).digest()).decode()
            self.wfile.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                              f"Connection: Upgrade\r\nSec-WebSocket-Accept: {accept}\r\n\r\n").encode())
            sample = b'{"connections":[],"uploadTotal":1,"downloadTotal":2}'
            self.wfile.write(bytes([0x81, len(sample)]) + sample)
            self.connection.settimeout(8)
            try:
                self.connection.recv(256)
            except (OSError, TimeoutError):
                pass
            return
        if self.path == "/connections":
            return self.respond({"connections": []})
        return self.respond({}, 404)

    def do_PUT(self):
        Stub.writes += 1
        if self.path != "/providers/proxies/Fixture" or self.headers.get("Authorization") != "Bearer fixture":
            return self.respond({}, 400)
        return self.respond({})


def run():
    with tempfile.TemporaryDirectory() as tmp, http.server.ThreadingHTTPServer(("127.0.0.1", 0), Stub) as server:
        binary = Path(tmp) / "hosted-startup"
        sources = ["Model", "Controller", "TrafficScope", "MonitorCoordinator", "SubscriptionRefresh"]
        subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-parse-as-library", "-D", "UNIFIED_DESK",
                        *(ROOT / "Sources" / (name + ".swift") for name in sources),
                        ROOT / "Tests/HostedStartupTests.swift", "-o", binary], check=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run([binary, str(server.server_port)], check=True, timeout=20,
                           env={**os.environ, "HOME": tmp, "CFFIXED_USER_HOME": tmp})
            assert Stub.manual_closed
            assert Stub.writes == 2
            assert Stub.intervals == [1000, 3000, 1000, 3000, 3000], Stub.intervals
        finally:
            server.shutdown()


if __name__ == "__main__":
    run()
