"""Disposable two-channel wire fixture. No native, browser, account or hardware access."""
import json
import os
import secrets
import socket
import sys
import threading
import time

root = os.environ['COMPUTER_USE_FIXTURE_ROOT']
host = socket.socket(fileno=int(os.environ['COMPANION_CUA_HOST_FD']))
host_file = host.makefile('r')
lock = threading.Lock()
active = None
retirements = 0
pending = []
mode = sys.argv[1] if len(sys.argv) > 1 else ''


def mark(name):
    with open(os.path.join(root, name), 'w') as handle:
        handle.write(str(os.getpid()))


def stdout(packet):
    sys.stdout.write(json.dumps(packet) + '\n')
    sys.stdout.flush()


def host_send(packet):
    host.sendall((json.dumps(packet) + '\n').encode())


def content(text, error=False):
    return {'content': [{'type': 'text', 'text': text}], 'isError': error}


def control():
    global active, retirements
    try:
        if mode in ('startup-client', 'startup-client-crash'):
            issue = dict(code='competing_client' if mode == 'startup-client' else 'cleanup_unconfirmed',phase='readiness',delivery='not_dispatched',cleanup='not_required' if mode == 'startup-client' else 'unconfirmed',recovery='wait_for_owner' if mode == 'startup-client' else 'inspect_native_retirement',correlationID='5d14a27b-91b3-4d3b-b2b7-454b1409c13b',blocker={'kind':'registered_connection','pid':123})
            host_send({'event':'startup_failed','protocol':1,'error':issue})
            os._exit(1)
        if mode == 'startup-failure':
            host_send({'event':'startup_failed','protocol':1,'error':dict(code='policy_expired',phase='readiness',delivery='not_dispatched',cleanup='not_required',recovery='reconnect',correlationID='5d14a27b-91b3-4d3b-b2b7-454b1409c13b')})
            os._exit(1)
        host_send({'event': 'ready', 'protocol': 1})
        for line in host_file:
            request = json.loads(line)
            with lock:
                if request['method'] == 'begin':
                    mark('begin')
                    if mode == 'delayed-begin':
                        time.sleep(0.2)
                    active = secrets.token_urlsafe(32)
                    if mode == 'lost-begin':
                        os._exit(0)
                    result = dict(lease=active, turnId=request['turnId'], epoch=1, ttlMs=request['ttlMs'])
                elif request['method'] == 'end':
                    assert active == request['lease']
                    retirements += 1
                    failed = mode == 'bad-cleanup' or mode in ('retry-cleanup', 'retry-cleanup-issue') and retirements == 1
                    if not failed:
                        active = None
                    mark('retirement-' + str(retirements))
                    if mode in ('retry-cleanup', 'retry-cleanup-issue'):
                        time.sleep(0.1)
                    for ident in pending:
                        stdout({'id': ident, 'result': content('retired', True)})
                    pending.clear()
                    mark('end-' + request['reason'])
                    result = dict(phase='failed' if failed else 'idle', cleanup='unconfirmed' if failed else 'confirmed')
                    if failed and mode == 'retry-cleanup-issue':
                        result['error'] = dict(code='cleanup_unconfirmed', phase='cleanup', delivery='unknown', cleanup='unconfirmed', recovery='reconnect', correlationID='09c39309-f862-415a-a32e-dac203ec5f17')
                else:
                    result = dict(phase='active' if active else 'idle')
                host_send({'id': request['id'], 'result': result})
    except (BrokenPipeError, ConnectionResetError):
        pass


mark('started')
with open(os.path.join(root, 'starts'), 'a') as handle:
    handle.write(str(os.getpid()) + '\n')
thread = threading.Thread(target=control, daemon=True)
thread.start()
for line in sys.stdin:
    request = json.loads(line)
    with lock:
        if request['method'] == 'initialize':
            stdout({'id': request['id'], 'result': dict(protocolVersion='2025-11-25', serverInfo=dict(name='companion-computer-use', version='fixture'), capabilities={})})
        elif request['method'] == 'tools/call':
            if request['params']['name'] == 'get_status':
                stdout({'id':request['id'],'result':content('ready')})
                continue
            args = request['params']['arguments']
            assert active and args['lease'] == active
            code = args.get('code', 'reset')
            if code == 'pending':
                pending.append(request['id'])
                mark('pending')
                continue
            if code == 'crash':
                os._exit(17)
            if code == 'malformed':
                stdout({'id': request['id'], 'result': {'content': [{'type': 'resource'}]}})
                continue
            if code == 'identity':
                result = content(json.dumps(dict(pid=os.getpid(), lease=active)))
            elif code == 'policy':
                result = content(os.environ['COMPANION_CUA_FOREGROUND'] + ':' + os.environ['COMPANION_CUA_COORDINATES'])
            elif code == 'image':
                result = {'content': [{'type': 'image', 'mimeType': 'image/png', 'data': 'aGVsbG8='}]}
            elif code == 'receipt':
                result = content('delivered')
                result['structuredContent'] = dict(outcome='unknown', nativePending=1, nativeCalls=[dict(delivery='dispatched', effect='unknown')])
            elif code == 'diagnostic-envelope':
                result = content(json.dumps({'meta': request['params'].get('_meta'), 'argumentKeys': sorted(args)}))
            elif code == 'structured-failure':
                result = content('fixture refusal', True)
                result['structuredContent'] = {'error': dict(code='stale_target', phase='dispatch', delivery='not_dispatched', cleanup='not_required', recovery='fresh_observation', correlationID='09c39309-f862-415a-a32e-dac203ec5f17')}
            else:
                result = content(code, code == 'failure')
            stdout({'id': request['id'], 'result': result})
if mode == 'delayed-exit':
    mark('closing')
    time.sleep(0.2)
thread.join(timeout=1)
mark('exited')
