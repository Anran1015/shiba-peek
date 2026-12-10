"""Daily usage receiver, local dashboard and CSV report. Python standard library only."""
import argparse
import csv
from contextlib import closing
from collections import defaultdict
import json
import sqlite3
import sys
import uuid
from datetime import date, datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

LEGACY_MANUAL = ('wander', 'fetch', 'throw', 'solo', 'nap', 'card')
LEGACY = LEGACY_MANUAL + ('solo_auto', 'nap_auto', 'card_hover')
COATS = ('black', 'golden', 'sesame', 'white')
AUTO = ('solo_auto', 'nap_auto', 'card_hover', 'update_check_auto')
SIZES = tuple(f'size_{n}' for n in range(100, 201))
MANUAL = LEGACY_MANUAL + (
    'dock', 'rest', 'wake', 'pet', 'head_pat', 'tilt', 'drag', 'take_ball', 'keep_solo',
    'card_close', 'open_codex', 'open_remote', 'open_copilot', 'hide', 'show', 'quit', 'update_check', 'update_handoff',
    'source_off', 'source_codex', 'source_copilot', 'language_system', 'language_en', 'language_zh',
    'preview_idle', 'preview_working', 'preview_attention', 'preview_complete', 'preview_live',
) + tuple('coat_' + coat for coat in COATS) + SIZES
ACTIONS = MANUAL + AUTO


def utc_today():
    return datetime.now(timezone.utc).date()


def validate(data):
    base = {'day', 'platform', 'key', 'part', 'counts'}
    if not isinstance(data, dict) or set(data) not in (base, base | {'coat', 'size', 'revision'}):
        raise ValueError('fields')
    if 'coat' in data and (data['coat'] not in COATS or type(data['size']) is not int or
                           not 100 <= data['size'] <= 200 or type(data['revision']) is not int or
                           not 1 <= data['revision'] <= 2**31 - 1):
        raise ValueError('appearance')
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
        columns = ', '.join(f'{a} INTEGER NOT NULL' for a in LEGACY)
        con.execute(f'''CREATE TABLE IF NOT EXISTS usage (
            day TEXT, platform TEXT, key TEXT, part INTEGER, {columns},
            PRIMARY KEY(day,platform,key,part)) WITHOUT ROWID''')
        con.execute('''CREATE TABLE IF NOT EXISTS actions (
            day TEXT, platform TEXT, key TEXT, part INTEGER, action TEXT, n INTEGER NOT NULL,
            PRIMARY KEY(day,platform,key,part,action)) WITHOUT ROWID''')
        con.execute('''CREATE TABLE IF NOT EXISTS appearance (
            day TEXT, platform TEXT, key TEXT, part INTEGER, revision INTEGER, coat TEXT, size INTEGER,
            PRIMARY KEY(day,platform,key)) WITHOUT ROWID''')


def ingest(db, data):
    validate(data)
    values = [data[k] for k in ('day', 'platform', 'key', 'part')]
    identity = list(values)
    values.extend(data['counts'].get(k, 0) for k in LEGACY)
    marks = ','.join('?' for _ in values)
    updates = ','.join(f'{a}=MAX({a},excluded.{a})' for a in LEGACY)
    with sqlite3.connect(db, timeout=5) as con:
        con.execute(f'INSERT INTO usage(day,platform,key,part,{",".join(LEGACY)}) VALUES ({marks}) ON CONFLICT(day,platform,key,part) DO UPDATE SET {updates}', values)
        con.executemany('''INSERT INTO actions VALUES (?,?,?,?,?,?) ON CONFLICT DO UPDATE SET n=MAX(n,excluded.n)''',
                        [(*identity, a, n) for a, n in data['counts'].items() if a not in LEGACY])
        if 'coat' in data:
            con.execute('''INSERT INTO appearance VALUES (?,?,?,?,?,?,?) ON CONFLICT DO UPDATE SET
                part=excluded.part, revision=excluded.revision, coat=excluded.coat, size=excluded.size
                WHERE (excluded.part,excluded.revision) > (appearance.part,appearance.revision)''',
                        (*identity, data['revision'], data['coat'], data['size']))


def report(db, day=None, platform=None, action=None):
    with reader(db) as con:
        return report_rows(con, day, platform, action)


def reader(db):
    con = sqlite3.connect(Path(db).resolve().as_uri() + '?mode=ro', uri=True)
    con.execute('BEGIN')
    return closing(con)


def report_rows(con, day=None, platform=None, action=None):
    filters, params = [], []
    for name, value in [('day', day), ('platform', platform)]:
        if value is not None:
            filters.append(name + '=?')
            params.append(value)
    where = ' WHERE ' + ' AND '.join(filters) if filters else ''
    actions = (action,) if action else ACTIONS
    if any(a not in ACTIONS for a in actions):
        raise ValueError('action')
    extended = con.execute("SELECT 1 FROM sqlite_master WHERE name='actions'").fetchone()
    active = ' OR '.join(f'{a}>0' for a in LEGACY_MANUAL)
    if extended:
        auto = ','.join("'" + a + "'" for a in AUTO)
        active += f''' OR EXISTS (SELECT 1 FROM actions a WHERE
            (a.day,a.platform,a.key,a.part)=(usage.day,usage.platform,usage.key,usage.part)
            AND a.action NOT IN ({auto}))'''
    sums = ','.join(f'SUM({a})' for a in LEGACY)
    totals = con.execute(f'''SELECT day, platform, COUNT(DISTINCT key),
        COUNT(DISTINCT CASE WHEN {active} THEN key END), {sums}
        FROM usage {where} GROUP BY day,platform ORDER BY day,platform''', params).fetchall()
    extra = defaultdict(dict)
    if extended:
        for d, p, a, n in con.execute(f'SELECT day,platform,action,SUM(n) FROM actions {where} GROUP BY day,platform,action', params):
            extra[d, p][a] = n
    rows = []
    for day, platform, running, interacting, *counts in totals:
        values = dict(zip(LEGACY, counts))
        values.update(extra[day, platform])
        rows.append((day, platform, running, interacting, *(values.get(a, 0) for a in actions)))
    return [('day', 'platform', 'running', 'interacting', *actions), *rows]


def dashboard_data(db):
    with reader(db) as con:
        header, *rows = report_rows(con)
        looks = []
        if con.execute("SELECT 1 FROM sqlite_master WHERE name='appearance'").fetchone():
            looks = con.execute('''SELECT day,platform,coat,size,COUNT(*) FROM appearance
                GROUP BY day,platform,coat,size ORDER BY day,platform,coat,size''').fetchall()
    days = [dict(zip(header[:4], row[:4]), counts={k: v for k, v in zip(header[4:], row[4:]) if v})
            for row in rows]
    return {'days': days, 'appearance': looks, 'automatic': AUTO}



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
                    if 0 < length <= 8192:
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
    dash = cmd.add_parser('dashboard', help='Local read-only dashboard or portable HTML snapshot')
    dash.add_argument('--port', type=int, default=8766)
    dash.add_argument('--output', type=Path)
    dash.add_argument('--synthetic', action='store_true', help='Label this dataset as synthetic')
    for sub in (serve, show, dash):
        sub.add_argument('--db', required=True)
    args = cli.parse_args()
    if args.command == 'dashboard':
        from dashboard import render, dashboard_server
        def page():
            return render(dashboard_data(args.db), args.synthetic, live=args.output is None)
        if args.output:
            args.output.write_text(page(), encoding='utf-8')
        else:
            with dashboard_server(page, args.port) as http:
                print(f'http://127.0.0.1:{http.server_port}/', flush=True)
                http.serve_forever()
    elif args.command == 'serve':
        with server(args.db, args.host, args.port) as http:
            http.serve_forever()
    else:
        csv.writer(sys.stdout).writerows(report(args.db, args.day, args.platform, args.action))


if __name__ == '__main__':
    main()
