"""Deterministic local wire fixture; no Codex, credentials, model or microphone."""
import json
import os
import sys
import time

if 'blocked-stdin' in sys.argv:
    time.sleep(60)
    sys.exit(0)

turn_number = 0
active = None
tool_turn = None

def send(packet):
    sys.stdout.write(json.dumps(packet, ensure_ascii=False) + '\n')
    sys.stdout.flush()

def reply(request, result):
    send({'id': request['id'], 'result': result})

def event(method, turn_id, **fields):
    send({'method': method, 'params': dict(threadId='fixture-thread', turnId=turn_id, **fields)})

def finish(turn, text, status='completed'):
    global active
    event('item/completed', turn, item={'type': 'agentMessage', 'id': 'answer', 'text': text, 'phase': 'final_answer'})
    event('turn/completed', turn, turn={'id': turn, 'status': status})
    if active == turn:
        active = None

for line in sys.stdin:
    request = json.loads(line)
    method = request.get('method')
    if method is None:
        if request.get('id') in ('tool-call', 'unknown-call'):
            finish(tool_turn, 'tool response received')
        continue
    params = request.get('params', {})
    if method == 'initialize':
        if 'stall-initialize' in sys.argv:
            continue
        reply(request, {'userAgent': 'Codex Desktop/0.157.0 fixture', 'codexHome': os.environ['CODEX_HOME']})
    elif method == 'initialized':
        pass
    elif method == 'account/read':
        reply(request, {'account': {'type': 'chatgpt'}, 'requiresOpenaiAuth': False})
    elif method == 'config/read':
        reply(request, {'fixturePID': os.getpid(), 'home': os.environ['CODEX_HOME'], 'activeTurn': active})
    elif method in ('thread/start', 'thread/resume'):
        if params.get('threadId') == 'missing-thread':
            send({'id': request['id'], 'error': {'code': -32600, 'message': 'missing thread'}})
        else:
            reply(request, {'thread': {'id': 'fixture-thread'}})
    elif method == 'turn/start':
        turn_number += 1
        active = 'turn-' + str(turn_number)
        prompt = params['input'][0]['text']
        if prompt == 'reject':
            send({'id': request['id'], 'error': {'code': -32602, 'message': 'fixture invalid input'}})
            continue
        if prompt == 'malformed':
            sys.stdout.write('not-json\n'); sys.stdout.flush(); continue
        if prompt == 'stderr':
            sys.stderr.write('{"Authorization":"Bearer private-fixture-token"}\n'); sys.stderr.flush()
        if prompt == 'early':
            early_turn = active
            finish(early_turn, 'नमस्ते early completion')
            reply(request, {'turn': {'id': early_turn}})
            continue
        reply(request, {'turn': {'id': active}})
        if prompt == 'hold':
            event('item/agentMessage/delta', active, itemId='answer', delta='partial')
        elif prompt in ('tool', 'unknown'):
            tool_turn = active
            send({'id': 'tool-call' if prompt == 'tool' else 'unknown-call',
                  'method': 'item/tool/call' if prompt == 'tool' else 'future/unknown',
                  'params': {'threadId': 'fixture-thread', 'turnId': active, 'callId': 'call-1',
                             'tool': 'fixture', 'arguments': {'value': 42}}})
        elif prompt == 'eof':
            sys.exit(0)
        elif prompt == 'wrong-turn':
            finish('old-turn', 'obsolete text')
            finish(active, 'current text')
        elif prompt == 'inspect-input':
            finish(active, json.dumps(params['input']))
        elif prompt == 'mixed':
            event('item/started', active, item={'type': 'agentMessage', 'id': 'comment', 'text': '', 'phase': 'commentary'})
            event('item/agentMessage/delta', active, itemId='comment', delta='planning')
            event('item/started', active, item={'type': 'commandExecution', 'id': 'cmd'})
            event('item/agentMessage/delta', active, itemId='answer', delta='par')
            finish(active, 'authoritative final')
        else:
            finish(active, 'answer ' + prompt)
    elif method == 'turn/interrupt':
        reply(request, {})
        finish(params['turnId'], '', 'interrupted')
    elif method == 'account/login/start':
        reply(request, {'authUrl': 'https://auth.openai.com/fixture', 'loginId': 'login-1'})
    else:
        send({'id': request['id'], 'error': {'code': -32601, 'message': 'unsupported'}})
