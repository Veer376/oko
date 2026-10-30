"""Local-only Responses SSE fixture. No credentials or external services are read."""
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

root = Path(sys.argv[1])
lock = threading.Lock()
count = 0

# Independent snapshot of Groq's documented Responses request fields. Unknown
# fields must fail here just as they do upstream, including Codex-only metadata.
groq_fields = {'input', 'model', 'instructions', 'max_output_tokens', 'metadata',
               'parallel_tool_calls', 'reasoning', 'service_tier', 'store', 'stream',
               'temperature', 'text', 'tool_choice', 'tools', 'top_p', 'truncation', 'user'}

def event(kind, **data):
    return ('event: ' + kind + '\ndata: ' + json.dumps(dict(type=kind, **data)) + '\n\n').encode()

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path.endswith('/models'):
            self.send_response(302)
            self.send_header('Location', 'http://127.0.0.1:%d/redirected' % self.server.server_port)
            self.end_headers()
        else:
            (root / 'redirect-followed').write_text('unexpected')
            self.send_response(200)
            self.end_headers()

    def do_POST(self):
        global count
        body = json.loads(self.rfile.read(int(self.headers.get('Content-Length', 0))))
        with lock:
            count += 1
            index = count
            (root / ('request-%d.json' % index)).write_text(json.dumps(dict(path=self.path, headers={key.lower(): value for key, value in self.headers.items()}, body=body)))
        if '/groq/' in self.path and body.keys() - groq_fields:
            field = sorted(body.keys() - groq_fields)[0]
            data = json.dumps(dict(error=dict(message='unknown field %s in request body' % field, type='invalid_request_error'))).encode()
            self.send_response(400)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if '/groq/' in self.path and isinstance(body.get('input'), list) and any(item.get('role') == 'developer' for item in body['input']):
            data = json.dumps(dict(error=dict(message='failed to template request: failed to render text output: minijinja: rendering failed: raise_exception: Unexpected message role.', type='invalid_request_error'))).encode()
            self.send_response(400)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if '/groq/' in self.path and any(tool.get('type') != 'function' for tool in body.get('tools', [])):
            data = b'{"error":{"message":"invalid JSON body","type":"invalid_request_error"}}'
            self.send_response(400)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if '/groq/' in self.path and any(key in body for key in ['previous_response_id', 'store', 'truncation', 'include', 'safety_identifier', 'prompt_cache_key', 'prompt']):
            data = b'{"error":{"message":"Unsupported Groq field was forwarded"}}'
            self.send_response(400)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if 'redirect' in self.path:
            self.send_response(302)
            self.send_header('Location', 'http://127.0.0.1:%d/redirected' % self.server.server_port)
            self.send_header('Content-Length', '0')
            self.end_headers()
            return
        if 'error' in self.path:
            data = json.dumps(dict(error=dict(message="Fixture context rejected " + self.headers.get('Authorization', '') + ' ' + self.headers.get('X-Fixture', ''), type='invalid_request_error', code='context_length_exceeded'))).encode()
            self.send_response(400)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if 'cancel' in self.path:
            time.sleep(3)
        tool = index == 1
        if tool:
            item = dict(id='item%d' % index, type='function_call', call_id='call_fixture', name='cua_repl_js' if '/groq/' in self.path else 'request_user_input', arguments=json.dumps(dict(code='TOOL_ARGUMENT_MARKER') if '/groq/' in self.path else dict(questions=[dict(id='destination', header='Question', question='Fixture question', options=[dict(label='A', description='Fixture A'), dict(label='B', description='Fixture B')])])), status='completed')
        else:
            part = dict(type='output_text', text='Fixture answer %d' % index, annotations=[])
            item = dict(id='item%d' % index, type='message', role='assistant', status='completed', phase='final_answer', content=[part])
        full = dict(id='resp%d' % index, object='response', created_at=int(time.time()), model=body['model'], status='completed', output=[item], usage=dict(input_tokens=10, output_tokens=2, total_tokens=12))
        data = event('response.created', response=dict(full, status='in_progress', output=[]))
        data += event('response.output_item.added', output_index=0, item=dict(item, status='in_progress'))
        if not tool:
            data += event('response.content_part.added', item_id=item['id'], output_index=0, content_index=0, part=dict(part, text=''))
            data += event('response.output_text.delta', item_id=item['id'], output_index=0, content_index=0, delta=part['text'])
            data += event('response.output_text.done', item_id=item['id'], output_index=0, content_index=0, text=part['text'])
            data += event('response.content_part.done', item_id=item['id'], output_index=0, content_index=0, part=part)
        data += event('response.output_item.done', output_index=0, item=item)
        data += event('response.completed', response=full)
        try:
            self.send_response(200)
            self.send_header('Content-Type', 'text/event-stream')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass

server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
(root / 'port').write_text(str(server.server_port))
server.serve_forever()
