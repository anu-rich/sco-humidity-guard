"""Weather feed health: what went wrong in the production, summed up from its event log.

Two error messages usually differ only in details: another URL query, another quoted value, another
uid or count. error_pattern() reduces a message to a pattern by putting placeholders in those places,
and leaves alone what names the kind of failure: error codes such as ERROR #5001 and HTTP status
codes. group() then puts the errors of each host together by pattern and reports, per pattern, how
often it happened, the earliest and the latest time, and the most recent message in full.

Standard library only, no IRIS import: IRIS calls it through Embedded Python (HGuard.Feed.Health),
and the offline tests import it directly.
"""
import re

_URL_QUERY = re.compile(r'''(https?://[^\s?"']+)\?[^\s"']*?(?=[:,;.)]?(?:\s|$))''')
_DOUBLE_QUOTED = re.compile(r'"[^"]*"')
_SINGLE_QUOTED = re.compile(r"'[^']*'")
_UID = re.compile(r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}(?:-\d+)?\b')
_NUMBER = re.compile(r'(?<![#\w])(?<!HTTP )\d+(?:\.\d+)?')
_SPACE = re.compile(r'\s+')


def error_pattern(text, limit=300):
    """An error message with placeholders for its varying details (see the module docstring)."""
    t = text or ''
    t = _URL_QUERY.sub(r'\1?...', t)
    t = _DOUBLE_QUOTED.sub('"..."', t)
    t = _SINGLE_QUOTED.sub("'...'", t)
    t = _UID.sub('<uid>', t)
    t = _NUMBER.sub('#', t)
    t = _SPACE.sub(' ', t).strip()
    return t[:limit]


def group(rows):
    """rows: [{host, text, time}] in time order.

    Returns [{host, pattern, count, first, last, example}]: the most frequent patterns first, ties by the
    latest time; example is the most recent message with that pattern.
    """
    found = {}
    for row in rows:
        key = (row.get('host') or '', error_pattern(row.get('text')))
        entry = found.get(key)
        if entry is None:
            entry = found[key] = {'host': key[0], 'pattern': key[1], 'count': 0, 'first': row.get('time'), 'last': None, 'example': ''}
        entry['count'] += 1
        entry['last'] = row.get('time')
        entry['example'] = (row.get('text') or '')[:500]
    return sorted(found.values(), key=lambda e: (-e['count'], '' if e['last'] is None else _desc(e['last']), e['host'], e['pattern']))


def _desc(text):
    """A sort key that orders time texts newest first."""
    return ''.join(chr(0x10FFFF - ord(c)) for c in text)


def streak(polls):
    """Polls in a row, newest first, in which the first weather source did not answer.

    polls: [{ok}] newest first.
    """
    n = 0
    for p in polls:
        if p.get('ok'):
            break
        n += 1
    return n
