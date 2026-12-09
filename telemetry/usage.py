"""Daily usage receiver and local CSV report. Python standard library only."""
import argparse
import csv
import json
import sqlite3
import sys
import uuid
from datetime import date, datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

MANUAL = ('wander', 'fetch', 'throw', 'solo', 'nap', 'card')
ACTIONS = MANUAL + ('solo_auto', 'nap_auto', 'card_hover')


def utc_today():
    return datetime.now(timezone.utc).date()


def validate(data):
    if not isinstance(data, dict) or set(data) != {'day', 'platform', 'key', 'part', 'counts'}:
        raise ValueError('fields')
    day = date.fromisoformat(data['day'])
    if day.isoformat() != data['day'] or not utc_today() - timedelta(days=29) <= day <= utc_today():
        raise ValueError('day')
    key = uuid.UUID(data['key'])
    if str(key) != data['key'] or key.version != 4 or data['platform'] not in ('mac', 'windows'):
        raise ValueError('identity')
    if type(data['part']) is not int or not 0 <= data['part'] <= 2**31 - 1:
        raise ValueError('part')
    counts = data['counts']
    if not isinstance(counts, dict) or counts.keys() - set(ACTIONS):
        raise ValueError('actions')
    if any(type(n) is not int or not 1 <= n <= 2**31 - 1 for n in counts.values()):
        raise ValueError('count')


def initialize(db):
    with sqlite3.connect(db) as con:
        con.execute('PRAGMA journal_mode=WAL')
        columns = ', '.join(f'{a} INTEGER NOT NULL' for a in ACTIONS)
        con.execute(f'''CREATE TABLE IF NOT EXISTS usage (
            day TEXT, platform TEXT, key TEXT, part INTEGER, {columns},
            PRIMARY KEY(day,platform,key,part)) WITHOUT ROWID''')


def ingest(db, data):
    validate(data)
    values = [data[k] for k in ('day', 'platform', 'key', 'part')]
    values.extend(data['counts'].get(k, 0) for k in ACTIONS)
    marks = ','.join('?' for _ in values)
    updates = ','.join(f'{a}=MAX({a},excluded.{a})' for a in ACTIONS)
    with sqlite3.connect(db, timeout=5) as con:
        con.execute(f'INSERT INTO usage VALUES ({marks}) ON CONFLICT(day,platform,key,part) DO UPDATE SET {updates}', values)


def report(db, day=None, platform=None, action=None):
    with sqlite3.connect(Path(db).resolve().as_uri() + '?mode=ro', uri=True) as con:
        filters, params = [], []
        for name, value in [('day', day), ('platform', platform)]:
            if value is not None:
                filters.append(name + '=?')
                params.append(value)
        where = ' WHERE ' + ' AND '.join(filters) if filters else ''
        actions = (action,) if action else ACTIONS
        if any(a not in ACTIONS for a in actions):
            raise ValueError('action')
        active = ' OR '.join(f'{a}>0' for a in MANUAL)
        sums = ','.join(f'SUM({a})' for a in actions)
        rows = con.execute(f'''SELECT day, platform, COUNT(DISTINCT key),
            COUNT(DISTINCT CASE WHEN {active} THEN key END), {sums}
            FROM usage {where} GROUP BY day,platform ORDER BY day,platform''', params).fetchall()
    return [('day', 'platform', 'running', 'interacting', *actions), *rows]


def server(db, host, port):
    initialize(db)

    class Ingest(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass  # No IP, headers or payload in application logs.

        def do_POST(self):
            status = 400
            if self.path != '/v1/daily':
                status = 404
            elif self.headers.get_content_type() != 'application/json':
                status = 415
            else:
                try:
                    length = int(self.headers.get('Content-Length', '0'))
                    if 0 < length <= 4096:
                        ingest(db, json.loads(self.rfile.read(length)))
                        status = 204
                    else:
                        status = 413
                except (ValueError, TypeError, AttributeError, RecursionError, UnicodeError):
                    pass
                except sqlite3.Error:
                    status = 503
            self.send_response(status)
            self.send_header('Content-Length', '0')
            self.end_headers()

    return ThreadingHTTPServer((host, port), Ingest)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cmd = cli.add_subparsers(dest='command', required=True)
    serve = cmd.add_parser('serve')
    serve.add_argument('--host', default='127.0.0.1')
    serve.add_argument('--port', type=int, default=8765)
    show = cmd.add_parser('report')
    show.add_argument('--day')
    show.add_argument('--platform', choices=('windows', 'mac'))
    show.add_argument('--action', choices=ACTIONS)
    for sub in (serve, show):
        sub.add_argument('--db', required=True)
    args = cli.parse_args()
    if args.command == 'serve':
        with server(args.db, args.host, args.port) as http:
            http.serve_forever()
    else:
        csv.writer(sys.stdout).writerows(report(args.db, args.day, args.platform, args.action))


if __name__ == '__main__':
    main()
