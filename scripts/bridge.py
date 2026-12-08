#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Drives a running debug build through its debug bridge (docs/debug-bridge.md).

The app is the WebSocket client: started with `--bridge` it dials ws://127.0.0.1:5201 every 2 s. This script is the
server for one session: it listens, waits for the app's hello, sends each command in order, prints every answer as
one JSON line, saves pictures, then closes. The app dials again, so the next run reconnects. Standard library only.

usage: scripts/bridge.py [--port P] [--out DIR] [--timeout S] COMMAND...
COMMAND is a JSON object ({"cmd": "go", "route": [...]}) or a shorthand:
  state | snapshot | pause | resume
  shot[:NAME]              a picture into DIR/NAME.png (shot-<n> by default)
  press:ACTION             presses and lets go of one InputMap action (ui_accept, screen_back, carousel_right...)
  hold:ACTION / release:ACTION
  sleep:MS                 waits on this side, the app's animations playing meanwhile
  pick:X,Y                 the controls under a point
  reload:FILE...           sends data files of app/ as they are on disk (reload:app/data/studio_lights.json), and
                           shows them without restarting
  launch:FOLDER:T          holds the selected console in its launch.json's animation at T seconds
                           (launch:gb:1.2); `launch:stop` ends it
Exit 0 when every answer is ok, 1 otherwise, 2 when no app connected.
"""
import argparse, asyncio, base64, hashlib, json, os, struct, sys

GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
APP = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "app")


async def handshake(reader, writer):
    request = await reader.readuntil(b"\r\n\r\n")
    key = next(line.split(b":", 1)[1].strip() for line in request.split(b"\r\n")
               if line.lower().startswith(b"sec-websocket-key"))
    accept = base64.b64encode(hashlib.sha1(key + GUID.encode()).digest())
    writer.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                 b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n")


async def read_message(reader, writer):
    """One whole message's payload. Answers pings, follows continuation frames."""
    parts = []
    while True:
        b0, b1 = await reader.readexactly(2)
        fin, opcode, length = b0 & 0x80, b0 & 0x0F, b1 & 0x7F
        if length == 126:
            length = struct.unpack(">H", await reader.readexactly(2))[0]
        elif length == 127:
            length = struct.unpack(">Q", await reader.readexactly(8))[0]
        mask = await reader.readexactly(4) if b1 & 0x80 else None
        payload = await reader.readexactly(length)
        if mask:
            payload = bytes(c ^ mask[i % 4] for i, c in enumerate(payload))
        if opcode == 0x8:
            raise ConnectionError("the app closed the connection")
        if opcode == 0x9:
            send_frame(writer, 0xA, payload)
            continue
        parts.append(payload)
        if fin:
            return b"".join(parts)


def send_frame(writer, opcode, payload):
    n = len(payload)
    size = bytes([n]) if n < 126 else bytes([126]) + struct.pack(">H", n) if n < 65536 \
        else bytes([127]) + struct.pack(">Q", n)
    writer.write(bytes([0x80 | opcode]) + size + payload)


def expand(arg, shot_count):
    if arg.startswith("{"):
        return [json.loads(arg)]
    name, _, value = arg.partition(":")
    if name in ("state", "snapshot", "pause", "resume"):
        return [{"cmd": name}]
    if name == "shot":
        return [{"cmd": "shot", "_name": value or f"shot-{shot_count}"}]
    if name in ("press", "hold", "release"):
        steps = [] if name == "release" else [{"cmd": "tune", "target": "input", "values": {"action": value, "pressed": True}}]
        if name != "hold":
            steps.append({"cmd": "tune", "target": "input", "values": {"action": value, "pressed": False}})
        return steps + ([{"_sleep": 100}] if name == "press" else [])
    if name == "sleep":
        return [{"_sleep": float(value)}]
    if name == "reload":
        return [{"cmd": "reload", "replay": False, "files": [
            {"path": "res://" + os.path.relpath(path, APP), "data": base64.b64encode(open(path, "rb").read()).decode()}
            for path in value.split(",")]}]
    if name == "launch":
        if value == "stop":
            return [{"cmd": "tune", "target": "launch", "values": {"stop": True}}]
        folder, _, at = value.partition(":")
        with open(os.path.join(APP, "carousel", "consoles", folder, "launch.json"), encoding="utf-8") as file:
            steps = json.load(file)
        return [{"cmd": "tune", "target": "launch", "values": {
            "console": folder, "steps": steps["steps"], "choice": steps["choice"], "t": float(at or 0)}}]
    if name == "pick":
        x, y = value.split(",")
        return [{"cmd": "pick", "x": float(x), "y": float(y)}]
    sys.exit(f"unknown command: {arg}")


async def session(args, reader, writer):
    """Sends every command to the app that connected; whether an answer was not ok."""
    await handshake(reader, writer)
    print((await read_message(reader, writer)).decode())
    failed, shots, next_id = False, 0, 1
    for arg in args.commands:
        for message in expand(arg, shots):
            if "_sleep" in message:
                await asyncio.sleep(message["_sleep"] / 1000)
                continue
            name = message.pop("_name", None)
            message["id"] = next_id
            next_id += 1
            send_frame(writer, 0x1, json.dumps(message).encode())
            answer = json.loads(await asyncio.wait_for(read_message(reader, writer), args.timeout))
            if answer.get("cmd") == "shot" and answer.get("ok"):
                picture = await asyncio.wait_for(read_message(reader, writer), args.timeout)
                shots += 1
                path = os.path.join(args.out, f"{name or f'shot-{shots}'}.png")
                with open(path, "wb") as file:
                    file.write(picture)
                answer["saved"] = os.path.abspath(path)
            failed |= answer.get("ok") is not True
            print(json.dumps(answer))
    send_frame(writer, 0x8, b"")
    await writer.drain()
    writer.close()
    return failed


async def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", type=int, default=5201)
    parser.add_argument("--out", default=".")
    parser.add_argument("--timeout", type=float, default=30, help="seconds to wait for each answer")
    parser.add_argument("commands", nargs="+")
    args = parser.parse_args()
    os.makedirs(args.out, exist_ok=True)
    met = asyncio.Event()
    done = asyncio.get_running_loop().create_future()

    async def connected(reader, writer):
        if met.is_set():
            writer.close()
            return
        met.set()
        try:
            done.set_result(await session(args, reader, writer))
        except Exception as error:
            done.set_exception(error)

    server = await asyncio.start_server(connected, "127.0.0.1", args.port)
    try:
        # The app dials every 2 s.
        await asyncio.wait_for(met.wait(), 8)
    except asyncio.TimeoutError:
        print(json.dumps({"error": f"no app connected on port {args.port} within 8 s"}))
        sys.exit(2)
    failed = await done
    server.close()
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    asyncio.run(main())
