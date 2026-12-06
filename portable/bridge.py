"""Receive Mixxx deck MIDI and expose the latest complete frame over HTTP."""
import argparse
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Telemetry:
    def __init__(self):
        self.lock = threading.Lock()
        self.seconds = [0, 0]
        self.percent = [None, None]
        self.warning = [None, None]
        self.first = None
        self.latest = None
        self.updated_at = 0.0

    def receive(self, event, _=None):
        message, _delta = event
        if len(message) != 3:
            return
        status, first, second = message
        if status not in (0xE0, 0xE1, 0xB0, 0xB1):
            return
        deck = status & 1
        with self.lock:
            if status & 0xF0 == 0xE0:
                self.seconds[deck] = first + second * 128
            elif first == 111 and second <= 100:
                self.percent[deck] = second
            elif first == 112 and second <= 1:
                self.warning[deck] = bool(second)
            elif first == 110 and second < 16:
                value = self.decode(deck, second)
                self.percent[deck] = None
                self.warning[deck] = None
                if deck == 0:
                    self.first = value
                elif self.first is not None:
                    self.latest = [self.first, value]
                    self.first = None
                    self.updated_at = time.monotonic()

    def decode(self, deck, flags):
        if not flags & 1:
            return {"state": "empty"}
        if not flags & 2:
            return {"state": "paused"}
        if flags & 4:
            return {"state": "looping"}
        if flags & 8:
            return {"state": "reverse"}
        value = {"state": "playing", "remaining": self.seconds[deck]}
        if self.percent[deck] is not None:
            value["remainingPercent"] = self.percent[deck]
        if self.warning[deck] is not None:
            value["endOfTrack"] = self.warning[deck]
        return value

    def snapshot(self):
        with self.lock:
            if self.latest is None or time.monotonic() - self.updated_at >= 3:
                return {"live": False, "decks": []}
            return {"live": True, "decks": self.latest}


def handler(telemetry):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != "/decks":
                self.send_error(404)
                return
            body = json.dumps(telemetry.snapshot()).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port-name", default="Pebble Countdown")
    args = parser.parse_args()

    import rtmidi

    telemetry = Telemetry()
    midi = rtmidi.MidiIn(name="Mixxx Countdown Bridge")
    midi.set_callback(telemetry.receive)
    if sys.platform.startswith("linux"):
        midi.open_virtual_port(args.port_name)
    else:
        ports = midi.get_ports()
        matches = [index for index, name in enumerate(ports)
                   if name == args.port_name or name.startswith(args.port_name + " ")]
        if len(matches) != 1:
            parser.error(f"Expected a single MIDI port named {args.port_name!r}. Found {ports!r}.")
        midi.open_port(matches[0])

    try:
        with ThreadingHTTPServer(("0.0.0.0", 8765), handler(telemetry)) as server:
            print("Listening on TCP 8765. Path: /decks", flush=True)
            server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        midi.close_port()


if __name__ == "__main__":
    main()
