# grid.py <out.png> <cols> <width per cell> <img>...   -> a labelled grid of screenshots (file name under each)
import sys, os
from PIL import Image, ImageDraw
out, cols, cw = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
ims = [(os.path.basename(p), Image.open(p).convert("RGB")) for p in sys.argv[4:]]
ch = int(cw * ims[0][1].size[1] / ims[0][1].size[0])
rows = (len(ims) + cols - 1) // cols
g = Image.new("RGB", (cols * cw, rows * (ch + 18)), (30, 30, 30))
d = ImageDraw.Draw(g)
for k, (n, im) in enumerate(ims):
    x, y = (k % cols) * cw, (k // cols) * (ch + 18)
    g.paste(im.resize((cw, ch), Image.LANCZOS), (x, y))
    d.text((x + 4, y + ch + 3), n, fill=(230, 230, 230))
g.save(out)
