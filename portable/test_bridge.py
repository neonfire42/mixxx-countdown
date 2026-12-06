import json
import threading
import unittest
from unittest.mock import patch
from urllib.request import urlopen
from http.server import ThreadingHTTPServer
from bridge import Telemetry, handler


class BridgeTest(unittest.TestCase):
    def test_http_and_expired_frame(self):
        telemetry = Telemetry()
        with ThreadingHTTPServer(("127.0.0.1", 0), handler(telemetry)) as server:
            runner = threading.Thread(target=server.serve_forever)
            runner.start()
            url = f"http://127.0.0.1:{server.server_port}/decks"
            try:
                with urlopen(url) as response:
                    self.assertFalse(json.load(response)["live"])
                for message in ([0xE0, 24, 0], [0xB0, 111, 30], [0xB0, 112, 1], [0xB0, 110, 3],
                                [0xE1, 0, 0], [0xB1, 110, 1]):
                    telemetry.receive((message, 0))
                with urlopen(url) as response:
                    payload = json.load(response)
                    self.assertEqual(payload["decks"], [
                        {"state": "playing", "remaining": 24, "remainingPercent": 30, "endOfTrack": True},
                        {"state": "paused"},
                    ])
                with patch("bridge.time.monotonic", return_value=telemetry.updated_at + 3):
                    self.assertFalse(telemetry.snapshot()["live"])
            finally:
                server.shutdown()
                runner.join()
