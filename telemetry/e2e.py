"""Run real telemetry clients against a temporary loopback collector and check the CSV."""
import argparse
import csv
import http.client
import json
import os
import socket
import subprocess
import sys
import sqlite3
import uuid
import tempfile
import threading
import time as clock
from contextlib import contextmanager
from datetime import datetime, time, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import usage

ROOT = Path(__file__).resolve().parents[1]


@contextmanager
def running(server):
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield server.server_port
    finally:
        server.shutdown()
        thread.join()
        server.server_close()


def post(port, body):
    con = http.client.HTTPConnection('127.0.0.1', port, timeout=10)
    try:
        con.request('POST', '/v1/daily', body, {'Content-Type': 'application/json'})
        res = con.getresponse()
        res.read()
        return res.status
    finally:
        con.close()


def check_upgrade(db):
    day = str(usage.utc_today())
    key = str(uuid.uuid4())
    identity = (day, 'mac', key, 0)
    with sqlite3.connect(db) as con:
        legacy = ','.join(a + ' INTEGER NOT NULL' for a in usage.LEGACY)
        con.execute(f'CREATE TABLE usage(day TEXT,platform TEXT,key TEXT,part INTEGER,{legacy}, PRIMARY KEY(day,platform,key,part)) WITHOUT ROWID')
        con.execute('INSERT INTO usage VALUES (?,?,?,?,1,0,0,0,0,0,0,0,0)', identity)
    assert usage.report(db, action='wander')[1] == (day, 'mac', 1, 1, 1)
    usage.initialize(db)
    old = dict(day=day, platform='mac', key=key, part=0, counts={'wander': 1})
    usage.ingest(db, dict(old, counts={'size_180': 1}, coat='white', size=180, revision=3))
    usage.ingest(db, dict(old, counts={'size_155': 1}, coat='golden', size=155, revision=2))
    usage.ingest(db, old)
    assert usage.dashboard_data(db)['appearance'] == [(day, 'mac', 'white', 180, 1)]
    assert usage.report(db, action='wander')[1] == (day, 'mac', 1, 1, 1)
    usage.ingest(db, dict(old, part=1, counts={}, coat='black', size=120, revision=1))
    usage.ingest(db, dict(old, counts={}, coat='white', size=180, revision=5))
    assert usage.dashboard_data(db)['appearance'] == [(day, 'mac', 'black', 120, 1)]
    assert usage.report(db, action='size_155')[1] == (day, 'mac', 1, 1, 1)
    usage.ingest(db, dict(old, part=2, counts={'coat_sesame': 1}, coat='sesame', size=120, revision=1))
    assert usage.dashboard_data(db)['appearance'] == [(day, 'mac', 'sesame', 120, 1)]
    assert usage.report(db, action='coat_sesame')[1] == (day, 'mac', 1, 1, 1)


def fixture(db, platforms, folder):
    check_upgrade(folder / 'legacy.sqlite')
    midnight = datetime.combine(usage.utc_today(), time(), tzinfo=timezone.utc)
    deliveries = {p: [] for p in platforms}
    held = {p: 0 for p in platforms}
    with running(usage.server(db, '127.0.0.1', 0)) as collector:
        class LoseFirstReceipt(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_POST(self):
                body = self.rfile.read(int(self.headers['Content-Length']))
                data = json.loads(body)
                platform = data['platform']
                if self.path == '/hold':
                    # Wait until the client withdraws the in-flight request.
                    held[platform] += 1
                    (folder / (platform + '.started')).touch()
                    deadline = clock.monotonic() + 8
                    while not (folder / (platform + '.cancelled')).exists() and clock.monotonic() < deadline:
                        clock.sleep(0.02)
                    self.close_connection = True
                    return
                status = post(collector, body)
                records = deliveries[data['platform']]
                records.append(data)
                self.send_response(503 if len(records) == 1 and status == 204 else status)
                self.end_headers()

        with running(ThreadingHTTPServer(('127.0.0.1', 0), LoseFirstReceipt)) as proxy, socket.socket() as offline:
            offline.bind(('127.0.0.1', 0))  # Reserve a port without listening: real connection refusal.
            env = dict(os.environ, SHIBA_USAGE_FIXTURE=str(folder), SHIBA_USAGE_MIDNIGHT=str(int(midnight.timestamp())),
                       SHIBA_USAGE_OFFLINE=f'http://127.0.0.1:{offline.getsockname()[1]}/v1/daily',
                       SHIBA_USAGE_RECEIVER=f'http://127.0.0.1:{proxy}/v1/daily', DOTNET_CLI_TELEMETRY_OPTOUT='1',
                       DOTNET_GENERATE_ASPNET_CERTIFICATE='false', DOTNET_NOLOGO='1')
            for platform in platforms:
                command = (['swift', 'test', '--package-path', 'mac', '--filter', 'syntheticUsageReport'] if platform == 'mac' else
                           ['dotnet', 'run', '--project', 'telemetry/tests/WindowsClient.csproj'])
                subprocess.run(command, cwd=ROOT, env=env, check=True)
        assert all(n == 1 for n in held.values()), 'A withdrawn client sent again'
        for records in deliveries.values():
            assert len(records) >= 5 and records[0] == records[1], 'Lost acknowledgement was not retried verbatim'
            keys_by_day = [{r['key'] for r in records if r['day'] == day} for day in sorted({r['day'] for r in records})]
            assert len(keys_by_day) == 2 and keys_by_day[0].isdisjoint(keys_by_day[1]), 'Daily identifiers must rotate'
            for r in reversed(records):  # replay all snapshots in reverse delivery order
                assert post(collector, json.dumps(r)) == 204
            for invalid in [dict(records[0], title='private'), dict(records[0], counts={'path': 1}),
                            dict(records[0], counts={'throw': -1}), dict(records[0], counts={'card': True}),
                            dict(records[0], coat='private', size=100, revision=1),
                            dict(records[0], coat='white', size=201, revision=1), dict(records[0], counts={'size_99': 1})]:
                assert post(collector, json.dumps(invalid)) == 400

    today = midnight.date()
    for platform in platforms:
        expected = dict.fromkeys(usage.ACTIONS, 0)
        expected.update(wander=2, fetch=1, throw=1, solo=1, nap=1, card=1, solo_auto=1, nap_auto=2,
                        card_hover=1, open_remote=1, head_pat=1, rest=2, dock=1, card_close=1, coat_white=1, coat_golden=1,
                        size_150=1, source_copilot=1, source_codex=1, preview_attention=1, preview_live=1)
        yesterday = str(today - timedelta(days=1))
        rows = usage.report(db, platform=platform)
        assert dict(zip(usage.ACTIONS, rows[1][4:])) == expected, {k:(got,expected[k]) for k,got in zip(usage.ACTIONS, rows[1][4:]) if got!=expected[k]}
        assert rows[1:] == [(yesterday, platform, 2, 1, *expected.values()),
                            (str(today), platform, 1, 0, *[0 for _ in expected])], rows
        assert usage.report(db, day=yesterday, platform=platform, action='throw')[1:] == [(yesterday, platform, 2, 1, 1)]
        appearances = usage.dashboard_data(db)['appearance']
        assert (yesterday, platform, 'golden', 150, 1) in appearances and (yesterday, platform, 'black', 120, 1) in appearances
        assert (str(today), platform, 'golden', 150, 1) in appearances
    csv.writer(sys.stdout).writerows(usage.report(db))


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--platform', choices=['mac', 'windows', 'both'], default='both')
    cli.add_argument('--db', type=Path, help='Keep the synthetic SQLite database at a new path')
    args = cli.parse_args()
    if args.db and args.db.exists():
        cli.error('Choose a new path for the synthetic database')
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        db = args.db.resolve() if args.db else folder / 'synthetic.sqlite'
        fixture(db, ['mac', 'windows'] if args.platform == 'both' else [args.platform], folder)


if __name__ == '__main__':
    main()
