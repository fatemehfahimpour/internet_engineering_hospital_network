import argparse
import json
import socket
from uuid import uuid4
from protocol import encode, decode, MAX


def main(admin=False):
    p = argparse.ArgumentParser()
    p.add_argument('--host', default='127.0.0.1')
    p.add_argument('--port', type=int, default=5000)
    p.add_argument('--request-id', default=str(uuid4())) # unique request id
    subs = p.add_subparsers(dest='type', required=True)
    if admin:
        subs.add_parser('LIST')
        update = subs.add_parser('UPDATE')
        update.add_argument('incident_id')
        update.add_argument('status')
    else:
        submit = subs.add_parser('SUBMIT')
        for field in ('incident_id', 'origin', 'category', 'priority', 'description'):
            submit.add_argument(field)
        subs.add_parser('GET_STATUS').add_argument('incident_id')
    q = vars(p.parse_args())
    address = q.pop('host'), q.pop('port')
    print('request_id:', q['request_id'])
    try:
        with socket.create_connection(address, timeout=5) as sock, sock.makefile('rb') as stream:
            sock.sendall(encode(q))
            raw = stream.readline(MAX + 1)
            if not raw.endswith(b'\n') or len(raw) > MAX:
                raise ValueError('incomplete response')
            reply = decode(raw)
            if not isinstance(reply, dict) or reply.get('request_id') != q['request_id'] or reply.get('type') not in ('ACK', 'ERROR'):
                raise ValueError('unexpected response')
    except (OSError, ValueError) as exc:
        raise SystemExit(f'UNKNOWN: {exc}')
    print(json.dumps(reply, ensure_ascii=False, indent=2))
    return int(reply['type'] == 'ERROR')


if __name__ == '__main__':
    raise SystemExit(main())
