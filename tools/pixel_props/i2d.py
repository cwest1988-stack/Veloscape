# Meshy Image-to-3D for one PixelLab picture. Key from the Windows user env (MESHY_API_KEY), never printed.
# i2d.py create <png> <name> [polycount] [model]   -> starts a task, writes out/<name>/req.json + id.txt
# i2d.py wait <name>                                 -> waits, downloads model.glb + thumb + views
import sys, os, json, base64, io, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import meshy
from PIL import Image
HERE = os.path.dirname(os.path.abspath(__file__))
def create(png, name, poly=4000, model="meshy-t2.5"):
    im = Image.open(png).convert("RGBA")
    bb = im.getbbox(); im = im.crop(bb)
    k = max(1, 768 // max(im.size))
    im = im.resize((im.size[0] * k, im.size[1] * k), Image.NEAREST)
    pad = Image.new("RGBA", (max(im.size) + 64, max(im.size) + 64), (0, 0, 0, 0))
    pad.paste(im, ((pad.size[0] - im.size[0]) // 2, (pad.size[1] - im.size[1]) // 2))
    d = os.path.join(HERE, "out", name); os.makedirs(d, exist_ok=True)
    pad.save(os.path.join(d, "input.png"))
    buf = io.BytesIO(); pad.save(buf, "PNG")
    body = {"image_url": "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode(),
            "ai_model": model, "should_texture": True, "texture_model": "meshy-n1",
            "target_formats": ["glb"], "multi_view_thumbnails": True}
    if model.startswith("meshy-t2"):
        body["target_polycount"] = int(poly)
    st, js = meshy.call("POST", "/image-to-3d", body)
    print(st, {k: js.get(k) for k in ("id", "status", "error") if k in js})
    if js.get("id"):
        open(os.path.join(d, "id.txt"), "w").write(js["id"])
        json.dump({k: v for k, v in body.items() if k != "image_url"}, open(os.path.join(d, "req.json"), "w"), indent=1)
def wait(name):
    d = os.path.join(HERE, "out", name)
    tid = open(os.path.join(d, "id.txt")).read().strip()
    while True:
        st, js = meshy.call("GET", "/tasks/" + tid)
        s = js.get("status")
        if s in ("SUCCEEDED", "FAILED", "CANCELED") or st >= 400:
            break
        time.sleep(8)
    json.dump(js, open(os.path.join(d, "task.json"), "w"), indent=1)
    o = js.get("output") or {}
    if s != "SUCCEEDED":
        print(name, "FAILED", st, js.get("task_error") or js.get("error")); return
    for fmt, url in (o.get("model_urls") or {}).items():
        if fmt == "glb":
            meshy.fetch(url, os.path.join(d, "model.glb"))
    if o.get("thumbnail_url"):
        meshy.fetch(o["thumbnail_url"], os.path.join(d, "thumb.png"))
    tu = o.get("thumbnail_urls") or {}
    for k, u in (tu.items() if isinstance(tu, dict) else enumerate(tu)):
        if isinstance(u, str) and u.startswith("http"):
            meshy.fetch(u, os.path.join(d, "view_%s.png" % k))
    print(name, "SUCCEEDED", os.path.getsize(os.path.join(d, "model.glb")), "bytes", sorted(os.listdir(d)))
if __name__ == "__main__":
    if sys.argv[1] == "create":
        create(sys.argv[2], sys.argv[3], *(sys.argv[4:]))
    else:
        for n in sys.argv[2:]:
            wait(n)
