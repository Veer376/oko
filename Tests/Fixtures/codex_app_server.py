"""Deterministic local wire fixture; no Codex, credentials, model or microphone."""
import json
import os
import sys
import time
import subprocess
import base64
import struct
import zlib

if 'blocked-stdin' in sys.argv:
    time.sleep(60)
    sys.exit(0)

turn_number = 0
active = None
tool_turn = None
turn_inputs = {}
completed_turns = []
request_log = []
current_thread = "fixture-thread"
configuration = {'model': 'gpt-6-luna'}
permission_replies = []
signed_in = 'signed-out' not in sys.argv
if 'group-child' in sys.argv:
    marker = os.path.join(os.path.dirname(os.environ['CODEX_HOME']), 'child-heartbeat')
    child_script = (
        'import signal,time\nsignal.signal(signal.SIGTERM,signal.SIG_IGN)\n'
        'while True:\n with open(' + repr(marker) + ',"a") as f: f.write(".")\n time.sleep(.01)'
    )
    subprocess.Popen([sys.executable, '-c', child_script],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def send(packet):
    sys.stdout.write(json.dumps(packet, ensure_ascii=False) + '\n')
    sys.stdout.flush()

def reply(request, result):
    send({'id': request['id'], 'result': result})

def event(method, turn_id, **fields):
    send({'method': method, 'params': dict(threadId=current_thread, turnId=turn_id, **fields)})

def finish(turn, text, status='completed'):
    global active
    event('item/completed', turn, item={'type': 'agentMessage', 'id': 'answer', 'text': text, 'phase': 'final_answer'})
    event('turn/completed', turn, turn={'id': turn, 'status': status, 'startedAt': 1700000000, 'completedAt': 1700000002, 'durationMs': 2000})
    if turn in turn_inputs:
        completed_turns.append({'id': turn, 'status': status, 'startedAt': 1700000000, 'completedAt': 1700000002, 'durationMs': 2000, 'items': [
            {'type': 'userMessage', 'id': 'user-' + turn, 'content': turn_inputs[turn]},
            {'type': 'agentMessage', 'id': 'answer', 'text': text, 'phase': 'final_answer'}]})
    if active == turn:
        active = None

BLOCK_DRAFT = "Here's a draft.\n\n```oko insert_here replace=all\nHi Priya,\nThanks\n```"
BLOCK_PIECES = ["Here's a ", "draft.\n\n``", "`oko insert", "_here replace=all\nHi Pri", "ya,\nThanks\n`", "``"]

def stream_message(turn, item_id, pieces, phase='final_answer', started=True, final=None):
    """One assistant message: optional start, its deltas, and unless final is False its completion."""
    if started:
        event('item/started', turn, item={'type': 'agentMessage', 'id': item_id, 'text': '', 'phase': phase})
    for piece in pieces:
        event('item/agentMessage/delta', turn, itemId=item_id, delta=piece)
    if final is not False:
        event('item/completed', turn, item={'type': 'agentMessage', 'id': item_id, 'phase': phase,
                                            'text': ''.join(pieces) if final is None else final})

extra_skill_roots = []
for line in sys.stdin:
    request = json.loads(line)
    method = request.get('method')
    if method is None:
        if request.get('id') == 'question-request':
            finish(tool_turn, json.dumps(request.get('result')))
            continue
        if request.get('id') == 'resource-request':
            permission_replies.append(request.get('result'))
            request_log.append({'method': 'fixture/resourceResponse', 'params': request.get('result')})
            finish(tool_turn, json.dumps(request.get('result')))
            continue
        if request.get('id') in ('tool-call', 'unknown-call'):
            finish(tool_turn, 'tool response received')
        elif request.get('id') == 'companion-call':
            finish(tool_turn, json.dumps(request.get('result', {})))
        elif request.get('id') == 'early-tool-call':
            finish(tool_turn, 'early tool response received')
        continue
    params = request.get('params', {})
    request_log.append({'method': method, 'params': params})
    if method == 'initialize':
        if 'stall-initialize' in sys.argv:
            continue
        if 'hold-initialize' in sys.argv:
            root = os.path.dirname(os.environ['CODEX_HOME'])
            open(os.path.join(root, 'initialize-waiting'), 'w').close()
            while not os.path.exists(os.path.join(root, 'release-initialize')):
                time.sleep(0.01)
        reply(request, {'userAgent': 'Codex Desktop/0.157.0 fixture', 'codexHome': os.environ['CODEX_HOME'] + ('/different' if 'wrong-home' in sys.argv else '')})
    elif method == 'initialized':
        if 'notify-account-on-initialize' in sys.argv:
            send({'method': 'account/updated', 'params': {}})
    elif method == 'account/read':
        if 'revoked-account' in sys.argv or 'account-read-unavailable' in sys.argv:
            message = ('Your access token could not be refreshed because your refresh token was revoked. Please log out and sign in again.'
                       if 'revoked-account' in sys.argv else 'Your access token could not be refreshed. Network unavailable.')
            send({'id': request['id'], 'error': {'code': -32603, 'message': message}})
            continue
        if ('notify-account-during-read-once' in sys.argv and
                sum(r['method'] == 'account/read' for r in request_log) == 1):
            send({'method': 'account/updated', 'params': {}})
        if 'notify-account-during-read-always' in sys.argv:
            send({'method': 'account/updated', 'params': {}})
        reply(request, {'account': {'type': 'chatgpt', 'email': 'fixture@example.test', 'planType': 'plus'} if signed_in else None, 'requiresOpenaiAuth': True})
    elif method == 'account/rateLimits/read':
        reply(request, {'rateLimits': {'planType': 'plus', 'primary': {'usedPercent': 25, 'windowDurationMins': 300, 'resetsAt': 1800000000},
                                     'secondary': {'usedPercent': 50, 'windowDurationMins': 10080, 'resetsAt': 1800000000}},
                        'rateLimitsByLimitId': None})
    elif method == 'account/usage/read':
        reply(request, {'summary': {'lifetimeTokens': 123456}, 'dailyUsageBuckets': []})
    elif method == 'account/logout':
        signed_in = False
        reply(request, {})
    elif method == 'model/list':
        if 'hold-catalog' in sys.argv:
            root = os.path.dirname(os.environ['CODEX_HOME'])
            open(os.path.join(root, 'catalog-waiting'), 'w').close()
            while not os.path.exists(os.path.join(root, 'release-catalog')):
                time.sleep(0.01)
        if 'catalog-paged' in sys.argv or 'catalog-loop' in sys.argv:
            def native_model(name, hidden=False):
                levels = ['low', 'high', 'ultra', 'future-level']
                if 'catalog-removes-effort' in sys.argv and sum(r['method'] == 'model/list' for r in request_log) > 2:
                    levels = ['low']
                return {'id': name, 'model': name, 'displayName': name, 'hidden': hidden,
                        'defaultReasoningEffort': 'low', 'inputModalities': ['text'] if 'text-only-native' in sys.argv else ['text', 'image'],
                        'supportedReasoningEfforts': [{'reasoningEffort': x} for x in levels]}
            if not params.get('cursor'):
                reply(request, {'data': [native_model('gpt-6-luna')], 'nextCursor': 'second'})
            else:
                reply(request, {'data': [native_model('gpt-6-sol'), native_model('hidden-model', True)],
                                'nextCursor': 'second' if 'catalog-loop' in sys.argv else None})
            continue
        efforts = ['medium'] if 'unsupported-effort' in sys.argv else ['none', 'minimal', 'low', 'medium']
        reply(request, {'data': [{'id': 'gpt-6-luna', 'model': 'gpt-6-luna',
              'supportedReasoningEfforts': [{'reasoningEffort': effort} for effort in efforts]}], 'nextCursor': None})
    elif method == 'config/read':
        reply(request, {'fixturePID': os.getpid(), 'home': os.environ['CODEX_HOME'], 'activeTurn': active,
                        'requests': request_log, 'config': configuration, 'permissionReplies': permission_replies})
    elif method == 'config/batchWrite':
        if 'reject-permission-config' in sys.argv:
            send({'id': request['id'], 'error': {'code': -32602, 'message': 'permission config refused'}})
            continue
        for edit in params.get('edits', []):
            parts = edit['keyPath'].split('.')
            target = configuration
            for part in parts[:-1]:
                target = target.setdefault(part, {})
            if edit['value'] is None:
                target.pop(parts[-1], None)
            else:
                target[parts[-1]] = edit['value']
        reply(request, {'status': 'ok'})
    elif method == 'thread/inject_items':
        if 'hold-feedback' in sys.argv:
            continue
        elif 'reject-feedback' in sys.argv:
            send({'id': request['id'], 'error': {'code': -32000, 'message': 'Fixture feedback refused'}})
        else:
            reply(request, {})
    elif method == 'thread/backgroundTerminals/clean':
        if 'reject-terminal-clean' in sys.argv:
            send({'id': request['id'], 'error': {'code': -32000, 'message': 'Fixture terminal cleanup refused'}})
        else:
            reply(request, {})
    elif method == 'thread/backgroundTerminals/list':
        reply(request, {'data': [], 'nextCursor': None})
    elif method == 'skills/extraRoots/set':
        extra_skill_roots = params['extraRoots']
        reply(request, {})
    elif method == 'skills/list':
        cwd = params['cwds'][0]
        skills = [dict(name='fixture-skill', path=os.path.join(cwd, 'SKILL.md'), description='A fixture skill', scope='repo', enabled=True),
                  dict(name='disabled-skill', path=os.path.join(cwd, 'disabled', 'SKILL.md'), description='Disabled', scope='user', enabled=False)]
        for root in extra_skill_roots:
            if os.path.isdir(root):
                for name in os.listdir(root):
                    path = os.path.join(root, name, 'SKILL.md')
                    if os.path.isfile(path):
                        skills.append(dict(name=name, path=path, description='Bundled fixture', scope='user', enabled=True))
        reply(request, {'data': [dict(cwd=cwd, skills=skills, errors=[])]})
    elif method in ('thread/read', 'thread/turns/list', 'thread/items/list'):
        thread = params.get('threadId')
        if thread == 'missing-thread':
            send({'id': request['id'], 'error': {'code': -32600, 'message': 'missing thread'}})
            continue
        turns = completed_turns or [{'id': 'historic-turn', 'status': 'completed', 'startedAt': 1700000000, 'completedAt': 1700000002, 'durationMs': 2000, 'items': [
            {'type': 'userMessage', 'id': 'historic-user', 'content': [{'type': 'text', 'text': 'Earlier question'}]},
            {'type': 'agentMessage', 'id': 'historic-answer', 'phase': 'final_answer', 'text': 'Earlier answer'}]}]
        if thread == 'large-history':
            turns = [dict(id='history-' + str(n), status='completed', durationMs=2000, items=[
                dict(type='commandExecution', id='command-' + str(i), command='fixture', status='completed', aggregatedOutput='x' * 300000)
                for i in range(6)]) for n in range(3)]
        if method == 'thread/read':
            reply(request, {'thread': {'id': thread, 'cwd': '/fixture', 'turns': turns if params.get('includeTurns') else []}})
        else:
            if method == 'thread/turns/list':
                rows = [dict(t, items=[], itemsView='notLoaded') for t in turns]
            else:
                rows = [dict(turnId=t['id'] if thread != 'wrong-history-turn' else 'another-turn', item=i)
                        for t in turns if t['id'] == params.get('turnId') for i in t['items']]
            start = int(params.get('cursor', '0'))
            count = min(params['limit'], 1 if method == 'thread/turns/list' else 2)
            stop = start + count
            next_cursor = str(stop) if stop < len(rows) else None
            if thread == 'cycling-history':
                next_cursor = '0'
            if thread == 'stall-history' and method == 'thread/items/list':
                root = os.path.dirname(os.environ['CODEX_HOME'])
                open(os.path.join(root, 'history-waiting'), 'w').close()
                continue
            reply(request, {'data': rows[start:stop], 'nextCursor': next_cursor})
    elif method in ('thread/start', 'thread/resume'):
        if params.get('threadId') == 'missing-thread':
            send({'id': request['id'], 'error': {'code': -32600, 'message': 'missing thread'}})
        else:
            current_thread = params.get('threadId', 'fixture-thread')
            if method == 'thread/resume' and current_thread == 'large-history' and not params.get('excludeTurns'):
                reply(request, {'thread': {'id': current_thread, 'turns': [{'items': [{'text': 'x' * 3000000}]}]}})
            else:
                reply(request, {'thread': {'id': current_thread},
                                'activePermissionProfile': {'id': 'wrong-profile' if 'wrong-permission-profile' in sys.argv else params.get('permissions')}})
    elif method == 'turn/start':
        turn_number += 1
        active = 'turn-' + str(turn_number)
        prompt = params['input'][0].get('text', '') if params['input'] else ''
        turn_inputs[active] = params['input']
        if prompt == 'reject':
            send({'id': request['id'], 'error': {'code': -32602, 'message': 'fixture invalid input'}})
            continue
        if prompt == 'usage-limit':
            send({'id': request['id'], 'error': {'code': -32000, 'message': 'You’ve hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro), visit https://chatgpt.com/codex/settings/usage to purchase more credits or try again at 3:43 PM.'}})
            active = None
            continue
        if prompt == 'malformed':
            sys.stdout.write('not-json\n'); sys.stdout.flush(); continue
        if prompt == 'stderr':
            sys.stderr.write('{"Authorization":"Bearer private-fixture-token"}\n'); sys.stderr.flush()
        if prompt == 'early-wrong-turn':
            current_turn = active
            finish('obsolete', 'Must not reach timeline')
            finish(current_turn, 'Current early result')
            reply(request, {'turn': {'id': current_turn}})
            continue
        if prompt == 'early':
            early_turn = active
            finish(early_turn, 'नमस्ते early completion')
            reply(request, {'turn': {'id': early_turn}})
            continue
        if prompt == 'early-commentary':
            current_turn = active
            event('item/started', current_turn, item={'type': 'agentMessage', 'id': 'progress', 'text': '', 'phase': 'commentary'})
            event('item/agentMessage/delta', current_turn, itemId='progress', delta='Opening the file.')
            event('item/completed', current_turn, item={'type': 'agentMessage', 'id': 'progress', 'text': 'Opening the file.', 'phase': 'commentary'})
            finish(current_turn, 'Your file is open.')
            reply(request, {'turn': {'id': current_turn}})
            continue
        if prompt == 'block-early':
            current_turn = active
            stream_message(current_turn, 'answer', BLOCK_PIECES, final=False)
            finish(current_turn, BLOCK_DRAFT)
            reply(request, {'turn': {'id': current_turn}})
            continue
        if prompt == 'early-tool':
            tool_turn = active
            send({'id': 'early-tool-call', 'method': 'item/tool/call',
                  'params': {'threadId': current_thread, 'turnId': active, 'tool': 'fixture', 'arguments': {}}})
            time.sleep(0.1)
            open(os.path.join(os.path.dirname(os.environ['CODEX_HOME']), 'tool-acknowledged'), 'w').close()
            reply(request, {'turn': {'id': active}})
            continue
        reply(request, {'turn': {'id': active, 'status': 'inProgress', 'startedAt': 1700000000}})
        event('item/started', active, item={'type': 'userMessage', 'id': 'user-' + active, 'content': params['input']})
        event('item/completed', active, item={'type': 'userMessage', 'id': 'user-' + active, 'content': params['input']})
        if prompt == 'unload-thread':
            send({'method': 'thread/status/changed', 'params': {'threadId': current_thread, 'status': {'type': 'notLoaded'}}})
            finish(active, 'thread unloaded')
        elif prompt == 'auth-error':
            event('error', active, error={'message': 'Authentication expired', 'codexErrorInfo': 'unauthorized'}, willRetry=False)
            finish(active, '', 'failed')
        elif prompt == 'invalidate-auth':
            send({'method': 'account/updated', 'params': {'authMode': 'chatgpt'}})
            finish(active, 'account changed')
        elif prompt == 'reasoning':
            event('item/started', active, item={'type': 'reasoning', 'id': 'reason', 'summary': []})
            event('item/reasoning/summaryTextDelta', active, itemId='reason', delta='Checking.')
            event('item/agentMessage/delta', active, itemId='answer', delta='answer')
            finish(active, 'answer')
        elif prompt == 'usage':
            def usage(last_input, last_cached, last_output, total_input, total_cached, total_output):
                def part(i, c, o): return {'inputTokens': i, 'cachedInputTokens': c, 'cacheWriteInputTokens': 0,
                                           'outputTokens': o, 'reasoningOutputTokens': 5, 'totalTokens': i + o}
                event('thread/tokenUsage/updated', active, tokenUsage={
                    'last': part(last_input, last_cached, last_output),
                    'total': part(total_input, total_cached, total_output), 'modelContextWindow': 400000})
            send({'method': 'warning', 'params': {'threadId': current_thread, 'message': 'fixture warning text'}})
            event('error', active, willRetry=True, error={'message': 'fixture stream text',
                  'codexErrorInfo': {'responseStreamDisconnected': {'httpStatusCode': 502}}})
            event('model/rerouted', active, fromModel='fixture-a', toModel='fixture-b', reason='highRiskCyberActivity')
            # The thread already held 1,000 input and 100 output tokens before this turn.
            usage(2000, 1500, 40, 3000, 1500, 140)
            event('item/started', active, item={'type': 'commandExecution', 'id': 'cmd', 'command': 'pwd', 'cwd': '/fixture', 'status': 'inProgress'})
            event('item/completed', active, item={'type': 'commandExecution', 'id': 'cmd', 'command': 'pwd', 'cwd': '/fixture', 'status': 'completed', 'aggregatedOutput': '/fixture\n', 'exitCode': 0})
            event('item/started', active, item={'type': 'mcpToolCall', 'id': 'mcp', 'server': 'fixture', 'tool': 'look', 'status': 'inProgress'})
            event('item/started', active, item={'type': 'contextCompaction', 'id': 'compact'})
            event('thread/compacted', active)
            usage(2600, 2000, 60, 5600, 3500, 200)
            event('item/agentMessage/delta', active, itemId='answer', delta='counted')
            finish(active, 'counted')
        elif prompt == 'usage-failed':
            usage_turn = active
            event('error', usage_turn, willRetry=False, error={'message': 'fixture limit text', 'codexErrorInfo': 'usageLimitExceeded'})
            event('turn/completed', usage_turn, turn={'id': usage_turn, 'status': 'failed',
                  'error': {'message': 'fixture limit text', 'codexErrorInfo': 'usageLimitExceeded'}})
            active = None
        elif prompt == 'hold':
            event('item/agentMessage/delta', active, itemId='answer', delta='partial')
        elif prompt in ('large-image', 'failed-image'):
            image_item = {'type': 'imageGeneration', 'id': 'generated', 'status': 'inProgress',
                          'revisedPrompt': None, 'result': ''}
            event('item/started', active, item=image_item.copy())
            if prompt == 'large-image':
                def png_chunk(kind, data):
                    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
                image = (b'\x89PNG\r\n\x1a\n' + png_chunk(b'IHDR', struct.pack('>IIBBBBB', 1, 1, 8, 6, 0, 0, 0)) +
                         png_chunk(b'tEXt', b'Comment\x00' + b'A' * 2_300_000) +
                         png_chunk(b'IDAT', zlib.compress(b'\x00\xff\x00\x00\xff')) + png_chunk(b'IEND', b''))
                path = os.path.join(os.environ['CODEX_HOME'], 'generated.png')
                with open(path, 'wb') as handle:
                    handle.write(image)
                image_item.update(status='completed', result=base64.b64encode(image).decode(), savedPath=path)
                event('item/completed', active, item=image_item)
                finish(active, 'Image saved.')
            else:
                image_item.update(status='failed', failure={'type': 'usageLimitExceeded', 'limitId': 'images', 'resetsAt': None})
                event('item/completed', active, item=image_item)
                finish(active, 'Image generation failed.', 'failed')
            completed_turns[-1]['items'].insert(1, image_item)
        elif prompt in ('tool', 'unknown'):
            tool_turn = active
            send({'id': 'tool-call' if prompt == 'tool' else 'unknown-call',
                  'method': 'item/tool/call' if prompt == 'tool' else 'future/unknown',
                  'params': {'threadId': 'fixture-thread', 'turnId': active, 'callId': 'call-1',
                             'tool': 'fixture', 'arguments': {'value': 42}}})
        elif prompt in ('question', 'question-optional', 'question-three', 'question-three-blocking'):
            tool_turn = active
            send({'id': 'question-request', 'method': 'item/tool/requestUserInput',
                  'params': {'threadId': current_thread, 'turnId': active, 'itemId': 'question-item',
                             'isBlocking': prompt in ('question', 'question-three-blocking'), 'autoResolutionMs': 1,
                             'questions': [{'id': question_id, 'header': 'Destination', 'question': 'Where?',
                                            'isOther': True, 'isSecret': False,
                                            'options': [{'label': 'Local', 'description': 'Save locally'}]}
                                           for question_id in (['first', 'second', 'third'] if prompt.startswith('question-three') else ['destination'])]}})
        elif prompt in ('resource', 'resource-foreign'):
            tool_turn = active
            send({'id': 'resource-request', 'method': 'item/permissions/requestApproval',
                  'params': {'threadId': current_thread, 'turnId': 'obsolete' if prompt == 'resource-foreign' else active,
                             'itemId': 'permission-item', 'cwd': params.get('cwd', os.path.dirname(os.environ['CODEX_HOME'])),
                             'reason': 'Read a fixture file', 'permissions': {'fileSystem': {'read': ['/tmp/resource-fixture.txt']}}}})
            if prompt == 'resource-foreign':
                finish(active, 'foreign resource request ignored')
        elif prompt.startswith(('companion-tool:', 'companion-legacy-tool:', 'companion-direct-tool:', 'companion-old-direct-tool:')):
            tool_turn = active
            send({'id': 'companion-call', 'method': 'item/tool/call',
                  'params': {'threadId': current_thread, 'turnId': active,
                             'namespace': 'cua_repl' if prompt.startswith('companion-direct-tool:') else 'companion_cua' if prompt.startswith('companion-old-direct-tool:') else None,
                             'tool': 'js' if prompt.startswith(('companion-direct-tool:', 'companion-old-direct-tool:')) else 'companion_js' if prompt.startswith('companion-legacy-tool:') else 'cua_repl_js',
                             'arguments': {'code': prompt.split(':', 1)[1]}}})
        elif prompt in ('companion-reset', 'companion-legacy-reset', 'companion-direct-reset', 'companion-old-direct-reset'):
            tool_turn = active
            send({'id': 'companion-call', 'method': 'item/tool/call',
                  'params': {'threadId': current_thread, 'turnId': active,
                             'namespace': 'cua_repl' if prompt == 'companion-direct-reset' else 'companion_cua' if prompt == 'companion-old-direct-reset' else None,
                             'tool': 'js_reset' if prompt in ('companion-direct-reset', 'companion-old-direct-reset') else 'companion_js_reset' if prompt == 'companion-legacy-reset' else 'cua_repl_js_reset',
                             'arguments': {}}})
        elif prompt == 'foreign-tool':
            send({'id': 'foreign-call', 'method': 'item/tool/call',
                  'params': {'threadId': current_thread, 'turnId': 'obsolete', 'tool': 'fixture', 'arguments': {}}})
            time.sleep(0.1)
            finish(active, 'foreign tool refused')
        elif prompt == 'eof':
            sys.exit(0)
        elif prompt == 'wrong-turn':
            finish('old-turn', 'obsolete text')
            finish(active, 'current text')
        elif prompt.startswith('inspect-input'):
            finish(active, json.dumps(params['input']))
        elif prompt == 'timeline':
            event('item/started', active, item={'type': 'agentMessage', 'id': 'comment', 'text': '', 'phase': 'commentary'})
            event('item/agentMessage/delta', active, itemId='comment', delta='I am checking.')
            event('item/completed', active, item={'type': 'agentMessage', 'id': 'comment', 'text': 'Checked.', 'phase': 'commentary'})
            event('item/started', active, item={'type': 'commandExecution', 'id': 'cmd', 'command': 'pwd', 'cwd': '/fixture', 'status': 'inProgress'})
            event('item/commandExecution/outputDelta', active, itemId='cmd', delta='/fixt')
            event('item/completed', active, item={'type': 'commandExecution', 'id': 'cmd', 'command': 'pwd', 'cwd': '/fixture', 'status': 'completed', 'aggregatedOutput': '/fixture\n', 'exitCode': 0})
            event('item/started', active, item={'type': 'agentMessage', 'id': 'answer', 'text': '', 'phase': 'final_answer'})
            event('item/agentMessage/delta', active, itemId='answer', delta='Partial reply')
            finish(active, 'Final reply')
        elif prompt == 'block-stream':
            stream_message(active, 'answer', BLOCK_PIECES, final=False)
            finish(active, BLOCK_DRAFT)
        elif prompt == 'block-whole':
            finish(active, BLOCK_DRAFT + '\n\nLet me know.')
        elif prompt == 'block-commentary':
            stream_message(active, 'progress', BLOCK_PIECES, phase='commentary')
            finish(active, 'Done.')
        elif prompt == 'block-unclassified':
            # No item/started: the message cannot be told from commentary until it completes.
            stream_message(active, 'answer', BLOCK_PIECES + ['\nAfter.'], started=False, final=False)
            finish(active, BLOCK_DRAFT + '\nAfter.')
        elif prompt == 'block-unterminated':
            stream_message(active, 'first', ['Intro\n```oko insert_here\nstill wri', 'ting'])
            stream_message(active, 'answer', ['Second.'], final=False)
            finish(active, 'Second.')
        elif prompt == 'block-two':
            two = ['```oko insert_here\none\n```\nBetween.\n```oko actions\n', '[]\n```\nEnd.']
            stream_message(active, 'answer', two, final=False)
            finish(active, ''.join(two))
        elif prompt == 'block-mismatch':
            stream_message(active, 'answer', ['```oko insert_here\nstreamed\n```\nShown.'], final=False)
            finish(active, '```oko insert_here\nrewritten\n```\nFinal.')
        elif prompt == 'fence-tail':
            # The last line is a fence with no line break, which a scanner holds until the message ends.
            stream_message(active, 'answer', ['Code:\n```sh\nmake\n', '```', '\n``', '`'], final=False)
            finish(active, 'Code:\n```sh\nmake\n```\n```')
        elif prompt == 'mixed':
            event('item/started', active, item={'type': 'agentMessage', 'id': 'comment', 'text': '', 'phase': 'commentary'})
            event('item/agentMessage/delta', active, itemId='comment', delta='planning')
            event('item/started', active, item={'type': 'commandExecution', 'id': 'cmd'})
            event('item/agentMessage/delta', active, itemId='answer', delta='par')
            finish(active, 'authoritative final')
        else:
            finish(active, 'answer ' + prompt)
    elif method == 'turn/steer':
        expected = params.get('expectedTurnId')
        steer_prompt = next((item.get('text', '') for item in params['input'] if item.get('type') == 'text'), '')
        if expected != active or steer_prompt == 'reject-steer':
            send({'id': request['id'], 'error': {'code': -32602, 'message': 'active turn mismatch or rejected direction'}})
            continue
        event('item/completed', active, item={'type': 'userMessage', 'id': 'user-steer-' + params['clientUserMessageId'],
              'clientId': params['clientUserMessageId'], 'content': params['input']})
        if steer_prompt == 'echo-without-ack':
            continue
        steered_turn = active
        if steer_prompt == 'complete-before-ack':
            finish(steered_turn, 'Completed before acknowledgement')
            reply(request, {'turnId': steered_turn})
            continue
        reply(request, {'turnId': steered_turn})
        if steer_prompt != 'hold-steer':
            finish(steered_turn, json.dumps(params['input']) if steer_prompt.startswith('inspect-steer') else 'Steered: ' + steer_prompt)
    elif method == 'turn/interrupt':
        reply(request, {})
        finish(params['turnId'], '', 'interrupted')
    elif method == 'account/login/start':
        reply(request, {'authUrl': 'https://auth.openai.com/fixture', 'loginId': 'login-1'})
    else:
        send({'id': request['id'], 'error': {'code': -32601, 'message': 'unsupported'}})
