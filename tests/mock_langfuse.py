"""Mock Langfuse server for the tests: accepts OTLP/HTTP protobuf, writes one JSON line per span to <out>.

Run: uv run --no-project --with opentelemetry-proto python tests/mock_langfuse.py <port-file> <out.jsonl> <pk> <sk>
GET /api/public/projects returns {"data":[{"name":"demo"}]} when Basic auth is correct.
"""
import base64
import gzip
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

from opentelemetry.proto.collector.trace.v1.trace_service_pb2 import ExportTraceServiceRequest

PORT_FILE, OUT, PK, SK = sys.argv[1:5]
AUTH = "Basic " + base64.b64encode(f"{PK}:{SK}".encode()).decode()


def val(v):
    kind = v.WhichOneof("value")
    if kind == "array_value":
        return [val(x) for x in v.array_value.values]
    return getattr(v, kind) if kind else None


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _auth_ok(self):
        # simulate Cloudflare Browser Integrity Check: block urllib's default UA
        if self.headers.get("User-Agent", "").startswith("Python-urllib"):
            self.send_response(403)
            self.end_headers()
            return False
        if self.headers.get("Authorization") != AUTH:
            self.send_response(401)
            self.end_headers()
            return False
        return True

    def do_GET(self):
        if not self._auth_ok():
            return
        body = json.dumps({"data": [{"name": "demo"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        data = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if not self._auth_ok():
            return
        if self.headers.get("Content-Encoding") == "gzip":
            data = gzip.decompress(data)
        req = ExportTraceServiceRequest()
        req.ParseFromString(data)
        with open(OUT, "a", encoding="utf-8") as f:
            for rs in req.resource_spans:
                svc = {a.key: val(a.value) for a in rs.resource.attributes}.get("service.name")
                for ss in rs.scope_spans:
                    for s in ss.spans:
                        f.write(json.dumps({
                            "path": self.path, "service": svc, "name": s.name,
                            "trace_id": s.trace_id.hex(), "span_id": s.span_id.hex(),
                            "parent": s.parent_span_id.hex(),
                            "start": s.start_time_unix_nano, "end": s.end_time_unix_nano,
                            "attrs": {a.key: val(a.value) for a in s.attributes},
                        }, ensure_ascii=False) + "\n")
        self.send_response(200)
        self.send_header("Content-Type", "application/x-protobuf")
        self.end_headers()


srv = HTTPServer(("127.0.0.1", 0), H)
open(PORT_FILE, "w").write(str(srv.server_address[1]))
srv.serve_forever()
