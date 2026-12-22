"""Generated receiver for the Apollo capture client contract test."""

import json
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Receiver(BaseHTTPRequestHandler):
    requests = []
    redirects = []
    pair_requests = []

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
            bearer = self.headers["Authorization"]
            fixture_pairs = {
                "Bearer generated-pair-a-e2ff96fc-974f-4e8d-a5a2-f03a5133b1a7": "A",
                "Bearer generated-pair-b-579dfaa7-4e0c-4c45-9aa4-a16637651ee7": "B",
            }
            assert bearer == "Bearer generated-fixture-token" or bearer in fixture_pairs
            assert self.headers["Content-Type"] == "application/json"
            request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            assert request["url"] == "https://www.reddit.com/comments/abc123/"
            assert request["context_url"] == "https://gelbooru.com/index.php?page=post&s=view&id=123"
            expected = {"url", "context_url", "requestId", "action"}
            if request["requestId"] != "fixture-whole-1":
                expected |= {"page", "attachment_id"}
                assert request["page"] == 6 and request["attachment_id"] == "media6"
            assert set(request) == expected
            status = 409 if request["requestId"] == "fixture-conflict" else 200
            receipt = {key: request[key] for key in ("requestId", "url", "page", "attachment_id") if key in request}
            if bearer in fixture_pairs:
                pair = fixture_pairs[bearer]
                self.pair_requests.append((pair, request))
                # The actual receiver may accept an absent intent on retry
                # under a replacement pair. Deliberately allow that here;
                # the client must prevent the wrong-pair request itself.
                if request["action"] == "submit":
                    status = 503 if pair == "A" else 200
                    receipt["state"] = "failed"
                else:
                    receipt["state"] = "saved"
            else:
                self.requests.append(request)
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
        assert [(pair, request["action"]) for pair, request in Receiver.pair_requests] == [
            ("A", "submit"), ("B", "submit"), ("A", "retry"), ("B", "retry"),
        ]
        first_a, first_b, retry_a, retry_b = [request for _, request in Receiver.pair_requests]
        assert first_a["requestId"] != first_b["requestId"]
        assert {k: v for k, v in first_a.items() if k != "action"} == {k: v for k, v in retry_a.items() if k != "action"}
        assert {k: v for k, v in first_b.items() if k != "action"} == {k: v for k, v in retry_b.items() if k != "action"}
        print("Generated receiver observed two pairings, distinct occurrences, and zero cross-pair retries")
        print("Generated receiver observed both actions and identical retry scope")
    finally:
        server.shutdown()
        thread.join()
