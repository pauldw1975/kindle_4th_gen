"""Serve a native grayscale card on the Kindle's test Wi-Fi network."""

import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
from io import BytesIO
import sys
from time import monotonic
from urllib.error import URLError

from render_live_forecast import forecast_for_zip, live_card


class CardServer(HTTPServer):
    def __init__(self, address, zip_code, verify_refresh):
        self.zip_code = zip_code
        self.verify_refresh = verify_refresh
        self.confirmed = set()
        self.payload = b""
        self.png = b""
        self.digest = ""
        self.next_render = 0
        super().__init__(address, CardHandler)

    def update(self):
        if monotonic() < self.next_render:
            return
        location, forecast = forecast_for_zip(self.zip_code)
        label = f"Wi-Fi refresh {min(len(self.confirmed) + 1, 2)}" if self.verify_refresh else "Wi-Fi"
        image, _, _, _ = live_card(location, forecast, refresh_label=label)
        self.payload = image.tobytes()
        png = BytesIO()
        image.save(png, format="PNG")
        self.png = png.getvalue()
        self.digest = hashlib.sha256(self.payload).hexdigest()
        self.next_render = monotonic() + 60

    def confirm(self, digest):
        if digest not in self.confirmed:
            self.confirmed.add(digest)
            print(f"Kindle confirmed refresh {len(self.confirmed)} with card SHA-256 {digest}", flush=True)
            if self.verify_refresh and len(self.confirmed) == 1:
                self.next_render = 0


class CardHandler(BaseHTTPRequestHandler):
    def send_bytes(self, body, content_type):
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path in ("/card.gray", "/card.png"):
            try:
                self.server.update()
            except (URLError, TimeoutError, KeyError, ValueError) as error:
                print(f"Forecast update failed ({error}).", file=sys.stderr, flush=True)
                if not self.server.payload:
                    self.send_error(503)
                    return
            if self.path == "/card.png":
                self.send_bytes(self.server.png, "image/png")
            else:
                self.send_bytes(self.server.payload, "application/octet-stream")
        elif self.path == f"/rendered/{self.server.digest}" and self.server.digest:
            self.server.confirm(self.server.digest)
            self.send_bytes(b"OK\n", "text/plain")
        else:
            self.send_error(404)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bind", required=True)
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--zip", required=True)
    parser.add_argument("--verify-refresh", action="store_true", help="Display two distinct test markers")
    args = parser.parse_args()
    with CardServer((args.bind, args.port), args.zip, args.verify_refresh) as server:
        server.update()
        print(f"Weather card ready at http://{args.bind}:{args.port}/card.gray", flush=True)
        server.serve_forever()


if __name__ == "__main__":
    main()
