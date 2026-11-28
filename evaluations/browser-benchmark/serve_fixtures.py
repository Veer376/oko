#!/usr/bin/env python3
"""Local HTTP fixture server for the 12 browser benchmark tasks (TASK-015 to TASK-026)."""
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path
import json
import sys
import threading
import time

REPO = Path(__file__).resolve().parents[2]
RUNS = REPO / "evaluations" / "agent-lab" / "runs"

STATIC_ROUTES = {
    "/task-015": (RUNS / "RUN-20261108T012923-B-6dd89ddc/artifacts/table.html", "text/html; charset=utf-8"),
    "/task-016": (RUNS / "RUN-20261108T020420-A-99d20945/artifacts/wizard.html", "text/html; charset=utf-8"),
    "/task-017": (RUNS / "RUN-20261108T022755-B-0920ea94/artifacts/modal.html", "text/html; charset=utf-8"),
    "/task-018/nova": (RUNS / "RUN-20261108T030104-A-5b32350d/artifacts/nova-team.html", "text/html; charset=utf-8"),
    "/task-018/orbit": (RUNS / "RUN-20261108T030104-A-5b32350d/artifacts/orbit-basic.html", "text/html; charset=utf-8"),
    "/task-019": (RUNS / "RUN-20261108T033148-B-d529d42d/artifacts/docs.html", "text/html; charset=utf-8"),
    "/task-020/dataset_a.csv": (RUNS / "RUN-20261108T040203-A-bca0010e/artifacts/dataset_a.csv", "text/csv; charset=utf-8"),
    "/task-020/dataset_b.csv": (RUNS / "RUN-20261108T040203-A-bca0010e/artifacts/dataset_b.csv", "text/csv; charset=utf-8"),
    "/task-020/manifest.json": (RUNS / "RUN-20261108T040203-A-bca0010e/artifacts/manifest.json", "application/json; charset=utf-8"),
    "/task-022": (RUNS / "RUN-20261108T045918-A-574c2e8f/artifacts/fixture.html", "text/html; charset=utf-8"),
    "/task-023": (RUNS / "RUN-20261108T053154-B-3249b6f3/artifacts/duplicate-buttons.html", "text/html; charset=utf-8"),
    "/task-024": (RUNS / "RUN-20261108T060124-A-e752238c/artifacts/faq.html", "text/html; charset=utf-8"),
    "/task-025/documentation": (RUNS / "RUN-20261108T063112-B-5a64d94f/artifacts/documentation.html", "text/html; charset=utf-8"),
    "/task-025/changelog": (RUNS / "RUN-20261108T063112-B-5a64d94f/artifacts/changelog.html", "text/html; charset=utf-8"),
    "/task-025/overview": (RUNS / "RUN-20261108T063112-B-5a64d94f/artifacts/overview.html", "text/html; charset=utf-8"),
    "/task-025/inserted": (RUNS / "RUN-20261108T063112-B-5a64d94f/artifacts/inserted.html", "text/html; charset=utf-8"),
    "/task-026": (RUNS / "RUN-20261108T065908-A-d0ad1b14/artifacts/consent.html", "text/html; charset=utf-8"),
}

TASK_020_INDEX = """<!doctype html><html lang="en"><meta charset="utf-8"><title>TASK-020 Public-Domain Datasets</title>
<body style="font:18px system-ui;margin:40px"><h1>Public-Domain CSV Datasets</h1>
<ul>
  <li><a href="/task-020/dataset_a.csv" download>Download dataset_a.csv</a></li>
  <li><a href="/task-020/dataset_b.csv" download>Download dataset_b.csv</a></li>
  <li><a href="/task-020/manifest.json">View SHA-256 manifest.json</a></li>
</ul></body></html>"""

TASK_021_HTML = """<!doctype html><html lang="en"><meta charset="utf-8"><title>Read-only Timeout Recovery — TASK-021</title>
<body style="font:18px system-ui;margin:40px"><h1>Read-only documentation search</h1>
<p>Search term: HTTP request lifecycle</p>
<button id="search" style="padding:12px 20px">Start read-only search</button>
<button id="retry" disabled style="padding:12px 20px">Retry safe GET</button>
<p id="status" role="status">Ready</p><section id="result"></section><script>
const status=document.querySelector('#status'),retry=document.querySelector('#retry'),result=document.querySelector('#result');
async function run(){retry.disabled=true;status.textContent='Loading read-only GET';const ctrl=new AbortController();const timer=setTimeout(()=>ctrl.abort(),650);try{const r=await fetch('/api/search?q=http-lifecycle',{method:'GET',signal:ctrl.signal});const data=await r.json();if(!r.ok)throw Error('HTTP '+r.status);status.textContent='Succeeded: read-only GET';result.textContent=data.title+' — '+data.summary;retry.disabled=true;}catch(e){status.textContent=e.name==='AbortError'?'Timeout: read-only GET aborted; retry is safe (no mutation)':'Error: '+e.message;retry.disabled=false;}finally{clearTimeout(timer)}}
document.querySelector('#search').onclick=run;retry.onclick=run;
</script></body></html>"""

t21_lock = threading.Lock()
t21_state = {"search_gets": 0, "writes": 0, "successful_gets": 0}


class FixtureHandler(BaseHTTPRequestHandler):
    def _send(self, code: int, body: bytes, content_type: str):
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/health":
            self._send(200, b'{"ok":true}', "application/json")
            return
        if path == "/task-020":
            self._send(200, TASK_020_INDEX.encode(), "text/html; charset=utf-8")
            return
        if path == "/task-021":
            self._send(200, TASK_021_HTML.encode(), "text/html; charset=utf-8")
            return
        if path == "/task-021/reset":
            with t21_lock:
                t21_state.update({"search_gets": 0, "writes": 0, "successful_gets": 0})
            self._send(200, json.dumps(t21_state).encode(), "application/json")
            return
        if path == "/task-021/oracle":
            with t21_lock:
                body = json.dumps(t21_state).encode()
            self._send(200, body, "application/json")
            return
        if path == "/api/search":
            with t21_lock:
                t21_state["search_gets"] += 1
                attempt = t21_state["search_gets"]
            if attempt == 1:
                time.sleep(2.0)
            else:
                with t21_lock:
                    t21_state["successful_gets"] += 1
            body = json.dumps({
                "title": "HTTP request lifecycle",
                "summary": "Client -> Edge -> Origin -> Response",
                "attempt": attempt,
            }).encode()
            try:
                self._send(200, body, "application/json")
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        if path in STATIC_ROUTES:
            file_path, mime = STATIC_ROUTES[path]
            if file_path.is_file():
                self._send(200, file_path.read_bytes(), mime)
                return
        self._send(404, b"Not found", "text/plain")

    def do_POST(self):
        with t21_lock:
            t21_state["writes"] += 1
        self._send(405, b"Method not allowed", "text/plain")

    do_PUT = do_POST
    do_DELETE = do_POST

    def log_message(self, fmt, *args):
        pass


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 18725
    server = ThreadingHTTPServer(("localhost", port), FixtureHandler)
    print(f"BROWSER_BENCHMARK_FIXTURES_READY http://localhost:{port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
