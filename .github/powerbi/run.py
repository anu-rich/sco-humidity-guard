# -*- coding: utf-8 -*-
"""Opens the Power BI project in Power BI Desktop, refreshes it, compares its figures with the REST API and saves the .pbix; then
opens the .pbix like a reader, compares again, clicks through the pages and takes the pictures. What the report must show and the
clicks are in report.py.

    python run.py demo    <folder with the .pbip> <output folder>
    python run.py install <folder with the .pbip> <output folder> <answers.json>

demo      refreshes from the public demo (the address in the project).
install   refreshes from http://localhost:52773 with user and password, like a reader who installed the application. The answers are
          those of a real installation, recorded on a Linux machine (record.py) and served by standin.py, because a Windows machine of
          GitHub Actions cannot run Linux containers. The saved .pbix has the demo's address again and no login.
          Earlier moments of the application's story, recorded as answers-<moment>.json, are refreshed and compared first.
"""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
from base64 import b64encode

import desktop
import report

LOCAL = "http://localhost:52773"


def getter(address, login=None):
    def api(path):
        q = urllib.request.Request(address + path, headers={"Accept": "application/json", "User-Agent": "powerbi-report-check"})
        if login:
            q.add_header("Authorization", "Basic " + b64encode(":".join(login).encode()).decode())
        with urllib.request.urlopen(q, timeout=90) as r:
            return json.load(r)
    return api


def plain(v):
    """Power BI answers whole numbers as int, long or double"""
    return int(v) if isinstance(v, float) and v == int(v) else v


def compare(got, want, out):
    """every figure of every query; returns the number of rows that differ"""
    figures, wrong = 0, []
    for q, rows in want.items():
        a = sorted([[plain(v) for v in r] for r in got[q]], key=str)
        b = sorted([[plain(v) for v in r] for r in rows], key=str)
        figures += sum(len(r) for r in b)
        if len(a) != len(b):
            wrong.append(f"{q}: {len(a)} rows in Power BI, {len(b)} from the API")
        wrong += [f"{q}: Power BI {x}  API {y}" for x, y in zip(a, b) if x != y]
        print(f"{q}: {len(b)} rows, {'equal' if a == b else 'DIFFERENT'}")
    for w in wrong[:40]:
        print("  ", w)
    line = f"{figures} figures compared with the API, {len(wrong)} rows differ"
    print(line)
    with open(os.path.join(out, "check.txt"), "a", encoding="utf-8") as f:
        f.write("\n".join([line] + wrong) + "\n")
    return len(wrong)


def local_copy(folder, work, login):
    """a copy of the project whose three parameters point to the installation on this machine"""
    shutil.rmtree(work, ignore_errors=True)
    shutil.copytree(folder, work)
    file = os.path.join(work, report.PROJECT + ".SemanticModel", "definition", "expressions.tmdl")
    with open(file, encoding="utf-8") as f:
        text = f.read()
    for name, value in (("SCO address", LOCAL), ("SCO user", login[0]), ("SCO password", login[1])):
        text, n = re.subn(rf"(expression '{name}' = )\"[^\"]*\"", lambda m: m.group(1) + '"' + value + '"', text)
        assert n == 1, name
    with open(file, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    return work


def serve(answers, out):
    """the recorded answers at http://localhost:52773, behind the same login as the installation"""
    log = open(os.path.join(out, "requests.txt"), "a", encoding="utf-8")
    server = subprocess.Popen([sys.executable, "-X", "utf8", os.path.join(desktop.HERE, "standin.py"), answers], stdout=log, stderr=log)
    time.sleep(3)
    if server.poll() is not None:
        raise SystemExit("the stand-in did not start, see requests.txt")
    return server


def main():
    mode, folder, out = sys.argv[1], os.path.abspath(sys.argv[2]), os.path.abspath(sys.argv[3])
    os.makedirs(out, exist_ok=True)
    d, server, bad, address, api = None, None, 0, report.ADDRESS, getter(report.ADDRESS)

    def refreshed(want):
        """the project, refreshed; returns the number of rows that differ from the API"""
        nonlocal d
        d = d or desktop.Desktop(os.path.join(folder, report.PROJECT + ".pbip"), out)
        d.refresh()
        d.settle()
        return compare(d.dax(report.QUERIES), want, out)

    if mode == "install":
        login = (os.environ["SCO_USER"], os.environ["SCO_PASSWORD"])
        address, api = LOCAL, getter(LOCAL, login)
        folder = local_copy(folder, os.path.join(tempfile.gettempdir(), "powerbi-local-copy"), login)     # holds the login: never uploaded
        answers = os.path.splitext(os.path.abspath(sys.argv[4]))[0]
        for earlier in sorted(glob.glob(answers + "-*.json")):
            moment = os.path.splitext(earlier)[0][len(answers) + 1:]
            print("--- the project, refreshed from", address, "at an earlier moment:", moment)
            server = serve(earlier, out)
            bad += refreshed(report.expected(api)[0])
            d.canvas_picture("0-" + moment)
            server.kill()
            server.wait()
        server = serve(answers + ".json", out)
    want, facts = report.expected(api)

    print("--- the project, refreshed from", address)
    bad += refreshed(want)
    if mode == "install":
        d.set_parameters({"SCO address": report.ADDRESS, "SCO user": "", "SCO password": ""})
    pbix = os.path.join(out, report.PROJECT + ".pbix")
    d.save_pbix(pbix)

    print("--- the saved .pbix, opened like a reader opens it, without a refresh")
    d = desktop.Desktop(pbix, out)
    inside = {n: e.split('"')[1] for n, e in d.dax({"e": "SELECT [Name], [Expression] FROM $SYSTEM.TMSCHEMA_EXPRESSIONS"})["e"] if n.startswith("SCO ")}
    print("parameters in the file:", inside)
    bad += inside != {"SCO address": report.ADDRESS, "SCO user": "", "SCO password": ""}
    bad += compare(d.dax(report.QUERIES), want, out)
    bad += len(report.story(d, facts))
    d.close()
    if server:
        server.kill()
    if bad:
        raise SystemExit(f"{bad} problems")


if __name__ == "__main__":
    main()
