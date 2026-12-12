"""GETs a list of paths (one per line; {a,b} expands) from an installed application and saves the answers in one JSON file."""
import base64, itertools, json, re, sys, urllib.request, urllib.error
base, user, password, paths, out = sys.argv[1:6]
auth = "Basic " + base64.b64encode(f"{user}:{password}".encode()).decode()
def expand(s):
    parts = re.split(r"\{([^{}]*)\}", s)
    opts = [p.split(",") if i % 2 else [p] for i, p in enumerate(parts)]
    return ["".join(x) for x in itertools.product(*opts)]
answers = {}
for line in open(paths, encoding="utf-8"):
    line = line.strip()
    if not line or line.startswith("#"): continue
    for p in expand(line):
        q = urllib.request.Request(base + p, headers={"Authorization": auth, "Accept": "application/json"})
        try:
            with urllib.request.urlopen(q, timeout=120) as r: status, body = r.status, r.read().decode("utf-8")
        except urllib.error.HTTPError as e: status, body = e.code, e.read().decode("utf-8", "replace")
        answers[p] = {"status": status, "body": body}
        print(status, len(body), p)
json.dump(answers, open(out, "w", encoding="utf-8"), indent=0)
