"""Exercise the explicit host observer with a synthetic daemon on stdin/stdout only."""
import base64
import hashlib
import json
import struct
import socket
import tempfile
from pathlib import Path
import subprocess
import sys
import time
import threading
import traceback


PENDING = '11111111-1111-1111-1111-111111111111'
OTHER = '22222222-2222-2222-2222-222222222222'
THIRD = '33333333-3333-3333-3333-333333333333'


def read_exact(pipe, size):
    data = pipe.read(size)
    if len(data) != size:
        raise ValueError('The observer closed its pipe early')
    return data


def receive(pipe):
    first, second = read_exact(pipe, 2)
    assert first == 0x81 and second & 0x80
    size = second & 0x7f
    if size == 126:
        size = struct.unpack('>H', read_exact(pipe, 2))[0]
    assert size < 32768
    mask = read_exact(pipe, 4)
    payload = read_exact(pipe, size)
    return json.loads(bytes(byte ^ mask[index % 4] for index, byte in enumerate(payload)))


def send(pipe, data):
    payload = json.dumps(data, ensure_ascii=False).encode()
    header = bytes([0x81, len(payload)]) if len(payload) < 126 else bytes([0x81, 126]) + struct.pack('>H', len(payload))
    pipe.write(header + payload)
    pipe.flush()


def respond(source, sink, mode):
    request_line = source.readline()
    assert request_line == b'GET / HTTP/1.1\r\n', 'unexpected fixture handshake bytes: ' + request_line[:24].hex()
    headers = {}
    while True:
        line = source.readline()
        if line == b'\r\n':
            break
        name, value = line.split(b':', 1)
        headers[name.lower()] = value.strip()
    key = headers[b'sec-websocket-key']
    assert len(base64.b64decode(key, validate=True)) == 16
    accept = base64.b64encode(hashlib.sha1(key + b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest())
    sink.write(b'HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Accept: ' + accept + b'\r\n\r\n')
    sink.flush()
    request = receive(source)
    assert request['method'] == 'initialize' and request['params']['clientInfo']['name'] == 'shiba-peek-status'
    send(sink, {'id': request['id'], 'result': {}})
    assert receive(source) == {'method': 'initialized'}
    def answer(method, result):
        request = receive(source)
        assert request['method'] == method
        send(sink, {'id': request['id'], 'result': result})
        return request['params']
    assert answer('thread/loaded/list', {'data': [PENDING, OTHER], 'nextCursor': 'p2'}) == {'limit': 50}
    rows = [{'id': PENDING, 'name': '隔离测试', 'status': {'type': 'active', 'activeFlags': ['waitingOnApproval']}},
            {'id': THIRD if mode == '--devbox-rejected' else OTHER, 'name': 'Other', 'status': {'type': 'active', 'activeFlags': ['waitingOnUserInput']}}]
    params = answer('thread/list', {'data': rows})
    assert set(params.pop('includedThreadIds')) == {PENDING, OTHER}
    assert params == {'limit': 100, 'archived': False, 'useStateDbOnly': True, 'currentAccountOnly': True}
    if mode == '--devbox-ok':
        assert answer('thread/loaded/list', {'data': []}) == {'limit': 50, 'cursor': 'p2'}
        assert answer('thread/loaded/list', {'data': []}) == {'limit': 50}


def exercise(command, root, env, mode):
    with subprocess.Popen([*command, mode], cwd=root, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
        timer = threading.Timer(20, proc.kill)
        timer.start()
        try:
            respond(proc.stdout, proc.stdin, mode)
            assert proc.wait(timeout=10) == 0
        finally:
            timer.cancel()
            if proc.poll() is None:
                proc.kill()


def verify(command, root, env):
    for mode in ('--devbox-ok', '--devbox-rejected'):
        exercise(command, root, env, mode)
    diagnostic = root / 'synthetic-child-error.txt'
    fixture_env = dict(env, SHIBA_FIXTURE_PYTHON=sys.executable, SHIBA_FIXTURE_SCRIPT=str(Path(__file__).resolve()),
                       SHIBA_FIXTURE_DIAGNOSTIC=str(diagnostic))
    for mode in ('--fixture-child', '--cancel-child'):
        try:
            subprocess.run([*command, mode], cwd=root, env=fixture_env, timeout=15, check=True)
        finally:
            if diagnostic.exists():
                print(diagnostic.read_text(encoding='utf-8'), file=sys.stderr, flush=True)
                diagnostic.unlink()
    print('Passed explicit Dev Box observer: fixed SSH command, selected alias, framed official RPC, loaded approvals, pagination, atomic rejection and cancellation.')


def verify_real_proxy(command, root, env, codex):
    # The CLI talks only to this fixture's random socket in a temporary directory.
    with tempfile.TemporaryDirectory(prefix='sp-', dir='/tmp') as tmp, socket.socket(socket.AF_UNIX) as server:
        endpoint = str(Path(tmp) / 'fixture.sock')
        server.bind(endpoint)
        server.listen(1)
        server.settimeout(8)
        fixture_env = dict(env, SHIBA_FIXTURE_CODEX=codex, SHIBA_FIXTURE_SOCKET=endpoint)
        with subprocess.Popen([*command, '--proxy-child'], cwd=root, env=fixture_env) as observer:
            try:
                with server.accept()[0] as peer:
                    peer.settimeout(10)
                    with peer.makefile('rb') as source, peer.makefile('wb') as sink:
                        respond(source, sink, '--devbox-ok')
                assert observer.wait(timeout=10) == 0
            finally:
                if observer.poll() is None:
                    observer.kill()
    print('Passed installed codex app-server proxy over a disposable Unix socket: production Windows observer read synthetic approvals and cleared them.')


if __name__ == '__main__':
    if sys.argv[1:] == ['--cancel-child']:
        time.sleep(20)
    elif sys.argv[1:] == ['--fixture-child']:
        try:
            respond(sys.stdin.buffer, sys.stdout.buffer, '--devbox-ok')
        except Exception:
            import os
            diagnostic = os.environ.get('SHIBA_FIXTURE_DIAGNOSTIC')
            if diagnostic:
                Path(diagnostic).write_text(traceback.format_exc(), encoding='utf-8')
            raise
    else:
        raise SystemExit('Expected test input mode')
