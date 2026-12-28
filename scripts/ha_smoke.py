"""Smoke test: run the Home Assistant extension binary against mock_homeassistant.py and read its renders."""
import json, os, select, struct, subprocess, sys, time

sys.path.insert(0, os.path.dirname(__file__))
import mock_homeassistant

BINARY = os.path.expanduser("~/tinycast-extensions/.build/tcext/homeassistant.tcext/Contents/MacOS/homeassistant")
DATA = "/tmp/ha-smoke-data"


def frame(obj):
    data = json.dumps(obj).encode()
    return struct.pack("<I", len(data)) + data


def read_frame(stream, timeout):
    end = time.time() + timeout
    buf = b""
    while len(buf) < 4:
        if not select.select([stream], [], [], max(0, end - time.time()))[0]:
            return None
        chunk = os.read(stream.fileno(), 4 - len(buf))
        if not chunk:
            return None
        buf += chunk
    (n,) = struct.unpack("<I", buf)
    payload = b""
    while len(payload) < n:
        if not select.select([stream], [], [], max(0, end - time.time()))[0]:
            return None
        chunk = os.read(stream.fileno(), n - len(payload))
        if not chunk:
            return None
        payload += chunk
    return json.loads(payload)


def run(command, store=None, actions=()):
    os.makedirs(DATA, exist_ok=True)
    if store is None:
        os.remove(f"{DATA}/store.json") if os.path.exists(f"{DATA}/store.json") else None
    else:
        open(f"{DATA}/store.json", "w").write(json.dumps(store))
    server = mock_homeassistant.serve()
    mock_homeassistant.CALLS.clear()
    proc = subprocess.Popen([BINARY], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    start = {"type": "start", "api": "1.0", "command": command, "reason": "user",
             "preferences": {"instance": "http://127.0.0.1:8799", "token": "tok"},
             "dataFolder": f"file://{DATA}/", "locale": "en-US", "appearance": "dark"}
    proc.stdin.write(frame(start)); proc.stdin.flush()
    renders, huds = [], []
    revision = 0
    deadline = time.time() + 8
    wanted = len(actions) + 2
    while time.time() < deadline and len(renders) < wanted:
        m = read_frame(proc.stdout, 1)
        if m is None:
            break
        if m.get("type") == "render":
            revision = m.get("revision", revision)
            renders.append(m.get("ui") or {})
            if len(renders) >= 2 and actions:
                event = {"type": "event", "revision": revision, "input": {"type": "action", "action": actions.pop(0)}}
                proc.stdin.write(frame(event))
                proc.stdin.flush()
        elif m.get("type") == "hud":
            huds.append(m)
        elif m.get("type") == "request":
            reply = {"type": "reply", "id": m.get("id"), "result": {"type": "success", "value": None}}
            proc.stdin.write(frame(reply))
            proc.stdin.flush()
    proc.kill()
    server.shutdown()
    return renders, huds, list(mock_homeassistant.CALLS)


def summarize(ui):
    out = []
    for section in ui.get("sections") or []:
        for item in section.get("items", []):
            image = (item.get("image") or {}).get("symbol") or (item.get("image") or {}).get("name")
            out.append((section.get("title"), item["title"], item.get("subtitle"), item.get("accessories"), image))
    return out


if __name__ == "__main__":
    renders, huds, calls = run("lights")
    rows = summarize(renders[-1])
    print("LIGHTS rows:")
    for row in rows:
        print("  ", row)
    ids = [r[1] for r in rows]
    assert "Bedroom Light" not in ids, "hidden entity must not be listed"
    assert any(r[1] == "Kitchen Light" and r[2] == "Dapur" and r[3] == [{"type": "text", "text": "50%"}] for r in rows), rows
    assert any(r[1] == "Room" and r[4] == "lightbulb.2.fill" for r in rows), rows
    assert any(r[1] == "Room" and r[2] == "Group of 2" for r in rows), rows

    renders, huds, calls = run("lights", store={"favorites": ["light.kitchen"], "hidden": []})
    rows = summarize(renders[-1])
    print("FAVORITES rows:")
    for row in rows:
        print("  ", row)
    assert rows[0][0] == "Favorites" and rows[0][1] == "Kitchen Light", rows
    assert rows[0][3][0]["type"] == "icon" and rows[0][3][0]["image"]["name"] == "star.fill", rows[0]

    renders, huds, calls = run("lights", actions=["svc:light:toggle:light.kitchen", "favorite:light.room"])
    print("ACTIONS hud:", [h.get("text") or h.get("message") for h in huds], "calls:", calls)
    assert calls == [("/api/services/light/toggle", '{"entity_id":"light.kitchen"}')], calls
    assert not huds, huds
    favorites = json.load(open(f"{DATA}/store.json")).get("favorites")
    assert favorites == ["light.room"], favorites
    print("OK")
