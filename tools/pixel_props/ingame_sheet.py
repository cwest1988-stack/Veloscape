import sys
from PIL import Image, ImageDraw, ImageFont
S = "shots/"
# (picture, crop box in the 1920x1080 shot, label)
items = [
    ("b5a/t00_0.088_chase.png", (1150, 400, 1550, 600), "Five-bar gate, standing open (New file 1 km 0.09)"),
    ("b5b/t01_1.302_side.png", (300, 200, 1500, 800), "Gate shut across a farm track (New file 1 km 1.30)"),
    ("b5f/t01_11.566_side.png", (900, 240, 1800, 560), "Egg stall by a farm track + gate (Demo Loop km 11.57)"),
    ("b5f/t02_0.794_chase.png", (1600, 610, 1900, 760), "Pheasant on the verge (Demo Loop km 0.80)"),
    ("b6c/t02_10.03_side.png", (1050, 0, 1920, 250), "Horses in a field (Demo Loop km 10.0)"),
    ("b6b/t02_11.765_chase.png", (560, 300, 1060, 640), "War memorial at the village edge (Demo Loop km 11.78)"),
    ("b6c/t00_11.93_drone.png", (960, 820, 1320, 1080), "Pub sign at the pub's road corner (Demo Loop km 11.93)"),
    ("b6a/t01_5.14_chase.png", (560, 380, 1360, 700), "'Road works' sign 30 m before the cones (Demo Loop km 5.17)"),
    ("b5g/t01_2.30_side.png", (450, 380, 1150, 1080), "Wheelie bins in colours: green + black (Demo Loop km 2.30)"),
    ("b5h/t00_0.472_side.png", (1150, 60, 1700, 300), "Pixel tractor and straw bales (Sample Peak Loop km 0.47)"),
    ("b6a/t00_11.915_side.png", (470, 470, 830, 660), "Gully drain, now pixel art (Demo Loop km 11.92)"),
    ("b5b/t00_0.492_side.png", (100, 300, 1200, 700), "Roadworks barriers and cones (New file 1 km 0.49)"),
]
W, H, cols = 600, 340, 3
rows = (len(items) + cols - 1) // cols
sheet = Image.new("RGB", (cols * W, rows * (H + 30) + 50), (26, 30, 40))
d = ImageDraw.Draw(sheet)
f = ImageFont.truetype("arialbd.ttf", 16); ft = ImageFont.truetype("arialbd.ttf", 26)
d.text((14, 10), "New pixel-art props in the game (5 Dec 2026)", fill=(255, 200, 120), font=ft)
for i, (p, box, t) in enumerate(items):
    im = Image.open(S + p).convert("RGB").crop(box)
    k = min(W / im.width, H / im.height)
    im = im.resize((int(im.width * k), int(im.height * k)), Image.NEAREST if k >= 1 else Image.LANCZOS)
    x, y = (i % cols) * W, 50 + (i // cols) * (H + 30)
    sheet.paste(im, (x + (W - im.width) // 2, y + (H - im.height) // 2))
    d.text((x + 8, y + H + 5), t, fill=(235, 235, 235), font=f)
sheet.save(sys.argv[1])
