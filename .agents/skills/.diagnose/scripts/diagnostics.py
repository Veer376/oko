#!/usr/bin/env python3
"""Bounded local evidence inspection. No app control, model calls or tool replay."""
import argparse
import base64
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import struct
import sys
import uuid

DEFAULT_ROOT = Path.home() / 'Library/Application Support/Oko/Diagnostics'
EVENT_FILE = re.compile(r'events-[A-Fa-f0-9-]{36}-\d{5,}\.jsonl\Z')
LEGACY = {'interactions.jsonl', 'interactions.previous.jsonl'}
CONTEXT_KEYS = {'launchID', 'interactionID', 'conversationID', 'recordingID', 'submissionID',
                'runID', 'connectionID', 'rpcID', 'toolCallID', 'spanID', 'parentSpanID', 'threadAlias', 'turnAlias', 'playbackID', 'sceneID'}
DETAIL_INTS = {'code', 'durationMS', 'pendingCount', 'queueCount', 'generation', 'pid', 'byteCount', 'frameCount', 'observedElapsedMS'}
DETAIL_BOOLS = {'running', 'visible', 'expanded'}
METHODS = {'initialize', 'account/read', 'account/login/start', 'config/read', 'thread/start',
           'thread/resume', 'model/list', 'turn/start', 'turn/interrupt', 'item/tool/call', 'unknown'}
OUTCOMES = {'started', 'completed', 'rejected', 'cancelled', 'failed', 'timedOut', 'discarded', 'incomplete', 'dropped'}
SUBSYSTEMS = {'app', 'shortcut', 'microphone', 'transcription', 'codex', 'rpc', 'process', 'speech', 'playback', 'ui', 'collection', 'scene', 'control', 'ducking'}
COMPUTER_USE_OPERATIONS = {'tool', 'bootstrap', 'initialize', 'begin', 'js', 'reset', 'end', 'status', 'close', 'unknown'}
# Fixed labels the app writes for a failed turn. Message text is never recorded.
# `openai-native` is the app's fallback for non-public/custom model names. Public `gpt-` slugs are also accepted.
CODEX_MODELS = {'gpt-6-luna', 'openai-native', 'cliproxyapi'}
PUBLIC_GPT_MODEL = re.compile(r'gpt-[0-9]+(?:\.[0-9]+)?(?:-[a-z][a-z0-9]{0,15})?\Z')
CODEX_EFFORTS = {'none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'}
FAILURES = {'contextWindowExceeded', 'sessionBudgetExceeded', 'usageLimitExceeded', 'rateLimitExceeded',
            'serverOverloaded', 'cyberPolicy', 'misalignmentPolicyViolation', 'internalServerError',
            'unauthorized', 'badRequest', 'threadRollbackFailed', 'sandboxError', 'other',
            'httpConnectionFailed', 'responseStreamConnectionFailed', 'responseStreamDisconnected',
            'responseTooManyFailedAttempts', 'activeTurnNotSteerable', 'uncategorized', 'unrecognized',
            'clientNotInstalled', 'clientLaunchFailed', 'clientServerClosed', 'clientInvalidResponse',
            'clientTimedOut', 'clientSignInRequired', 'clientRequestFailed', 'clientRequestRejected',
            'clientUnexpectedRequest'}
SIGNALS = {'error', 'warning', 'configWarning', 'deprecationNotice', 'modelRerouted', 'contextCompacted'}
TURN_INTS = {'largestRequestInput', 'threadTotal', 'contextWindow', 'usageUpdates', 'preparationMS',
             'firstAnswerMS', 'errors', 'retries', 'warnings', 'compactions', 'reroutes', 'httpStatus'}
TURN_GROUPS = {'tokens': {'input', 'cachedInput', 'cacheWriteInput', 'output', 'reasoningOutput', 'total'},
               'lastRequest': {'input', 'cachedInput', 'cacheWriteInput', 'output', 'reasoningOutput', 'total'},
               'input': {'messages', 'textBytes', 'images', 'imageBytes', 'skills'},
               'tools': {'total', 'command', 'mcp', 'dynamic', 'webSearch', 'fileChange'}}
PLAYBACK_INTS = {'buffers', 'frames', 'peakQueuedFrames', 'backpressureWaits', 'gaps'}


class EvidenceError(Exception):
    pass


def encode(value):
    return json.dumps(value, ensure_ascii=True, separators=(',', ':'), sort_keys=True).encode()


def safe_path(root, relative):
    rel = Path(relative)
    if rel.is_absolute() or '..' in rel.parts:
        raise EvidenceError('artifact path is outside diagnostic directory')
    path = root / rel
    for part in [path, *list(path.parents)[:len(rel.parts) - 1]]:
        if part.is_symlink():
            raise EvidenceError('symlink evidence is not accepted')
    resolved = path.resolve()
    if not resolved.is_relative_to(root.resolve()):
        raise EvidenceError('artifact path escapes diagnostic directory')
    return path


def read_file(root, relative, size=None):
    path = safe_path(root, relative)
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd, 'rb') as handle:
            info = os.fstat(handle.fileno())
            if not stat.S_ISREG(info.st_mode):
                raise EvidenceError('evidence is not a regular file')
            if size is not None and info.st_size < size:
                raise EvidenceError('committed evidence was removed or truncated')
            return handle.read(size if size is not None else min(info.st_size, 16 * 1024 * 1024))
    except OSError as exc:
        raise EvidenceError('evidence unavailable') from exc


def read_json(root, relative):
    try:
        return json.loads(read_file(root, relative))
    except (ValueError, UnicodeError) as exc:
        raise EvidenceError('invalid JSON evidence') from exc


def identifier(value):
    try:
        return str(uuid.UUID(str(value))).upper()
    except (ValueError, TypeError, AttributeError):
        return None


def context(raw):
    return {key: identifier(value) for key, value in raw.items()
            if key in CONTEXT_KEYS and identifier(value)} if isinstance(raw, dict) else {}


def audio_metadata(raw):
    # Audio diagnostics contain only numerical, boolean and fixed enum observations.
    if not isinstance(raw, dict):
        return None
    enums = {'transport': {'builtIn', 'bluetooth', 'usb', 'virtual', 'aggregate', 'other'},
             'stopReason': {'release', 'cancel', 'recovery', 'startupFailure'}}
    objects = {'engine', 'inputHardware', 'inputTap', 'defaultInput', 'defaultOutput'}
    numbers = {'sampleRate', 'channels', 'id', 'engineGeneration', 'workerGeneration',
               'recoveryAttempt', 'capturedFrames', 'startErrorCode'}
    flags = {'alive', 'running', 'acceptingInput', 'tapInstalled'}
    result = {}
    for key, value in raw.items():
        if key in objects and isinstance(value, dict):
            result[key] = audio_metadata(value)
        elif key in numbers and isinstance(value, (int, float)) and not isinstance(value, bool):
            result[key] = value
        elif key in flags and isinstance(value, bool):
            result[key] = value
        elif key in enums and value in enums[key]:
            result[key] = value
    return result


def integers(raw, allowed):
    return {k: v for k, v in raw.items() if k in allowed and type(v) is int} if isinstance(raw, dict) else {}


def turn_metadata(raw):
    # A turn summary holds only counts, sizes, durations and one fixed failure label.
    result = integers(raw, TURN_INTS)
    for group, allowed in TURN_GROUPS.items():
        if isinstance(raw.get(group), dict):
            result[group] = integers(raw[group], allowed)
    if raw.get('failure') in FAILURES:
        result['failure'] = raw['failure']
    return result


def details(raw):
    if not isinstance(raw, dict):
        return {}
    result = {k: v for k, v in raw.items() if (k in DETAIL_INTS and type(v) is int)
              or (k in DETAIL_BOOLS and type(v) is bool)}
    if raw.get('method') in METHODS:
        result['method'] = raw['method']
    if raw.get('outcome') in OUTCOMES:
        result['outcome'] = raw['outcome']
    if raw.get('phase') in {'idle', 'demo', 'preparing', 'listening', 'finalizing', 'ready', 'failed', 'connecting', 'working', 'stopping', 'interrupted', 'completed', 'buffering', 'playing', 'draining', 'cancelled'}:
        result['phase'] = raw['phase']
    codex = raw.get('codex')
    codex_model = codex.get('model') if isinstance(codex, dict) else None
    public_model = isinstance(codex_model, str) and len(codex_model) <= 32 and bool(PUBLIC_GPT_MODEL.fullmatch(codex_model))
    if isinstance(codex, dict) and (((codex_model in CODEX_MODELS or public_model) and codex.get('effort') in CODEX_EFFORTS) or (codex_model == 'ollama-local' and codex.get('effort') is None)):
        result['codex'] = {'model': codex['model'], 'effort': codex.get('effort')}
        if type(codex.get('warm')) is bool:
            result['codex']['warm'] = codex['warm']
    if isinstance(raw.get('audio'), dict):
        result['audio'] = audio_metadata(raw['audio'])
    ducking = raw.get('ducking')
    if isinstance(ducking, dict):
        safe = {k: v for k, v in ducking.items()
                if (k in {'enabled'} and type(v) is bool)
                or (k in {'activeLeases', 'outputDevice', 'fault'} and type(v) is int)
                or (k == 'sampleRate' and type(v) in (int, float))}
        if ducking.get('cause') in {'startupPreference', 'alwaysOnPolicy', 'recording', 'playback',
                                   'enable', 'disable', 'nativeFailure', 'resourcesReleased', 'cleanupFailed'}:
            safe['cause'] = ducking['cause']
        for field in ('defaultInput', 'defaultOutput'):
            if isinstance(ducking.get(field), dict):
                safe[field] = audio_metadata(ducking[field])
        failure = ducking.get('nativeFailure')
        if isinstance(failure, str) and failure:
            safe['nativeFailurePresent'] = True
            codes = re.findall(r'OSStatus (-?[0-9]{1,12})', failure[:512])
            if codes: safe['nativeOSStatus'] = [int(code) for code in codes]
            # Arbitrary imported error text is never echoed; full owned native
            # messages remain in the local record for targeted investigation.
        result['ducking'] = safe
    computer_use = raw.get('computerUse')
    if isinstance(computer_use, dict) and computer_use.get('operation') in COMPUTER_USE_OPERATIONS:
        safe = {'operation': computer_use['operation']}
        for field, allowed in {'channel': {'mcp', 'host'},
                               'delivery': {'not_dispatched', 'dispatched', 'unknown'},
                               'cleanup': {'not_required', 'pending', 'confirmed', 'unconfirmed'}}.items():
            if computer_use.get(field) in allowed: safe[field] = computer_use[field]
        correlation = identifier(computer_use.get('failureCorrelationID'))
        if correlation: safe['failureCorrelationID'] = correlation
        result['computerUse'] = safe
    if isinstance(raw.get('turn'), dict):
        result['turn'] = turn_metadata(raw['turn'])
    signal = raw.get('signal')
    if isinstance(signal, dict) and signal.get('kind') in SIGNALS:
        safe = {'kind': signal['kind'], **integers(signal, {'httpStatus'})}
        if signal.get('failure') in FAILURES: safe['failure'] = signal['failure']
        if type(signal.get('willRetry')) is bool: safe['willRetry'] = signal['willRetry']
        result['signal'] = safe
    if isinstance(raw.get('playback'), dict):
        result['playback'] = integers(raw['playback'], PLAYBACK_INTS)
    return result


def timestamp(value):
    if not isinstance(value, str):
        return None
    try:
        parsed = dt.datetime.fromisoformat(value.replace('Z', '+00:00'))
        return parsed.replace(tzinfo=parsed.tzinfo or dt.timezone.utc).astimezone(dt.timezone.utc).isoformat()
    except ValueError:
        return None


def record(raw):
    if not isinstance(raw, dict):
        raise EvidenceError('invalid record')
    event = raw.get('event')
    if not isinstance(event, str) or not re.fullmatch(r'(?:[A-Za-z][A-Za-z0-9]{0,79}|audioDucking(?:Native)?_[A-Za-z]{1,50})', event):
        raise EvidenceError('invalid event name')
    version = raw.get('schemaVersion', 1)
    if version not in (1, 2):
        raise EvidenceError('unsupported record schema')
    ctx = context(raw.get('context', {}))
    if version == 1:
        ctx = context(raw)
    subsystem = raw.get('subsystem')
    if subsystem not in SUBSYSTEMS:
        subsystem = ('microphone' if event.startswith('microphone') else 'transcription'
                     if event.startswith('transcription') else 'codex' if event.startswith('codex') else 'app')
    result = {'schemaVersion': version, 'context': ctx, 'event': event, 'subsystem': subsystem,
              'details': details(raw.get('details', {}))}
    if version == 1 and raw.get('audio'):
        result['details']['audio'] = audio_metadata(raw['audio'])
    for key in ('elapsedMilliseconds', 'sequence'):
        if type(raw.get(key)) is int:
            result[key] = raw[key]
    observed = timestamp(raw.get('timestamp'))
    if version == 1 and type(raw.get('timestamp')) in (int, float):
        # TraceFileWriter used Foundation's default seconds-since-2001 Date encoding.
        try: observed = (dt.datetime(2001, 1, 1, tzinfo=dt.timezone.utc) + dt.timedelta(seconds=raw['timestamp'])).isoformat()
        except (ValueError, OverflowError): pass
    if observed:
        result['timestamp'] = observed
    # Never echo arbitrary error strings from a malformed/imported file.
    failure = raw.get('failure')
    if isinstance(failure, str) and re.fullmatch(r'(?:microphone|provider|codex|shortcut|user|recording)[A-Z][A-Za-z]{0,48}|unknown', failure):
        result['failure'] = failure
    return result


def query_identity(args):
    return hashlib.sha256(encode({k: getattr(args, k, None) for k in
                                 ('command', 'launch', 'interaction', 'run', 'rpc', 'tool', 'span', 'operation', 'connection', 'recording', 'playback', 'subsystem', 'outcome', 'since', 'until', 'session')})).hexdigest()


def load_events(root, args, warnings):
    cutoff = None
    # A turns cursor names its snapshot by fingerprint and is read by page().
    if args.cursor and args.command != 'turns':
        try:
            cursor = json.loads(base64.urlsafe_b64decode(args.cursor))
            if not isinstance(cursor, dict): raise EvidenceError('invalid cursor')
            if cursor.get('query') != query_identity(args):
                raise EvidenceError('cursor query differs')
            files = cursor['files']; cutoff = cursor['offset']
            if type(cutoff) is not int or cutoff < 0:
                raise EvidenceError('invalid cursor offset')
        except (ValueError, KeyError, TypeError) as exc:
            raise EvidenceError('invalid cursor') from exc
    else:
        files = []
        for path in sorted(root.glob('*.jsonl')):
            if EVENT_FILE.fullmatch(path.name) or path.name in LEGACY:
                data = read_file(root, path.name)
                committed = data.rfind(b'\n') + 1
                if committed < len(data):
                    warnings.append('partial trailing record omitted')
                info = path.stat()
                files.append({'file': path.name, 'bytes': committed, 'inode': info.st_ino})
    if not isinstance(files, list) or len(files) > 256:
        raise EvidenceError('invalid cursor files')
    rows = []
    for item in files:
        if not isinstance(item, dict): raise EvidenceError('invalid cursor file')
        name = item.get('file', '')
        if not (EVENT_FILE.fullmatch(name) or name in LEGACY) or type(item.get('bytes')) is not int or not 0 <= item['bytes'] <= 16 * 1024 * 1024:
            raise EvidenceError('invalid cursor file')
        path = safe_path(root, name)
        if not path.exists() or path.stat().st_ino != item.get('inode'):
            raise EvidenceError('cursor expired: evidence rotated or removed')
        data = read_file(root, name, item['bytes'])
        for line in data.splitlines():
            try:
                value = record(json.loads(line))
            except (ValueError, EvidenceError):
                warnings.append('unreadable or unsupported record omitted'); continue
            ctx = value['context']
            if args.launch and ctx.get('launchID') != identifier(args.launch): continue
            if args.interaction and ctx.get('interactionID') != identifier(args.interaction): continue
            if args.run and ctx.get('runID') != identifier(args.run): continue
            if args.rpc and ctx.get('rpcID') != identifier(args.rpc): continue
            if args.tool and ctx.get('toolCallID') != identifier(args.tool): continue
            if args.span and ctx.get('spanID') != identifier(args.span): continue
            if args.operation and value['details'].get('computerUse', {}).get('operation') != args.operation: continue
            if args.connection and ctx.get('connectionID') != identifier(args.connection): continue
            if args.recording and ctx.get('recordingID') != identifier(args.recording): continue
            if args.playback and ctx.get('playbackID') != identifier(args.playback): continue
            if args.subsystem and value['subsystem'] != args.subsystem: continue
            if args.outcome and value['details'].get('outcome') != args.outcome: continue
            if args.since and value.get('timestamp', '') < timestamp(args.since): continue
            if args.until and value.get('timestamp', '') > timestamp(args.until): continue
            rows.append(value)
    rows.sort(key=lambda r: (r.get('timestamp', ''), r['context'].get('launchID', ''), r.get('sequence', 0)))
    return rows, files, cutoff or 0


def page(rows, args, files, warnings, start=0, fingerprint=None):
    if fingerprint is not None and args.cursor:
        try:
            cursor = json.loads(base64.urlsafe_b64decode(args.cursor))
            if not isinstance(cursor, dict): raise EvidenceError('invalid cursor')
            if cursor.get('query') != query_identity(args) or cursor.get('fingerprint') != fingerprint:
                raise EvidenceError('cursor expired: snapshot changed')
            start = cursor['offset']
            if type(start) is not int or start < 0: raise EvidenceError('invalid cursor offset')
        except (ValueError, KeyError, TypeError) as exc:
            raise EvidenceError('invalid cursor') from exc
    cursor_base = {'query': query_identity(args), 'offset': start + args.limit}
    if fingerprint is None: cursor_base['files'] = files
    else: cursor_base['fingerprint'] = fingerprint
    reserve = len(base64.urlsafe_b64encode(encode(cursor_base))) + 128
    unique_warnings = sorted(set(warnings))
    result = {'schemaVersion': 2, 'records': [], 'hasMore': False, 'nextCursor': None,
              'warnings': unique_warnings[:12], 'omittedWarningCount': max(0, len(unique_warnings) - 12)}
    for row in rows[start:start + args.limit]:
        result['records'].append(row)
        if len(encode(result)) + reserve > args.max_bytes:
            result['records'].pop()
            if not result['records']:
                result['records'].append({'omitted': 'record exceeds output budget',
                                          'context': row.get('context', {}), 'event': row.get('event')})
            break
    end = start + len(result['records'])
    if end < len(rows):
        cursor = {'query': query_identity(args), 'files': files, 'offset': end}
        if fingerprint is not None: cursor = {'query': query_identity(args), 'fingerprint': fingerprint, 'offset': end}
        encoded = base64.urlsafe_b64encode(encode(cursor)).decode()
        result['hasMore'] = True
        if len(encode(result)) + len(encoded) < args.max_bytes:
            result['nextCursor'] = encoded
        else:
            result['warnings'].append('cursor exceeds output budget; increase --max-bytes')
    return result


def status(root):
    raw = read_json(root, 'status.json')
    if not isinstance(raw, dict): raise EvidenceError('invalid status')
    generated = timestamp(raw.get('generatedAt'))
    age = None if not generated else max(0, (dt.datetime.now(dt.timezone.utc) - dt.datetime.fromisoformat(generated)).total_seconds())
    components = {}
    if not isinstance(raw.get('components', {}), dict) or not isinstance(raw.get('health', {}), dict):
        raise EvidenceError('invalid status observations')
    for key, value in raw.get('components', {}).items():
        if key not in SUBSYSTEMS or not isinstance(value, dict): continue
        observed = timestamp(value.get('observedAt'))
        observed_age = None if not observed else max(0, (dt.datetime.now(dt.timezone.utc) - dt.datetime.fromisoformat(observed)).total_seconds())
        components[key] = {'observedAt': observed, 'stale': observed_age is None or observed_age > 10,
                           'context': context(value.get('context', {})), 'details': details(value.get('details', {}))}
    health = {k: v for k, v in raw.get('health', {}).items() if k in
              {'droppedRecords', 'droppedContentBytes', 'encodingFailures', 'writeFailures',
               'rotationFailures', 'exportFailures', 'omissions'} and type(v) is int}
    build = raw.get('build', {})
    if not isinstance(build, dict): build = {}
    safe_build = {}
    for key in ('version', 'bundleID', 'imageUUID', 'osVersion', 'expectedRuntime', 'model', 'approvalPolicy', 'sandbox'):
        value = build.get(key)
        if isinstance(value, str) and len(value) <= 256:
            if key in ('model', 'approvalPolicy', 'sandbox') and value not in ('gpt-6-luna', 'never', 'danger-full-access'):
                continue
            safe_build[key] = value
    def stale_heartbeat(value):
        parsed = timestamp(value)
        return parsed is None or (dt.datetime.now(dt.timezone.utc) - dt.datetime.fromisoformat(parsed)).total_seconds() > 10
    capture = raw.get('capture')
    safe_capture = {}
    if isinstance(capture, dict):
        safe_capture = {'id': identifier(capture.get('id')), 'state': capture.get('state') if capture.get('state') in ('capturing', 'finalizing', 'complete', 'incomplete') else 'unknown',
                        'bytes': capture.get('bytes') if type(capture.get('bytes')) is int else None,
                        'droppedBytes': capture.get('droppedBytes') if type(capture.get('droppedBytes')) is int else None,
                        'expiresAt': timestamp(capture.get('expiresAt'))}
    return {'launchID': identifier(raw.get('launchID')), 'generatedAt': generated, 'ageSeconds': age,
            'stale': age is None or age > 10, 'mainActorHeartbeat': timestamp(raw.get('mainActorHeartbeat')),
            'writerHeartbeat': timestamp(raw.get('writerHeartbeat')), 'health': health, 'build': safe_build,
            'mainActorStale': stale_heartbeat(raw.get('mainActorHeartbeat')), 'writerStale': stale_heartbeat(raw.get('writerHeartbeat')),
            'capture': safe_capture, 'components': components}


def sessions(root, warnings=None, include_contexts=False):
    results = []
    for folder in sorted((root / 'sessions').glob('*')):
        path = folder / 'manifest.json'
        if not identifier(path.parent.name): continue
        try: raw, _ = manifest(root, path.parent.name)
        except EvidenceError:
            if warnings is not None: warnings.append('session manifest unavailable: ' + identifier(path.parent.name))
            results.append({'id': identifier(path.parent.name), 'state': 'unavailable', 'incomplete': True})
            continue
        capture = raw.get('capture', {})
        if not isinstance(capture, dict) or capture.get('state') not in ('capturing', 'finalizing', 'complete', 'incomplete'):
            raise EvidenceError('invalid capture state')
        if any(type(capture.get(k, 0)) is not int or capture.get(k, 0) < 0 for k in ('bytes', 'droppedBytes')):
            raise EvidenceError('invalid capture counters')
        results.append({'id': identifier(capture.get('id')), 'state': capture.get('state'),
                        'startedAt': timestamp(capture.get('startedAt')), 'endedAt': timestamp(capture.get('endedAt')),
                        'bytes': capture.get('bytes'), 'droppedBytes': capture.get('droppedBytes'),
                        'artifacts': len(raw.get('artifacts', []))})
        for item in raw.get('artifacts', []):
            if not isinstance(item, dict) or item.get('kind') not in ('text', 'audio'): continue
            if isinstance(item.get('id'), str) and re.fullmatch(r'[A-Za-z0-9_-]{1,96}', item['id']):
                indexed = item.get('contexts') or [item.get('context', {})]
                ref = {'sessionID': identifier(capture.get('id')), 'artifactID': item['id'], 'kind': item['kind'],
                       'context': context(item.get('context', {})), 'contextCount': len(indexed),
                       'contextsTruncated': item.get('contextsTruncated') is True or len(indexed) > 128}
                if include_contexts: ref['contexts'] = [context(v) for v in indexed[:128]]
                results.append(ref)
    return results


def manifest(root, session):
    sid = identifier(session)
    if not sid: raise EvidenceError('invalid session ID')
    value = read_json(root, f'sessions/{sid}/manifest.json')
    if not isinstance(value, dict) or not isinstance(value.get('capture'), dict) or not isinstance(value.get('artifacts'), list):
        raise EvidenceError('invalid session manifest')
    capture = value['capture']
    if identifier(capture.get('id')) != sid: raise EvidenceError('capture ID differs from directory')
    if capture.get('state') not in ('capturing', 'finalizing', 'complete', 'incomplete') or any(type(capture.get(k, 0)) is not int or capture.get(k, 0) < 0 for k in ('bytes', 'droppedBytes')):
        raise EvidenceError('invalid capture state or counters')
    for item in value['artifacts']:
        if not isinstance(item, dict) or item.get('kind') not in ('text', 'audio') or type(item.get('complete')) is not bool:
            raise EvidenceError('invalid artifact')
        if not isinstance(item.get('id'), str) or not re.fullmatch(r'[A-Za-z0-9_-]{1,96}', item['id']):
            raise EvidenceError('invalid artifact ID')
        if not isinstance(item.get('file'), str): raise EvidenceError('invalid artifact file')
        if Path(item['file']).name != item['file'] or '/' in item['file'] or '\\' in item['file']:
            raise EvidenceError('invalid artifact filename')
        safe_path(root, f"sessions/{sid}/{item['file']}")
        for key in ('committedBytes', 'frameOffset', 'frameCount'):
            if key in item and (type(item[key]) is not int or not 0 <= item[key] <= 64 * 1024 * 1024):
                raise EvidenceError('invalid artifact counters')
        if 'committedBytes' not in item: raise EvidenceError('missing committed byte count')
        if 'gap' in item and type(item['gap']) is not bool: raise EvidenceError('invalid artifact gap')
        if item.get('contexts') is not None and not isinstance(item['contexts'], list): raise EvidenceError('invalid artifact contexts')
    return value, sid


def artifact(root, args):
    raw, sid = manifest(root, args.session)
    item = next((a for a in raw.get('artifacts', []) if a.get('id') == args.artifact), None)
    if item is None: raise EvidenceError('artifact not found')
    result = {k: item.get(k) for k in ('id', 'kind', 'committedBytes', 'complete', 'frameOffset', 'frameCount', 'gap')}
    result['context'] = context(item.get('context', {}))
    path = safe_path(root, f"sessions/{sid}/{item['file']}")
    try:
        info = path.stat()
        if not stat.S_ISREG(info.st_mode) or info.st_size < item['committedBytes']: raise OSError()
        result['available'] = True
    except OSError:
        result.update(available=False, complete=False, warnings=['artifact missing or truncated'])
        return result
    if item.get('kind') == 'audio':
        result.update(sampleRate=16000, channels=1, sampleBits=16,
                      durationSeconds=(item.get('frameCount') or 0) / 16000)
    elif args.include_content:
        data = read_file(root, f"sessions/{sid}/{item['file']}", item['committedBytes'])
        # JSON escaping can expand a byte to six characters; retain envelope headroom.
        excerpt = data[args.offset:args.offset + min(args.length, args.max_bytes // 8)]
        result['text'] = excerpt.decode('utf-8', errors='replace')
        result['nextOffset'] = args.offset + len(excerpt)
        result['hasMoreContent'] = result['nextOffset'] < len(data)
    return result


def private_write(path, data):
    fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    with os.fdopen(fd, 'wb') as handle: handle.write(data)


CRASH_EXECUTABLES = ('Oko', 'MacVoiceCompanion')


def recent_crash_reports(reports):
    paths = (path for name in CRASH_EXECUTABLES for path in reports.glob(f'{name}-*.ips'))
    return sorted(paths, key=lambda path: path.name.partition('-')[2], reverse=True)[:5]


def crash_report_parts(data):
    parts = data.split(b'\n', 1)
    header = json.loads(parts[0])
    return header, json.loads(parts[1]) if len(parts) > 1 and parts[1].strip() else header


def recorded_bundle_id(root):
    """The bundle ID Oko wrote about itself; every builder chooses their own."""
    try:
        return status(root)['build'].get('bundleID')
    except EvidenceError:
        return None


def is_app_crash_report(body, bundle_id):
    if not isinstance(body, dict):
        return False
    bundle_info = body.get('bundleInfo')
    bundle = bundle_info.get('CFBundleIdentifier') if isinstance(bundle_info, dict) else None
    if isinstance(bundle, str):
        return bundle == bundle_id
    return body.get('procName') in CRASH_EXECUTABLES


def crash_metadata(reports=None, bundle_id=None):
    reports = reports or Path.home() / 'Library/Logs/DiagnosticReports'
    result = {'scanned': reports.is_dir(), 'reports': []}
    types = {'EXC_BAD_ACCESS', 'EXC_CRASH', 'EXC_RESOURCE', 'EXC_GUARD', 'EXC_BREAKPOINT', 'EXC_BAD_INSTRUCTION', 'EXC_ARITHMETIC'}
    for path in recent_crash_reports(reports):
        try:
            raw = read_file(reports, path.name, min(path.stat().st_size, 2 * 1024 * 1024))
            header, body = crash_report_parts(raw)
            if not isinstance(header, dict) or not is_app_crash_report(body, bundle_id):
                raise EvidenceError('unrecognized report')
            images = body.get('usedImages', [])
            image = next((v for v in images if isinstance(v, dict) and v.get('name') in CRASH_EXECUTABLES), {})
            exception = body.get('exception', {}).get('type')
            result['reports'].append({'readable': True, 'timestamp': timestamp(header.get('timestamp')),
                                      'imageUUID': identifier(image.get('uuid')), 'exception': exception if exception in types else None})
        except (EvidenceError, ValueError, TypeError, AttributeError, OSError):
            result['reports'].append({'readable': False})
    return result


def bundle(root, args, rows, files, warnings):
    if args.include_content and not args.session:
        raise EvidenceError('--include-content requires --session')
    out = Path(args.output).expanduser()
    if out.exists(): raise EvidenceError('output directory already exists')
    out.mkdir(mode=0o700, parents=True)
    info = {'schemaVersion': 2, 'createdAt': dt.datetime.now(dt.timezone.utc).isoformat(),
            'complete': not warnings, 'warnings': sorted(set(warnings)), 'files': [],
            'sourceWatermarks': files, 'contentIncluded': args.include_content,
            'exclusions': ['authentication', 'configuration', 'environment', 'unknown payloads']}
    try:
        data = b''.join(encode(r) + b'\n' for r in rows)
        name = 'events-' + str(uuid.uuid4()).upper() + '-00000.jsonl'
        private_write(out / name, data); info['files'].append({'file': name, 'bytes': len(data), 'kind': 'metadata'})
        try:
            current = status(root)
            if current['stale'] or any(current['health'].values()):
                info['complete'] = False; info['warnings'].append('stale status or collection loss')
            data = encode(current); private_write(out / 'status.json', data)
            info['files'].append({'file': 'status.json', 'bytes': len(data), 'kind': 'status'})
        except EvidenceError:
            info['warnings'].append('status unavailable'); info['complete'] = False
        if args.include_content:
            raw, sid = manifest(root, args.session)
            info['session'] = sid
            info['sessionCapture'] = {k: raw['capture'][k] for k in ('state', 'bytes', 'droppedBytes') if k in raw['capture']}
            info['sessionCapture'].update({k: timestamp(raw['capture'].get(k)) for k in ('startedAt', 'endedAt', 'expiresAt')})
            if raw['capture'].get('state') != 'complete' or raw['capture'].get('droppedBytes', 0) > 0:
                info['complete'] = False; info['warnings'].append('session active or incomplete')
            folder = out / 'content'; folder.mkdir(mode=0o700)
            for item in raw.get('artifacts', []):
                try:
                    data = read_file(root, f"sessions/{sid}/{item['file']}", item['committedBytes'])
                    if item.get('kind') == 'audio' and len(data) >= 44:
                        # The source's WAV header may advance while the bundle copies a committed prefix.
                        data = data[:4] + struct.pack('<I', len(data)-8) + data[8:40] + struct.pack('<I', len(data)-44) + data[44:]
                    name = 'artifact-' + str(uuid.uuid4()) + ('.wav' if item.get('kind') == 'audio' else '.jsonl')
                    private_write(folder / name, data)
                    info['files'].append({'file': 'content/' + name, 'bytes': len(data), 'kind': item.get('kind'),
                                          'artifactID': item.get('id'), 'complete': item.get('complete', False),
                                          'context': context(item.get('context', {})),
                                          **{k: item[k] for k in ('frameOffset', 'frameCount', 'gap') if k in item}})
                    if not item.get('complete') or item.get('gap'): info['complete'] = False
                except EvidenceError:
                    info['complete'] = False; info['warnings'].append('selected artifact unavailable')
                    info.setdefault('unavailableArtifacts', []).append({'sessionID': sid, 'artifactID': item['id'], 'kind': item['kind']})
        bundle_id = recorded_bundle_id(root)
        crashes = crash_metadata(bundle_id=bundle_id)
        data = encode(crashes); private_write(out / 'crashes.json', data)
        info['files'].append({'file': 'crashes.json', 'bytes': len(data), 'kind': 'classifiedCrashMetadata'})
        if not crashes['scanned']: info['warnings'].append('crash reports unavailable'); info['complete'] = False
        if any(not v['readable'] for v in crashes['reports']): info['warnings'].append('crash report unreadable'); info['complete'] = False
        if args.include_system_reports:
            reports = Path.home() / 'Library/Logs/DiagnosticReports'
            for path in recent_crash_reports(reports):
                try:
                    data = read_file(reports, path.name)
                    _, body = crash_report_parts(data)
                    if not is_app_crash_report(body, bundle_id):
                        continue
                except (EvidenceError, ValueError):
                    info['complete'] = False; info['warnings'].append('system report unavailable or invalid')
                    continue
                name = 'system-report-' + str(uuid.uuid4()) + '.ips'
                private_write(out / name, data)
                info['files'].append({'file': name, 'bytes': len(data), 'kind': 'systemReport'})
                if path.stat().st_size > len(data):
                    info['complete'] = False; info['warnings'].append('system report truncated')
        private_write(out / 'manifest.json', encode(info))
    except Exception:
        # Keep failed exports reviewable; never present an unmarked partial directory as complete.
        info['complete'] = False; info['warnings'].append('export failed')
        if not (out / 'manifest.json').exists(): private_write(out / 'manifest.json', encode(info))
        raise
    return {'output': str(out), 'complete': info['complete'], 'contentIncluded': args.include_content,
            'files': len(info['files']), 'warnings': info['warnings']}


def parser():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('command', nargs='?', default='summary', choices=['summary', 'status', 'interactions', 'turns', 'inspect', 'timeline', 'sessions', 'artifact', 'bundle', 'replay'])
    p.add_argument('--root', type=Path, default=DEFAULT_ROOT)
    for name in ('launch', 'interaction', 'run', 'rpc', 'tool', 'span', 'operation', 'connection', 'recording', 'playback', 'subsystem', 'outcome', 'since', 'until', 'session', 'artifact', 'cursor', 'output', 'bundle'):
        p.add_argument('--' + name)
    p.add_argument('--include-content', action='store_true')
    p.add_argument('--include-system-reports', action='store_true')
    p.add_argument('--format', choices=['json', 'text'], default='json')
    p.add_argument('--limit', type=int, default=20)
    p.add_argument('--max-bytes', type=int, default=8192)
    p.add_argument('--offset', type=int, default=0)
    p.add_argument('--length', type=int, default=1024)
    return p


def run(args):
    if not 1 <= args.limit <= 200 or not 4096 <= args.max_bytes <= 65536 or args.offset < 0 or args.length < 1:
        raise EvidenceError('invalid output bounds')
    for key in ('launch', 'interaction', 'run', 'rpc', 'tool', 'span', 'connection', 'recording', 'playback', 'session'):
        if getattr(args, key) and not identifier(getattr(args, key)): raise EvidenceError('invalid identifier')
    if args.operation and args.operation not in COMPUTER_USE_OPERATIONS: raise EvidenceError('invalid operation')
    for key in ('since', 'until'):
        if getattr(args, key) and not timestamp(getattr(args, key)): raise EvidenceError('invalid timestamp')
    root = Path(args.bundle).expanduser() if args.command == 'replay' and args.bundle else args.root.expanduser()
    warnings = []
    if args.command == 'replay':
        if not args.bundle: raise EvidenceError('replay requires --bundle')
        imported = read_json(root, 'manifest.json')
        if not isinstance(imported, dict): raise EvidenceError('invalid bundle manifest')
        if not imported.get('complete'): warnings.append('bundle marked incomplete')
        if imported.get('warnings'): warnings.append('bundle collection/export warnings present')
        for item in imported.get('files', []):
            if not isinstance(item, dict): raise EvidenceError('invalid bundle file entry')
            if not isinstance(item.get('file'), str) or type(item.get('bytes')) is not int or not 0 <= item['bytes'] <= 64 * 1024 * 1024:
                raise EvidenceError('invalid bundle file watermark')
            try: read_file(root, item['file'], item['bytes'])
            except EvidenceError: warnings.append('manifest-listed metadata unavailable' if item.get('kind') == 'metadata' else 'manifest-listed evidence unavailable')
    if args.command == 'artifact':
        if not args.session or not args.artifact: raise EvidenceError('artifact requires --session and --artifact')
        return page([artifact(root, args)], args, [], warnings)
    if args.command == 'sessions':
        rows = sessions(root, warnings)
        if args.session: rows = [r for r in rows if r.get('id', r.get('sessionID')) == identifier(args.session)]
        return page(rows, args, [], warnings, fingerprint=hashlib.sha256(encode(rows)).hexdigest())
    if args.command == 'status':
        value = status(root); components = value.pop('components')
        rows = [{'status': value}] + [{'subsystem': k, **v} for k, v in sorted(components.items()) if not args.subsystem or k == args.subsystem]
        return page(rows, args, [], warnings, fingerprint=hashlib.sha256(read_file(root, 'status.json')).hexdigest())
    rows, files, start = load_events(root, args, warnings)
    if args.command == 'bundle':
        if not args.output: raise EvidenceError('bundle requires --output')
        return page([bundle(root, args, rows, files, warnings)], args, [], [])
    if args.command == 'turns':
        # One row per agent turn, newest first: what it cost and how it ended.
        turns = [{'timestamp': r.get('timestamp'), 'outcome': r['details'].get('outcome'),
                  'durationMS': r['details'].get('durationMS'), 'codex': r['details'].get('codex'),
                  'turn': r['details'].get('turn', {}),
                  'context': {k: v for k, v in r['context'].items() if k in ('launchID', 'interactionID', 'runID')}}
                 for r in reversed(rows) if r['event'] == 'turnSummary']
        # The file list would fill a default page, so the cursor carries a fingerprint instead.
        return page(turns, args, [], warnings, fingerprint=hashlib.sha256(encode(turns)).hexdigest())
    if args.command in ('interactions', 'summary'):
        grouped = {}
        for row in rows:
            ctx = row['context']; key = (ctx.get('launchID'), ctx.get('interactionID'))
            if key[1] is None: continue
            item = grouped.setdefault(key, {'context': ctx, 'events': 0, 'firstAt': row.get('timestamp'), 'lastAt': row.get('timestamp'), 'outcome': 'incomplete'})
            item['events'] += 1; item['lastAt'] = row.get('timestamp'); item['lastEvent'] = row['event']
            if row['event'] == 'interactionCancelled' or row['details'].get('outcome') == 'cancelled':
                if row['event'] == 'interactionCancelled': item['outcome'] = 'cancelled'
            elif row['event'] == 'interactionCompleted': item['outcome'] = 'completed'
            elif row['event'] in {'transcriptionNoAudio', 'transcriptionTooShort', 'transcriptionNoSpeech'}:
                item['outcome'] = 'discarded'
            elif row.get('failure') or row['details'].get('outcome') in {'failed', 'rejected', 'timedOut'}:
                item['outcome'] = 'failed'
        summaries = sorted(grouped.values(), key=lambda r: r['lastAt'] or '', reverse=True)
        if args.command == 'summary':
            try: overview = status(root)
            except EvidenceError: overview = {'unavailable': True}; warnings.append('status unavailable')
            failures = [{'context': {k: v for k, v in r['context'].items() if k in ('launchID', 'interactionID')},
                         'outcome': r['outcome'], 'lastAt': r['lastAt'], 'lastEvent': r['lastEvent']} for r in summaries if r['outcome'] in ('failed', 'incomplete')][:5]
            standalone = [{'context': r['context'], 'outcome': r['details'].get('outcome'), 'event': r['event'],
                           'timestamp': r.get('timestamp'), 'details': r['details']} for r in reversed(rows)
                          if not r['context'].get('interactionID') and r['details'].get('outcome') in ('failed', 'timedOut', 'rejected', 'incomplete')][:5]
            if 'components' in overview:
                overview['components'] = {k: {'stale': v['stale'], 'details': v['details']} for k, v in overview['components'].items()}
            return page([{'status': overview, 'recentIssues': failures, 'standaloneIssues': standalone}], args, [], warnings)
        return page(summaries, args, files, warnings, start)
    if args.command == 'inspect' and not (args.interaction or args.rpc or args.tool or args.run):
        raise EvidenceError('inspect requires --interaction, --run, --rpc or --tool')
    if args.command == 'inspect':
        all_ids = {key: sorted({r['context'][key] for r in rows if key in r['context']}) for key in CONTEXT_KEYS}
        ids = {key: values[:20] for key, values in all_ids.items()}
        refs = []
        index_incomplete = False
        for item in sessions(root, warnings, include_contexts=True):
            if 'artifactID' not in item: continue
            index_incomplete |= item.get('contextsTruncated') is True
            contexts = [item.get('context', {}), *item.get('contexts', [])]
            if any((args.interaction and c.get('interactionID') == identifier(args.interaction)) or
                   (args.run and c.get('runID') == identifier(args.run)) or
                   (args.rpc and c.get('rpcID') == identifier(args.rpc)) or
                   (args.tool and c.get('toolCallID') == identifier(args.tool)) for c in contexts):
                refs.append({k: item[k] for k in ('sessionID', 'artifactID', 'kind')})
        header = {'links': {k: v for k, v in ids.items() if v}, 'moreLinks': [k for k, v in all_ids.items() if len(v) > 20],
                  'artifactRefs': refs[:10], 'moreArtifactRefs': len(refs) > 10, 'artifactIndexIncomplete': index_incomplete}
        rows = [header, *rows]
    return page(rows, args, files, warnings, start)


def main(argv=None):
    args = parser().parse_args(argv)
    try:
        result = run(args)
        data = encode(result)
        if len(data) > args.max_bytes:
            raise EvidenceError('output exceeds budget; narrow filters')
        if args.format == 'text':
            formatted = json.dumps(result, ensure_ascii=True, indent=2, sort_keys=True).encode()
            if len(formatted) <= args.max_bytes: data = formatted
        print(data.decode())
        return 0
    except (EvidenceError, OSError, ValueError, TypeError, KeyError) as exc:
        message = str(exc) if isinstance(exc, EvidenceError) else 'evidence operation failed'
        print(encode({'error': message, 'incomplete': True}).decode())
        return 2


if __name__ == '__main__':
    sys.exit(main())
