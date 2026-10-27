"""Deterministic pipe fixture: no MLX, model, network or audio device."""
import sys, os, json, base64, time, signal
from pathlib import Path
root = Path(sys.argv[1])
mode = os.environ.get('LOCAL_TTS_FIXTURE', 'normal')
if 'PREVIOUS_WORKER_PID' in os.environ:
    try:
        os.kill(int(os.environ['PREVIOUS_WORKER_PID']), 0)
    except ProcessLookupError:
        pass
    else:
        (root / 'overlap').write_text('previous worker still alive')
        sys.exit(9)
(root / 'started').write_text(str(os.getpid()))

def emit(kind, **fields):
    print(json.dumps(dict(type=kind, **fields)), flush=True)

if mode == 'hold_ready':
    while not (root / 'release').exists(): time.sleep(.01)
if mode == 'unavailable':
    emit('unavailable'); sys.exit(1)
if mode == 'ignore_stop': signal.signal(signal.SIGTERM, signal.SIG_IGN)
if mode == 'stderr':
    sys.stderr.write('progress' * 20000); sys.stderr.flush()
emit('ready', sampleRate=24000)
for line in sys.stdin:
    request=json.loads(line)
    with (root/'requests').open('a') as handle: handle.write(line)
    if mode == 'crash': sys.exit(2)
    if mode == 'sentence_too_long':
        emit('input_too_long'); sys.exit(1)
    if mode in ('stall', 'ignore_stop'):
        while True: time.sleep(.1)
    if mode == 'oversized':
        print('x' * 20000, flush=True); continue
    ident=request['id']
    if mode == 'wrong_id': ident='stale'
    pcm=b'\x01\x00' * 2400
    if mode == 'invalid': pcm=b'\x01'
    for index in range(2):
        emit('audio', id=ident, pcm=base64.b64encode(pcm).decode())
        if json.loads(sys.stdin.readline()) != dict(type='ack', id=ident): sys.exit(3)
        with (root/'acks').open('a') as handle: handle.write('ack\n')
    emit('done', id=ident)
