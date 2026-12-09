"""Read current approval flags from the connected host's existing Codex daemon.

Sent on stdin to python3 -IBu -. No installation, history, hooks or on-disk state.
Only completed snapshots leave the host. A disconnect discards the snapshot.
"""
import base64
import hashlib
import json
import os
import secrets
import signal
import socket
import struct
import sys
import time
import uuid
from pathlib import Path


class ControlSocket:
    """RFC 6455 JSON messages on a local Unix socket (no third-party dependencies)."""

    def __init__(self, path):
        self.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.socket.settimeout(8)
        self.socket.connect(str(path))
        self.reader = self.socket.makefile('rb')
        key = base64.b64encode(secrets.token_bytes(16))
        self.socket.sendall(b'GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\n'
                            b'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: '
                            + key + b'\r\n\r\n')
        if self.reader.readline(1024).split()[1:2] != [b'101']:
            raise ValueError('control socket unavailable')
        headers = {}
        for _ in range(32):
            line = self.reader.readline(2048)
            if line == b'\r\n':
                break
            name, value = line.split(b':', 1)
            headers[name.lower()] = value.strip()
        accept = hashlib.sha1(key + b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest()
        if headers.get(b'sec-websocket-accept') != base64.b64encode(accept):
            raise ValueError('invalid upgrade')
        self.sequence = 0

    def send(self, opcode, data):
        size = len(data)
        lengths = bytes([size | 128]) if size < 126 else b'\xfe' + struct.pack('!H', size)
        mask = secrets.token_bytes(4)
        body = bytes(b ^ mask[i % 4] for i, b in enumerate(data))
        self.socket.sendall(bytes([128 | opcode]) + lengths + mask + body)

    def receive(self):
        message = bytearray()
        fragmented = False
        while True:
            head = self.reader.read(2)
            if len(head) != 2:
                raise EOFError()
            flags, length = head
            if flags & 0x70 or length & 128:
                raise ValueError('unexpected frame')
            if length == 126:
                length, = struct.unpack('!H', self.reader.read(2))
            elif length == 127:
                length, = struct.unpack('!Q', self.reader.read(8))
            opcode = flags & 15
            if length + len(message) > 4 * 1024 * 1024 or (opcode >= 8 and length > 125):
                raise ValueError('large frame')
            payload = self.reader.read(length)
            if len(payload) != length or opcode == 8:
                raise EOFError()
            if opcode == 9:
                self.send(10, payload)
                continue
            if opcode == 10:
                continue
            if opcode != (0 if fragmented else 1):
                raise ValueError('unexpected message')
            message.extend(payload)
            if flags & 128:
                return json.loads(message)
            fragmented = True

    def call(self, method, params):
        self.sequence += 1
        self.send(1, json.dumps(dict(id=self.sequence, method=method, params=params)).encode())
        while True:
            reply = self.receive()
            if reply.get('id') == self.sequence and 'method' not in reply:
                return reply['result']


def pending_threads(client):
    approvals = []
    cursor = None
    seen = set()
    while True:
        page = client.call('thread/loaded/list', dict(limit=50, cursor=cursor))
        ids = page['data']
        if ids:
            result = client.call('thread/list', dict(includedThreadIds=ids, limit=100,
                                                     useStateDbOnly=True, archived=False, currentAccountOnly=True))
            for thread in result['data']:
                status = thread.get('status') or {}
                if (thread['id'] in ids and status.get('type') == 'active' and
                        'waitingOnApproval' in status.get('activeFlags', [])):
                    approvals.append(dict(id=str(uuid.UUID(thread['id'])), name=(thread.get('name') or '')[:160]))
        cursor = page.get('nextCursor')
        if not cursor:
            return approvals
        if cursor in seen or len(seen) >= 100:
            raise ValueError('incomplete snapshot')
        seen.add(cursor)


def main():
    home = Path(os.environ.get('CODEX_HOME') or Path.home() / '.codex')
    signal.alarm(12)
    client = ControlSocket(home / 'app-server-control/app-server-control.sock')
    client.call('initialize', dict(clientInfo=dict(name='shiba-peek-status', version='1'), capabilities={}))
    client.send(1, b'{"method":"initialized"}')
    while True:
        signal.alarm(12)
        print(json.dumps(pending_threads(client)), flush=True)
        signal.alarm(0)
        if '--once' in sys.argv:
            return
        time.sleep(2)


if __name__ == '__main__':
    try:
        main()
    except (OSError, EOFError, ValueError, KeyError, TypeError, struct.error):
        sys.exit(1)
