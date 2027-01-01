import argparse
import socketserver
import sqlite3
from contextlib import closing
from protocol import MAX, NEXT, FIELDS, valid_id, validate, decode, encode, error


def execute(db, q):
    op, rid, iid = q['type'], q['request_id'], q.get('incident_id')
    ack = {'type': 'ACK', 'request_id': rid, 'operation': op}
    if op == 'LIST':
        reports = []
        size = 256
        for (raw,) in db.execute('SELECT data FROM reports ORDER BY rowid'):
            size += len(raw) + 1
            if size > MAX:
                return error(rid, 'LIST_TOO_LARGE')
            reports.append(decode(raw))
        return dict(ack, reports=reports)

    row = db.execute('SELECT data FROM reports WHERE id=?', (iid,)).fetchone()
    if op == 'SUBMIT':
        if row:
            return error(rid, 'INCIDENT_EXISTS')
        report = {k: q[k] for k in FIELDS[op]}
        report['status'] = 'RECEIVED'
        db.execute('INSERT INTO reports VALUES (?,?)', (iid, encode(report)))
    else:
        if not row:
            return error(rid, 'NOT_FOUND')
        report = decode(row[0])
        if op == 'UPDATE':
            if NEXT.get(report['status']) != q['status']:
                return error(rid, 'INVALID_TRANSITION')
            report['status'] = q['status']
            db.execute('UPDATE reports SET data=? WHERE id=?', (encode(report), iid))
    return dict(ack, report=report)


def process(db, raw):
    try:
        q = decode(raw)
    except (ValueError, RecursionError):
        return error(None, 'INVALID_JSON')
    rid = q.get('request_id') if isinstance(q, dict) else None
    problem = validate(q)
    if problem:
        return error(rid if valid_id(rid) else None, problem)
    # Commit the mutation and its replay result together before sending ACK.
    with db:
        db.execute('BEGIN IMMEDIATE')
        old = db.execute('SELECT body,result FROM requests WHERE id=?', (rid,)).fetchone()
        if old:
            return decode(old[1]) if old[0] == encode(q) else error(rid, 'REQUEST_CONFLICT')
        result = execute(db, q)
        if q['type'] in ('SUBMIT', 'UPDATE'):
            db.execute('INSERT INTO requests VALUES (?,?,?)', (rid, encode(q), encode(result)))
        return result


class Handler(socketserver.StreamRequestHandler): #مسئول مدیریت اتصال هر کلاینت است.
    timeout = 30

    def handle(self):
        try:
            with closing(sqlite3.connect(self.server.path)) as db:
                while True:
                    raw = self.rfile.readline(MAX + 1)
                    if len(raw) > MAX:
                        self.wfile.write(encode(error(None, 'TOO_LARGE')))
                        return
                    if not raw.endswith(b'\n'):
                        return
                    self.wfile.write(encode(process(db, raw)))
        except OSError:
            return


class Server(socketserver.ThreadingTCPServer): # ایجاد ترد جدا برای هر کلاینت
    allow_reuse_address = True

    def __init__(self, address, path):
        self.path = path
        with closing(sqlite3.connect(path)) as db:
            db.executescript('''
                CREATE TABLE IF NOT EXISTS reports(id TEXT PRIMARY KEY, data BLOB);
                CREATE TABLE IF NOT EXISTS requests(id TEXT PRIMARY KEY, body BLOB, result BLOB);
            ''')
        super().__init__(address, Handler)


if __name__ == '__main__':
    p = argparse.ArgumentParser() # default values
    p.add_argument('--host', default='127.0.0.1')
    p.add_argument('--port', type=int, default=5000)
    p.add_argument('--db', default='reports.db')
    args = p.parse_args()
    with Server((args.host, args.port), args.db) as server:
        print('Listening:', server.server_address)
        server.serve_forever()
