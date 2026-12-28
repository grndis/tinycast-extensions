"""Mock Home Assistant: REST states/services plus the WebSocket registry commands the extension reads."""
import base64, hashlib, json, os, socketserver, struct, sys, threading, http.server

LOG = bool(os.environ.get("HA_MOCK_LOG"))

CALLS = []
AREAS = [{"id": "kitchen", "name": "Dapur"}]
REGISTRY = [
    {"entity_id": "light.kitchen", "hidden_by": None, "disabled_by": None, "area_id": "kitchen"},
    {"entity_id": "light.bedroom", "hidden_by": "user", "disabled_by": None, "area_id": None},
    {"entity_id": "light.room", "hidden_by": None, "disabled_by": None, "area_id": None},
    {"entity_id": "switch.pump", "hidden_by": None, "disabled_by": None, "area_id": None},
]
STATES = [
    {"entity_id": "light.kitchen", "state": "on", "attributes": {"friendly_name": "Kitchen Light", "brightness": 128}, "last_changed": None},
    {"entity_id": "light.bedroom", "state": "on", "attributes": {"friendly_name": "Bedroom Light"}, "last_changed": None},
    {"entity_id": "light.room", "state": "on", "attributes": {"friendly_name": "Room", "entity_id": ["light.kitchen", "light.bedroom"]}, "last_changed": None},
    {"entity_id": "switch.pump", "state": "off", "attributes": {"friendly_name": "Pump"}, "last_changed": None},
]


def ws_frame(data: bytes) -> bytes:
    head = bytearray([0x81])
    n = len(data)
    if n < 126:
        head.append(n)
    elif n < 65536:
        head.append(126)
        head += struct.pack(">H", n)
    else:
        head.append(127)
        head += struct.pack(">Q", n)
    return bytes(head) + data


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.headers.get("Upgrade", "").lower() == "websocket" and self.path == "/api/websocket":
            return self.websocket()
        if LOG:
            print("GET", self.path, dict(self.headers), file=sys.stderr)
        if self.path == "/api/states":
            return self.reply(200, STATES)
        return self.reply(404, {"message": "Not found"})

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        CALLS.append((self.path, body.decode()))
        return self.reply(200, [])

    def reply(self, status, payload):
        data = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def websocket(self):
        key = self.headers["Sec-WebSocket-Key"]
        accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        self.send_response(101, "Switching Protocols")
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        self.wfile.write(ws_frame(json.dumps({"type": "auth_required"}).encode()))
        if LOG:
            print("ws handshake", file=sys.stderr)
        try:
            while True:
                message = self.read_frame()
                if message is None:
                    return
                if LOG:
                    print("ws <-", message, file=sys.stderr)
                if message.get("type") == "auth":
                    self.wfile.write(ws_frame(json.dumps({"type": "auth_ok"}).encode()))
                elif "id" in message:
                    result = REGISTRY if message["type"] == "config/entity_registry/list" else AREAS
                    self.wfile.write(ws_frame(json.dumps({"id": message["id"], "type": "result", "success": True, "result": result}).encode()))
        except (BrokenPipeError, ConnectionResetError) as e:
            if LOG:
                print("ws error", e, file=sys.stderr)
            return

    def read_frame(self):
        head = self.rfile.read(2)
        if LOG:
            print("ws frame head", head, file=sys.stderr)
        if len(head) < 2:
            return None
        opcode = head[0] & 0x0F
        masked, n = head[1] & 0x80, head[1] & 0x7F
        if n == 126:
            n = struct.unpack(">H", self.rfile.read(2))[0]
        elif n == 127:
            n = struct.unpack(">Q", self.rfile.read(8))[0]
        mask = self.rfile.read(4) if masked else b""
        payload = bytearray(self.rfile.read(n))
        if masked:
            for i in range(len(payload)):
                payload[i] ^= mask[i % 4]
        if opcode == 8:
            return None
        return json.loads(payload) if opcode == 1 else None


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def serve(port=8799):
    server = Server(("127.0.0.1", port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server
