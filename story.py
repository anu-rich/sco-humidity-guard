"""Plays the story of Humidity Guard (warning, decision A, Monday morning) and records the answers at each step."""
import base64, json, subprocess, sys, time, urllib.request
B, A = "http://localhost:52773", "Basic " + base64.b64encode(b"superuser:SYS").decode()
def call(method, path, body=None):
    q = urllib.request.Request(B + path, method=method, data=None if body is None else json.dumps(body).encode(), headers={"Authorization": A, "Content-Type": "application/json", "Accept": "application/json"})
    with urllib.request.urlopen(q, timeout=180) as r: return json.loads(r.read().decode() or "null")
def state(): return call("GET", "/hguard/api/v1/humidity")
def record(name): subprocess.run([sys.executable, "lab/record.py", B, "superuser", "SYS", "lab/paths.txt", f"answers-{name}.json"], check=True, stdout=subprocess.DEVNULL); print("recorded", name)
t = time.time()
while time.time() - t < 420:
    s = state(); i = s.get("issue") or {}
    print(round(time.time() - t), "issue", i.get("uid"), i.get("status"), [k for k in i][:12]); 
    if i.get("uid") and (i.get("workflow") or i.get("task") or i.get("options")): break
    time.sleep(10)
time.sleep(5); record("1-warning")
uid = state()["issue"]["uid"]
print(call("POST", f"/hguard/api/v1/humidity/issues/{uid}/decision", {"option": "A", "comment": "Lots to the climate room"}))
t = time.time()
while time.time() - t < 240:
    i = state().get("issue") or {}
    print(round(time.time() - t), i.get("status"))
    if i.get("status") == "closed": break
    time.sleep(5)
time.sleep(5); record("2-decided")
call("POST", "/hguard/api/v1/humidity/replay", {"to": "2026-12-14T11:00:00Z"}); time.sleep(20); record("3-monday-0600")
call("POST", "/hguard/api/v1/humidity/replay", {"to": "2026-12-14T16:00:00Z"}); time.sleep(20); record("4-monday-1100")
