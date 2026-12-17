# Tiny Meshy API helper. The key is read from the Windows user environment (MESHY_API_KEY) and never printed.
import json, sys, time, os, urllib.request, urllib.error, winreg
API = "https://api.meshy.ai/openapi/v2"
def key():
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment") as k:
        return winreg.QueryValueEx(k, "MESHY_API_KEY")[0]
def call(method, path, body=None):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Authorization": "Bearer " + key(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read().decode() or "{}")
    except urllib.error.HTTPError as e:
        return e.code, {"error": e.read().decode()[:500]}
def fetch(url, out):
    with urllib.request.urlopen(url, timeout=300) as r, open(out, "wb") as f:
        f.write(r.read())
if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "create":                      # create <kind> <json file>
        st, js = call("POST", "/" + sys.argv[2], json.load(open(sys.argv[3], encoding="utf-8")))
        print(st, json.dumps({k: js.get(k) for k in ("id", "result", "status", "error") if k in js}))
    elif cmd == "wait":                      # wait <task id> <out dir>
        tid, out = sys.argv[2], sys.argv[3]
        os.makedirs(out, exist_ok=True)
        while True:
            st, js = call("GET", "/tasks/" + tid)
            s = js.get("status"); print(time.strftime("%H:%M:%S"), st, s, js.get("progress"), flush=True)
            if s in ("SUCCEEDED", "FAILED", "CANCELED") or st >= 400:
                break
            time.sleep(10)
        json.dump(js, open(os.path.join(out, "task.json"), "w"), indent=1)
        o = js.get("output") or {}
        if s == "SUCCEEDED":
            for fmt, url in (o.get("model_urls") or {}).items():
                if fmt == "glb":
                    fetch(url, os.path.join(out, "model.glb"))
            if o.get("thumbnail_url"):
                fetch(o["thumbnail_url"], os.path.join(out, "thumb.png"))
            print("downloaded", os.listdir(out))
        else:
            print("task error:", js.get("task_error") or js.get("error"))
    elif cmd == "balance":
        st, js = call("GET", "/balance".replace("v2", "v1"))
        print(st, js)
