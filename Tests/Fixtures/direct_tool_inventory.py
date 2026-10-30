"""Observe the installed runtime's emitted tools using synthetic localhost inference."""
import json
import os
import queue
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

root = Path(sys.argv[1])
configuration = json.loads((root / 'launch.json').read_text())
observed = []

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        observed.append(body)
        (root / 'request.json').write_text(json.dumps(body))
        data = b'{"error":{"message":"inventory captured"}}'
        self.send_response(400)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
arguments = configuration['arguments']
for key, value in {
    'model_provider': 'fixture', 'model_providers.fixture.name': 'Local inventory',
    'model_providers.fixture.base_url': 'http://127.0.0.1:%d/v1' % server.server_port,
    'model_providers.fixture.wire_api': 'responses', 'model_providers.fixture.requires_openai_auth': False,
    'model_providers.fixture.request_max_retries': 0, 'model_providers.fixture.stream_max_retries': 0,
}.items():
    arguments += ['-c', key + '=' + json.dumps(value)]
environment = {k: v for k, v in os.environ.items() if k in ['HOME', 'PATH', 'TMPDIR', 'USER', 'LANG']}
environment['CODEX_HOME'] = str(root / 'codex')
environment['PATH'] = configuration['path']
packets = queue.Queue()
with (root / 'stderr').open('w') as stderr:
    child = subprocess.Popen([configuration['executable']] + arguments, cwd=root,
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=stderr, text=True, env=environment)
    def read():
        for line in child.stdout:
            packets.put(json.loads(line))
    threading.Thread(target=read, daemon=True).start()
    def send(value):
        child.stdin.write(json.dumps(value) + '\n')
        child.stdin.flush()
    def reply(identifier):
        for _ in range(1000):
            packet = packets.get(timeout=15)
            if packet.get('id') == identifier:
                assert 'error' not in packet, packet
                return packet['result']
        raise RuntimeError('RPC reply missing')
    try:
        send(dict(id=1, method='initialize', params=dict(clientInfo=dict(name='direct_fixture', version='1'), capabilities=dict(experimentalApi=True))))
        reply(1)
        send(dict(method='initialized'))
        send(dict(id=2, method='thread/start', params=dict(model=configuration['model'], modelProvider='fixture',
            cwd=str(root), approvalPolicy='never', sandbox='read-only', ephemeral=True, dynamicTools=configuration['tools'])))
        thread = reply(2)['thread']['id']
        send(dict(id=3, method='turn/start', params=dict(threadId=thread, input=[dict(type='text', text='Synthetic tool inventory only.')], effort='none')))
        reply(3)
        for _ in range(1000):
            packet = packets.get(timeout=15)
            if packet.get('method') == 'turn/completed':
                break
        assert len(observed) == 1, len(observed)
        body = observed[0]
        tools = body.get('tools')
        if tools is None:
            tools = [tool for item in body.get('input', []) if item.get('type') == 'additional_tools' for tool in item['tools']]
        def functions(specs):
            for tool in specs:
                if tool.get('type') == 'namespace':
                    yield from functions(tool['tools'])
                else:
                    yield tool
        tools = list(functions(tools))
        (root / 'inventory.json').write_text(json.dumps(tools))
    except Exception:
        print((root / 'stderr').read_text()[-4000:], file=sys.stderr)
        raise
    finally:
        child.terminate()
        try:
            child.wait(timeout=5)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()
        server.shutdown()
        server.server_close()
