import json
import re

MAX = 4 * 1024 * 1024 # max size of message (4 MiB)
NEXT = {'RECEIVED': 'IN_PROGRESS', 'IN_PROGRESS': 'RESOLVED'} # نگاشت وضعیت فعلی به وضعیت مجاز بعدی
# تعریف فیلد های هر عملیات
FIELDS = {
    'SUBMIT': {'incident_id', 'origin', 'category', 'priority', 'description'},
    'GET_STATUS': {'incident_id'}, 'UPDATE': {'incident_id', 'status'}, 'LIST': set()
}


def valid_id(x):
    return isinstance(x, str) and bool(re.fullmatch('[a-zA-Z0-9_-]{1,64}', x))


def unique(pairs): # برای جلوگیری از کلید های تکراری در درخواست
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError('duplicate key')
    return obj


def decode(raw):
    return json.loads(raw.decode('utf8'), object_pairs_hook=unique)


def encode(obj):
    return json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode() + b'\n'


def error(rid, code):
    return {'type': 'ERROR', 'request_id': rid, 'code': code}


def validate(q):
    if not isinstance(q, dict) or not valid_id(q.get('request_id')):
        return 'INVALID_REQUEST_ID'
    op = q.get('type')
    if not isinstance(op, str) or op not in FIELDS:
        return 'UNKNOWN_TYPE'
    if set(q) != FIELDS[op] | {'request_id', 'type'}:
        return 'INVALID_FIELDS'
    if 'incident_id' in q and not valid_id(q['incident_id']):
        return 'INVALID_INCIDENT_ID'
    if op == 'SUBMIT' and q['priority'] not in ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL'):
        return 'INVALID_PRIORITY'
    if op == 'UPDATE' and q['status'] not in tuple(NEXT.values()):
        return 'INVALID_STATUS'
    for key in FIELDS[op]:
        value = q[key]
        if not isinstance(value, str) or not value.strip() or len(value) > (2000 if key == 'description' else 100):
            return 'INVALID_FIELDS'
        try:
            value.encode()
        except UnicodeError:
            return 'INVALID_FIELDS'
