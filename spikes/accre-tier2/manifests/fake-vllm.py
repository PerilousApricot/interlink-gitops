#!/usr/bin/env python3
"""fake-vllm: minimal OpenAI-compatible server with mutable vLLM-style metrics.
Env: REPLICA_ID (name), PORT (8000). GET /metrics, /health;
POST /v1/chat/completions; GET /admin/set?cache=0.8&queue=2&running=1"""
import json, os, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

STATE = {"cache": float(os.environ.get("INIT_CACHE", "0.1")),
         "running": float(os.environ.get("INIT_RUNNING", "0")),
         "queue": float(os.environ.get("INIT_QUEUE", "0"))}
LOCK = threading.Lock()
LAST = ""
REPLICA = os.environ.get("REPLICA_ID", "replica-?")
MODEL = os.environ.get("MODEL_NAME", "tier2/mix-model")

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"  # chunked SSE needs HTTP/1.1 framing
    def _send(self, code, body, ctype="application/json"):
        raw = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.path.startswith("/metrics"):
            with LOCK:
                m = "\n".join([
                    "# HELP vllm:gpu_cache_usage_perc GPU-used Cache usage fraction",
                    "# TYPE vllm:gpu_cache_usage_perc gauge",
                    f'vllm:gpu_cache_usage_perc{{model_name="{MODEL}"}} {STATE["cache"]}',
                    "# TYPE vllm:num_requests_waiting gauge",
                    f'vllm:num_requests_waiting{{model_name="{MODEL}"}} {STATE["queue"]}',
                    "# TYPE vllm:num_requests_running gauge",
                    f'vllm:num_requests_running{{model_name="{MODEL}"}} {STATE["running"]}',
                    "", ""])
            self._send(200, m, "text/plain; version=0.0.4")
        elif self.path.startswith("/health"):
            self._send(200, '{"status":"ok"}')
        elif self.path.startswith("/admin/set"):
            from urllib.parse import urlparse, parse_qs
            q = parse_qs(urlparse(self.path).query)
            with LOCK:
                for k in ("cache", "queue", "running"):
                    if k in q:
                        STATE[k] = float(q[k][0])
            self._send(200, json.dumps(STATE))
        elif self.path.startswith("/admin/state"):
            with LOCK:
                self._send(200, json.dumps(STATE))
        elif self.path.startswith("/admin/last"):
            self._send(200, LAST)
        else:
            self._send(404, '{"error":"nf"}')

    def do_POST(self):
        if (self.headers.get("Transfer-Encoding") or "").lower().count("chunked"):
            out = b""
            while True:
                line = self.rfile.readline().strip().split(b";")[0]
                try:
                    n = int(line, 16)
                except ValueError:
                    break
                if n == 0:
                    self.rfile.readline()
                    break
                out += self.rfile.read(n)
                self.rfile.readline()
            raw = out or b"{}"
        else:
            n = int(self.headers.get("Content-Length", 0))
            raw = self.rfile.read(n) or b"{}"
        global LAST
        LAST = raw.decode(errors="replace")
        try:
            req = json.loads(raw)
        except Exception:
            req = {}
        if "/v1/chat/completions" in self.path:
            if req.get("stream"):
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Cache-Control", "no-cache")
                self.send_header("Transfer-Encoding", "chunked")
                self.end_headers()
                def chunk(obj):
                    data = b"data: " + json.dumps(obj).encode() + b"\n\n"
                    self.wfile.write(hex(len(data))[2:].encode() + b"\r\n" + data + b"\r\n")
                    self.wfile.flush()
                first = {"id": f"chatcmpl-fake-{REPLICA}", "object": "chat.completion.chunk",
                         "created": 1, "model": req.get("model", MODEL),
                         "choices": [{"index": 0,
                                      "delta": {"role": "assistant",
                                                "content": f"hello from replica {REPLICA} "},
                                      "finish_reason": None}]}
                chunk(first)
                for i in range(11):
                    time.sleep(0.15)
                    chunk({"id": f"chatcmpl-fake-{REPLICA}", "object": "chat.completion.chunk",
                           "created": 1, "model": req.get("model", MODEL),
                           "choices": [{"index": 0, "delta": {"content": f"tok{i} "},
                                        "finish_reason": None}]})
                time.sleep(0.15)
                chunk({"id": f"chatcmpl-fake-{REPLICA}", "object": "chat.completion.chunk",
                       "created": 1, "model": req.get("model", MODEL),
                       "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]})
                self.wfile.write(b"0\r\n\r\n")
                self.wfile.flush()
                return
            body = {"id": f"chatcmpl-fake-{REPLICA}", "object": "chat.completion",
                    "created": 1, "model": req.get("model", MODEL),
                    "choices": [{"index": 0,
                                 "message": {"role": "assistant",
                                             "content": f"hello from replica {REPLICA}"},
                                 "finish_reason": "stop"}],
                    "usage": {"prompt_tokens": 1, "completion_tokens": 5,
                              "total_tokens": 6}}
            self._send(200, json.dumps(body))
        else:
            self._send(404, '{"error":"nf"}')

if __name__ == "__main__":
    port = int(os.environ.get("PORT", "8000"))
    ThreadingHTTPServer(("0.0.0.0", port), H).serve_forever()
