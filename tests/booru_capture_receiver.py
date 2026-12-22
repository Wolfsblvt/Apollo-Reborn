"""Generated receiver for the Apollo capture client contract test."""

import json
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Receiver(BaseHTTPRequestHandler):
    requests = []
    redirects = []

    def log_message(self, *_):
        pass

    def do_POST(self):
        if self.path.startswith("/redirect-"):
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            self.redirects.append(self.path)
            if self.path in ("/redirect-control", "/redirect-protected"):
                assert self.headers["Authorization"] == "Bearer generated-fixture-token"
                self.send_response(307)
                self.send_header("Location", self.path + "-target")
            else:
                self.send_response(204)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        try:
            assert self.path == "/companion/v1/capture"
            assert self.headers["Authorization"] == "Bearer generated-fixture-token"
            assert self.headers["Content-Type"] == "application/json"
            request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            assert request["url"] == "https://www.reddit.com/comments/abc123/"
            assert request["context_url"] == "https://gelbooru.com/index.php?page=post&s=view&id=123"
            expected = {"url", "context_url", "requestId", "action"}
            if request["requestId"] != "fixture-whole-1":
                expected |= {"page", "attachment_id"}
                assert request["page"] == 6 and request["attachment_id"] == "media6"
            assert set(request) == expected
            self.requests.append(request)
            status = 409 if request["requestId"] == "fixture-conflict" else 200
            receipt = {key: request[key] for key in ("requestId", "url", "page", "attachment_id") if key in request}
            receipt["state"] = "pending" if request["requestId"] == "fixture-image-1" and request["action"] == "submit" else "accepted"
            if request["requestId"] == "fixture-late-mismatch" and request["action"] == "status":
                receipt["state"] = "failed"
            if request["requestId"] == "fixture-wrong-id":
                receipt["attachment_id"] = "different-media"
            data = json.dumps(receipt).encode()
        except (AssertionError, KeyError, ValueError):
            status, data = 400, b"invalid generated capture request"
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


with ThreadingHTTPServer(("127.0.0.1", 0), Receiver) as server:
    thread = threading.Thread(target=server.serve_forever)
    thread.start()
    try:
        subprocess.run([sys.argv[1], f"http://127.0.0.1:{server.server_port}"], check=True, timeout=60)
        assert [(r["requestId"], r["action"]) for r in Receiver.requests] == [
            ("fixture-image-1", "submit"), ("fixture-image-1", "retry"),
            ("fixture-whole-1", "submit"), ("fixture-conflict", "submit"), ("fixture-wrong-id", "submit"),
            ("fixture-lost-reply", "submit"), ("fixture-lost-reply", "submit"),
            ("fixture-late-mismatch", "submit"), ("fixture-late-mismatch", "status"),
            ("fixture-cancel", "submit"),
        ]
        first, retry = Receiver.requests[:2]
        assert {k: v for k, v in first.items() if k != "action"} == {k: v for k, v in retry.items() if k != "action"}
        assert Receiver.requests[-5] == Receiver.requests[-4]
        assert {k: v for k, v in Receiver.requests[-3].items() if k != "action"} == {
            k: v for k, v in Receiver.requests[-2].items() if k != "action"
        }
        assert Receiver.redirects == ["/redirect-control", "/redirect-control-target", "/redirect-protected"]
        print("Generated receiver observed both actions and identical retry scope")
    finally:
        server.shutdown()
        thread.join()
