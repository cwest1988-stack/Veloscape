# flower_cands.py <job_id> <name> <count> [base folder, default flowers] : download every candidate of a PixelLab create_image_pro job into
# flowers/cand/<name>/<i>.png and write flowers/cand/<name>_sheet.png (each candidate x4 on a verge-green ground,
# numbered) for choosing. Re-running skips files already there.
import os, sys, time, urllib.request
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
job, name, count = sys.argv[1], sys.argv[2], int(sys.argv[3])
BASE = sys.argv[4] if len(sys.argv) > 4 else "flowers"   # (trees: "trees")
out = os.path.join(HERE, BASE, "cand", name)
os.makedirs(out, exist_ok=True)
for i in range(count):
    p = os.path.join(out, "%02d.png" % i)
    if os.path.exists(p):
        continue
    url = "https://api.pixellab.ai/mcp/images/%s/download?index=%d" % (job, i)
    for attempt in range(30):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "pixel-tools"}), timeout=60) as r:
                data = r.read()
            open(p, "wb").write(data)
            break
        except urllib.error.HTTPError as e:
            if e.code == 423:
                time.sleep(15)
                continue
            raise
ims = [Image.open(os.path.join(out, "%02d.png" % i)).convert("RGBA") for i in range(count)]
k = 4 if ims[0].width <= 48 else 3
cw, ch = ims[0].width * k + 8, ims[0].height * k + 22
cols = 8
rows = (count + cols - 1) // cols
sheet = Image.new("RGB", (cols * cw, rows * ch), (40, 44, 52))
d = ImageDraw.Draw(sheet)
try:
    f = ImageFont.truetype("arialbd.ttf", 14)
except OSError:
    f = ImageFont.load_default()
for i, im in enumerate(ims):
    x, y = (i % cols) * cw, (i // cols) * ch
    bg = Image.new("RGBA", im.size, (118, 140, 96, 255))
    bg.alpha_composite(im)
    sheet.paste(bg.resize((im.width * k, im.height * k), Image.NEAREST), (x + 4, y + 18))
    d.text((x + 6, y + 2), str(i), fill=(255, 220, 120), font=f)
sheet.save(os.path.join(HERE, BASE, "cand", name + "_sheet.png"))
print(name, count, "candidates ->", os.path.join(HERE, BASE, "cand", name + "_sheet.png"))
