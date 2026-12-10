"""Минимальный WebDAV-сервер для проверки синхронизации Kanban.

Зачем: автотестов в проекте нет, а синхронизация — самая рискованная часть приложения
(она меняет данные на сервере и на диске). Заглушка повторяет ровно те методы, которые
использует Sync.cs: MKCOL, PROPFIND (Depth 0 и 1), GET, PUT с проверкой If-Match.
Настоящие Яндекс.Диск и Mail.ru требуют аккаунта и в повседневной правке недоступны.

Запуск (подойдёт любой Python 3.8+, зависимостей нет):

    python tools/webdav-mock.py            # порт 5230
    python tools/webdav-mock.py 5240       # другой порт

В настройках синхронизации приложения укажите:

    адрес  — http://127.0.0.1:5230
    логин  — любой
    пароль — любой
    папка  — Kanban

Состояние живёт в памяти и пропадает при остановке сервера — это удобно: каждый прогон
начинается с пустого «облака». Ответы отдаются с ETag, поэтому проверяется и защита
от гонки через If-Match (при несовпадении — 412).
"""

import hashlib
import http.server
import socketserver
import sys
import urllib.parse

STORE = {}    # путь -> байты файла
META = {}     # путь -> ETag
COLS = set()  # созданные коллекции (папки)
REV = [0]     # счётчик ревизий для ETag

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 5230


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        # Тишина: иначе каждый PROPFIND засоряет консоль.
        pass

    def _path(self):
        return urllib.parse.unquote(self.path)

    def _send(self, code, body=b'', ctype='text/plain; charset=utf-8', headers=None):
        self.send_response(code)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body)))
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if body:
            self.wfile.write(body)

    def do_MKCOL(self):
        p = self._path()
        COLS.add(p if p.endswith('/') else p + '/')
        self._send(201)

    def do_PROPFIND(self):
        p = self._path()
        depth = self.headers.get('Depth', '0')
        length = int(self.headers.get('Content-Length') or 0)
        if length:
            self.rfile.read(length)

        if p not in COLS and p not in STORE:
            self._send(404)
            return

        hrefs = [p]
        if depth != '0':
            hrefs += [k for k in STORE if k.startswith(p) and k != p]
            hrefs += [c for c in COLS if c.startswith(p) and c != p]

        body = '<?xml version="1.0" encoding="utf-8"?><d:multistatus xmlns:d="DAV:">'
        for h in hrefs:
            body += ('<d:response><d:href>' + h + '</d:href><d:propstat><d:prop>'
                     '<d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status>'
                     '</d:propstat></d:response>')
        body += '</d:multistatus>'
        self._send(207, body.encode(), 'application/xml; charset=utf-8')

    def do_GET(self):
        p = self._path()
        data = STORE.get(p)
        if data is None:
            self._send(404)
            return
        self._send(200, data, 'application/json', {'ETag': META.get(p, '"0"')})

    def do_PUT(self):
        p = self._path()
        length = int(self.headers.get('Content-Length') or 0)
        data = self.rfile.read(length)

        # If-Match: клиент присылает ETag, который прочитал. Не совпал — значит файл
        # на сервере успел измениться, отдаём 412 и приложение покажет конфликт.
        ifmatch = self.headers.get('If-Match')
        if ifmatch and META.get(p) and ifmatch.strip() != META.get(p):
            self._send(412)
            return

        REV[0] += 1
        etag = '"r{0}-{1}"'.format(REV[0], hashlib.md5(data).hexdigest()[:8])
        STORE[p] = data
        META[p] = etag
        self._send(201, b'', headers={'ETag': etag})


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True


if __name__ == '__main__':
    with Server(('127.0.0.1', PORT), Handler) as httpd:
        print('WebDAV-заглушка: http://127.0.0.1:{0} (Ctrl+C — остановить)'.format(PORT))
        httpd.serve_forever()
