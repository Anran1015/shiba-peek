"""Render aggregate-only operator views; never expose them on the ingest listener."""
import base64
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def render(data, synthetic=False, live=False):
    root = Path(__file__).resolve().parent
    art = root.parent / 'windows/Heads/rest.png'
    data = dict(data, synthetic=synthetic, live=live)
    payload = json.dumps(data, ensure_ascii=False, separators=(',', ':')).replace('<', '\u003c')
    return (root / 'dashboard.html').read_text(encoding='utf-8').replace('__PET_ICON__', base64.b64encode(art.read_bytes()).decode()).replace('__AGGREGATES__', payload)


def dashboard_server(page, port):
    class Dashboard(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            if self.path != '/':
                self.send_error(404)
                return
            body = page().encode('utf-8')
            self.send_response(200)
            self.send_header('Content-Type', 'text/html; charset=utf-8')
            self.send_header('Cache-Control', 'no-store')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    return ThreadingHTTPServer(('127.0.0.1', port), Dashboard)
