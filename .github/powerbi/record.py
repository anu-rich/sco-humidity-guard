# -*- coding: utf-8 -*-
"""Records every answer of the installed application that the Power BI report and its check read (report.py), for standin.py.

python3 record.py <address> <answers.json>      (the user and password come from SCO_USER and SCO_PASSWORD)

When report.py has a function prepare, it plays the story of the application first, and may save earlier moments of it too:
answers-<moment>.json.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request
from base64 import b64encode

import report

address, out = sys.argv[1:3]
login = "Basic " + b64encode(f"{os.environ['SCO_USER']}:{os.environ['SCO_PASSWORD']}".encode()).decode()
answers = {}


def request(method, path, body=None):
    q = urllib.request.Request(address + path, method=method, data=None if body is None else json.dumps(body).encode(),
                               headers={"Authorization": login, "Accept": "application/json", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(q, timeout=180) as r:
            return {"status": r.status, "body": r.read().decode("utf-8")}
    except urllib.error.HTTPError as e:
        return {"status": e.code, "body": e.read().decode("utf-8", "replace")}


def call(method, path, body=None, patience=0):
    """for report.prepare: one request that must succeed, not recorded; 409 (not yet) is asked again for so many seconds"""
    a, start = request(method, path, body), time.time()
    while a["status"] == 409 and time.time() - start < patience:
        time.sleep(10)
        a = request(method, path, body)
    if a["status"] >= 300:
        raise SystemExit(f"{method} {path}: {a['status']} {a['body'][:500]}")
    return json.loads(a["body"] or "null")


def api(path):
    if path not in answers:
        answers[path] = request("GET", path)
        print(answers[path]["status"], len(answers[path]["body"]), path)
    a = answers[path]
    return json.loads(a["body"]) if a["status"] == 200 else None


def save(file):
    """every answer the report needs, as the application gives it now"""
    answers.clear()
    for path in report.requests(api):
        api(path)
    report.expected(api)
    with open(file, "w", encoding="utf-8") as f:
        json.dump(answers, f)
    print("saved", file)


if hasattr(report, "prepare"):
    report.prepare(call, lambda moment: save(out.replace(".json", f"-{moment}.json")))
save(out)
