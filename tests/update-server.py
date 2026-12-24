# Stands in for github.com and raw.githubusercontent.com in update.sh.
# /tmp/mode says what goes wrong; /tmp/up holds the files.
import http.server, json, os, ssl

LGWS = '/lewisdoesstuff/lifesgoodwithoutspying'
LISTS = LGWS + '/v0.13.0/app/init/blocklist.d/'
VERSION = '/josippapez/webos_lockout/main/VERSION'
TAGS = {'oddtag': 'https://github.com' + LGWS + '/releases/tag/v1;reboot', 'elsewhere': 'https://evil.example/v1.0'}


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        pass

    def answer(self, status, body=b'', **headers):
        self.send_response(status)
        for name, value in headers.items():
            self.send_header(name, value)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        with open('/tmp/requests', 'a') as log:
            log.write(json.dumps([self.headers['Host'] + self.path, dict(self.headers)]) + '\n')
        mode = open('/tmp/mode').read().strip()
        if self.path == LGWS + '/releases/latest':
            return self.answer(302, Location=TAGS.get(mode, 'https://github.com' + LGWS + '/releases/tag/v0.13.0'))
        file = '/tmp/up/' + os.path.basename(self.path)
        if not (self.path.startswith(LISTS) or self.path == VERSION) or not os.path.exists(file):
            return self.answer(404)
        body = open(file, 'rb').read()
        if file.endswith('10-smartad.txt'):
            if mode == 'html':
                body = b'<!DOCTYPE html>\n<html>\n<head><title>x</title>\n</head><body>\n<p>Error</p>\ngithub.com\n</body></html>\n'
            if mode == 'huge':
                body = b'a.example.com\n' * 100000
            if mode == 'cut':
                body = body[:900]
            if mode == 'short':  # the connection breaks half way
                self.send_response(200)
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body[:900])
                self.close_connection = True
                return
        self.answer(200, body)


context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain('/tmp/srv.pem')
server = http.server.ThreadingHTTPServer(('127.0.0.1', 443), Handler)
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
